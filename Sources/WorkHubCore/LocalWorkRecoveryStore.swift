import Foundation
import Darwin

/// One process-wide gate for the app-owned work files. Recovery uses raw I/O
/// while holding it; ordinary stores recover an interrupted journal before
/// returning an absent/default document.
public enum LocalWorkRecoveryGate {
    private final class State: @unchecked Sendable { let lock = NSRecursiveLock(); var generation: UInt64 = 0 }
    private static let state = State()
    public static var generation: UInt64 { state.lock.lock(); defer { state.lock.unlock() }; return state.generation }
    static func changed() { state.generation &+= 1 }
    public static func withAccess<T>(to file: URL, _ operation: () throws -> T) throws -> T {
        state.lock.lock(); defer { state.lock.unlock() }
        if LocalWorkFileKind.allCases.contains(where: { $0.filename == file.lastPathComponent }) {
            try LocalWorkRecoveryStore(root: file.deletingLastPathComponent()).recoverInterruptedOperation()
        }
        return try operation()
    }
    public static func prepare(_ file: URL) throws { try withAccess(to: file) {} }
    static func locked<T>(_ operation: () throws -> T) rethrows -> T { state.lock.lock(); defer { state.lock.unlock() }; return try operation() }
}

public struct LocalWorkRestorePreview: Identifiable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let rows: [LocalWorkRestoreRow]
    public let removedRows: [LocalWorkRestoreRow]
    public let unreadableCurrent: Bool
    public let detachedCalendarReferences: Int
    public let requiresJournalReplacement: Bool
    public let isRescueArchive: Bool
    let currentLegacyDigest: String?
    let interruptedJournal: Data?
    let before: [LocalWorkFile]
    let incoming: LocalWorkSnapshot
    let current: LocalWorkSnapshot?
    let incomingFiles: [LocalWorkFile]
    public var defaultSelection: Set<String> { Set(rows.filter { !$0.isConflict }.map(\.id)) }
    public var replacementFileCount: Int { before.filter { old in incomingFiles.first { $0.kind == old.kind } != old }.count }
}

public struct LocalWorkRecoveryUndo: Sendable, Identifiable {
    public let id: UUID
    public let createdAt: Date
    public let restoresUnreadableFiles: Bool
}

private struct RecoveryEntry: Codable, Sendable { let before: LocalWorkFile; let after: LocalWorkFile }
private struct RecoveryJournal: Codable, Sendable {
    enum Phase: String, Codable, Sendable { case prepared, committed }
    var schemaVersion = 1
    let id: UUID
    let createdAt: Date
    var phase: Phase
    let isUndo: Bool
    let calendarLegacyDigest: String?
    let entries: [RecoveryEntry]
    func validate() throws {
        guard schemaVersion == 1, createdAt.timeIntervalSince1970.isFinite, !entries.isEmpty, entries.count <= 5,
              Set(entries.map { $0.before.kind }).count == entries.count, calendarLegacyDigest.map(SourceNotificationStateStore.validToken) ?? true else { throw LocalWorkRecoveryError.interrupted }
        for entry in entries {
            guard entry.before.kind == entry.after.kind, entry.before != entry.after else { throw LocalWorkRecoveryError.interrupted }
            try entry.before.validate(); try entry.after.validate()
        }
    }
}

public struct LocalWorkRecoveryStore: Sendable {
    public let root: URL
    private var journalURL: URL { root.appendingPathComponent("local-work-recovery-journal.json") }
    private var undoURL: URL { root.appendingPathComponent("local-work-recovery-undo.json") }
    private var preservedJournalURL: URL { root.appendingPathComponent("local-work-preserved-journal.json") }
    public init(root: URL) { self.root = root.standardizedFileURL }
    public func archiveData() throws -> Data {
        try LocalWorkRecoveryGate.locked {
            var rescue = false
            do { try recoverInterruptedOperation() } catch LocalWorkRecoveryError.interrupted { rescue = true }
            let files = try capture()
            rescue = rescue || (try? LocalWorkSnapshot(files: files)) == nil
            return try LocalWorkArchive(files: files, calendarLegacyDigest: legacyDigest(), captureWasInterrupted: rescue).encoded()
        }
    }
    public func preview(archive data: Data) throws -> LocalWorkRestorePreview {
        try LocalWorkRecoveryGate.locked {
            var interrupted: Data?
            do { try recoverInterruptedOperation() }
            catch LocalWorkRecoveryError.interrupted { interrupted = try OwnerLocalFileIO.read(journalURL, maximumBytes: 128_000_000) }
            let archive = try LocalWorkArchive.read(data), before = try capture()
            var incoming = try LocalWorkSnapshot(files: archive.files)
            let current = try? LocalWorkSnapshot(files: before)
            let bound = legacyDigest()
            let detached = archive.calendarLegacyDigest != nil && archive.calendarLegacyDigest == bound ? 0 : try incoming.detachLegacyCalendar(archiveID: archive.id)
            let incomingRows = incoming.records(), currentRows = current?.records() ?? [:]
            let rows = incomingRows.values.compactMap { row -> LocalWorkRestoreRow? in
                let old = currentRows[row.id]
                guard old?.incomingMetadata != row.incomingMetadata else { return nil }
                return .init(kind: row.kind, key: row.key, title: row.title, current: old?.incoming, incoming: row.incoming, currentMetadata: old?.incomingMetadata, incomingMetadata: row.incomingMetadata)
            }.sorted { $0.kind.rawValue == $1.kind.rawValue ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : $0.kind.rawValue < $1.kind.rawValue }
            let removed = currentRows.values.filter { incomingRows[$0.id] == nil }.sorted { $0.id < $1.id }
            return .init(id: archive.id, createdAt: archive.createdAt, rows: rows, removedRows: removed, unreadableCurrent: current == nil, detachedCalendarReferences: detached, requiresJournalReplacement: interrupted != nil, isRescueArchive: archive.captureWasInterrupted, currentLegacyDigest: bound, interruptedJournal: interrupted, before: before, incoming: incoming, current: current, incomingFiles: detached == 0 ? archive.files : try incoming.encodedFiles())
        }
    }
    @discardableResult public func restore(_ preview: LocalWorkRestorePreview, mode: LocalWorkRestoreMode, selected: Set<String>, testingFailureAfterFile: Int? = nil) throws -> LocalWorkRecoveryUndo {
        try LocalWorkRecoveryGate.locked {
            if preview.requiresJournalReplacement {
                guard mode == .replace, try OwnerLocalFileIO.read(journalURL, maximumBytes: 128_000_000) == preview.interruptedJournal else { throw LocalWorkRecoveryError.changed }
            } else { try recoverInterruptedOperation() }
            guard try capture() == preview.before, legacyDigest() == preview.currentLegacyDigest else { throw LocalWorkRecoveryError.changed }
            let after: [LocalWorkFile]
            if mode == .replace { after = preview.incomingFiles }
            else {
                guard var merged = preview.current else { throw LocalWorkRecoveryError.invalid }
                guard selected.isSubset(of: Set(preview.rows.map(\.id))), !selected.isEmpty else { throw LocalWorkRecoveryError.nothingSelected }
                do { try merged.merge(from: preview.incoming, selected: selected) } catch { throw LocalWorkRecoveryError.incompatibleMerge }
                let encoded = try merged.encodedFiles()
                // Preserve exact bytes of semantically untouched sections.
                let old = try preview.current!.encodedFiles()
                after = zip(old, encoded).map { previous, next in previous.data == next.data ? preview.before.first { $0.kind == next.kind }! : next }
            }
            if let interrupted = preview.interruptedJournal { try OwnerLocalFileIO.write(interrupted, to: preservedJournalURL) }
            let entries = try transaction(before: preview.before, after: after, isUndo: false, failureAfterFile: testingFailureAfterFile)
            return .init(id: entries.id, createdAt: entries.createdAt, restoresUnreadableFiles: preview.unreadableCurrent)
        }
    }
    public func lastUndo() throws -> LocalWorkRecoveryUndo? {
        try LocalWorkRecoveryGate.locked {
            try recoverInterruptedOperation()
            guard let journal = try readJournal(at: undoURL) else { return nil }
            let current = try capture()
            var previous = current
            for entry in journal.entries { previous[previous.firstIndex { $0.kind == entry.before.kind }!] = entry.before }
            return .init(id: journal.id, createdAt: journal.createdAt, restoresUnreadableFiles: (try? LocalWorkSnapshot(files: previous)) == nil)
        }
    }
    public func undo(_ expected: LocalWorkRecoveryUndo, testingFailureAfterFile: Int? = nil) throws {
        try LocalWorkRecoveryGate.locked {
            try recoverInterruptedOperation()
            guard let journal = try readJournal(at: undoURL), journal.id == expected.id else { throw LocalWorkRecoveryError.changed }
            let before = try capture(); var after = before
            for entry in journal.entries {
                guard before.first(where: { $0.kind == entry.after.kind }) == entry.after else { throw LocalWorkRecoveryError.changed }
                after[after.firstIndex { $0.kind == entry.before.kind }!] = entry.before
            }
            _ = try transaction(before: before, after: after, isUndo: true, failureAfterFile: testingFailureAfterFile)
        }
    }
    public func discardUndo(_ expected: LocalWorkRecoveryUndo) throws {
        try LocalWorkRecoveryGate.locked {
            try recoverInterruptedOperation()
            guard try readJournal(at: undoURL)?.id == expected.id else { throw LocalWorkRecoveryError.changed }
            try OwnerLocalFileIO.write(nil, to: undoURL)
        }
    }
    public func preservedJournalChecksum() throws -> String? {
        try LocalWorkRecoveryGate.locked { try OwnerLocalFileIO.read(preservedJournalURL, maximumBytes: 128_000_000).map { SourceNotificationStateStore.digest($0.base64EncodedString()) } }
    }
    public func discardPreservedJournal(expectedChecksum: String) throws {
        try LocalWorkRecoveryGate.locked {
            guard try preservedJournalChecksum() == expectedChecksum else { throw LocalWorkRecoveryError.changed }
            try OwnerLocalFileIO.write(nil, to: preservedJournalURL)
        }
    }
    public func archiveBeforeLastRestore(_ expected: LocalWorkRecoveryUndo) throws -> Data {
        try LocalWorkRecoveryGate.locked {
            try recoverInterruptedOperation()
            guard let journal = try readJournal(at: undoURL), journal.id == expected.id else { throw LocalWorkRecoveryError.changed }
            var previous = try capture()
            // Only files touched by the restore are rolled back in this backup;
            // unrelated files retain their current data, as guarded Undo does.
            for entry in journal.entries { previous[previous.firstIndex { $0.kind == entry.before.kind }!] = entry.before }
            return try LocalWorkArchive(files: previous, calendarLegacyDigest: journal.calendarLegacyDigest, captureWasInterrupted: (try? LocalWorkSnapshot(files: previous)) == nil).encoded()
        }
    }
    private func capture() throws -> [LocalWorkFile] {
        try prepareRoot()
        return try LocalWorkFileKind.allCases.map { .init(kind: $0, data: try OwnerLocalFileIO.read(root.appendingPathComponent($0.filename), maximumBytes: 8_000_000)) }
    }
    private func legacyDigest() -> String? {
        guard let data = try? OwnerLocalFileIO.read(root.appendingPathComponent("calendar-source-identity.json"), maximumBytes: 16_000),
              let document = try? JSONDecoder().decode(CalendarSourceIdentityDocument.self, from: data), document.schemaVersion == 1, document.initialized,
              let digest = document.legacyScopeDigest, SourceNotificationStateStore.validToken(digest) else { return nil }
        return digest
    }
    private func prepareRoot() throws {
        guard root.isFileURL, root.path != "/", root.lastPathComponent != ".", root.lastPathComponent != ".." else { throw LocalWorkRecoveryError.unsafePath }
        if !FileManager.default.fileExists(atPath: root.path) { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw LocalWorkRecoveryError.unsafePath }
    }
    private func readJournal(at url: URL) throws -> RecoveryJournal? {
        guard let data = try OwnerLocalFileIO.read(url, maximumBytes: 128_000_000) else { return nil }
        guard let journal = try? JSONDecoder().decode(RecoveryJournal.self, from: data) else { throw LocalWorkRecoveryError.interrupted }
        try journal.validate(); return journal
    }
    private func writeJournal(_ journal: RecoveryJournal, to url: URL) throws {
        let data = try JSONEncoder().encode(journal)
        guard data.count <= 128_000_000 else { throw LocalWorkRecoveryError.invalid }
        try OwnerLocalFileIO.write(data, to: url)
    }
    private func transaction(before: [LocalWorkFile], after: [LocalWorkFile], isUndo: Bool, failureAfterFile: Int?) throws -> RecoveryJournal {
        var entries: [RecoveryEntry] = []
        for old in before { guard let new = after.first(where: { $0.kind == old.kind }) else { throw LocalWorkRecoveryError.invalid }; try old.validate(); try new.validate(); if old != new { entries.append(.init(before: old, after: new)) } }
        guard !entries.isEmpty else { throw LocalWorkRecoveryError.nothingSelected }
        var journal = RecoveryJournal(id: UUID(), createdAt: .now, phase: .prepared, isUndo: isUndo, calendarLegacyDigest: legacyDigest(), entries: entries)
        try writeJournal(journal, to: journalURL)
        // A thrown/cancelled process leaves the prepared journal for deterministic
        // rollback on the next store access. It is never reported as success.
        for (index, entry) in entries.enumerated() {
            try OwnerLocalFileIO.write(entry.after.data, to: root.appendingPathComponent(entry.after.kind.filename))
            if failureAfterFile == index+1 { throw LocalWorkRecoveryError.interrupted }
        }
        journal.phase = .committed; try writeJournal(journal, to: journalURL)
        try finish(journal)
        LocalWorkRecoveryGate.changed(); return journal
    }
    private func finish(_ journal: RecoveryJournal) throws {
        if journal.isUndo { try OwnerLocalFileIO.write(nil, to: undoURL) }
        else { try writeJournal(journal, to: undoURL) }
        try OwnerLocalFileIO.write(nil, to: journalURL)
    }
    func recoverInterruptedOperation() throws {
        // No directory is created by an ordinary read when no journal exists.
        guard let journal = try readJournal(at: journalURL) else { return }
        try prepareRoot()
        for entry in journal.entries {
            let current = try OwnerLocalFileIO.read(root.appendingPathComponent(entry.before.kind.filename), maximumBytes: 8_000_000)
            guard current == entry.before.data || current == entry.after.data else { throw LocalWorkRecoveryError.interrupted }
        }
        for entry in journal.entries {
            let value = journal.phase == .prepared ? entry.before : entry.after
            try OwnerLocalFileIO.write(value.data, to: root.appendingPathComponent(value.kind.filename))
        }
        if journal.phase == .committed { try finish(journal) }
        else { try OwnerLocalFileIO.write(nil, to: journalURL) }
        LocalWorkRecoveryGate.changed()
    }
}

/// Fixed app-owned files only. Atomic owner-only writes are synchronized before
/// rename, with a directory sync before a recovery marker can be cleared.
enum OwnerLocalFileIO {
    static func read(_ url: URL, maximumBytes: Int) throws -> Data? {
        var info = stat()
        if lstat(url.path, &info) != 0 { if errno == ENOENT { return nil }; throw LocalWorkRecoveryError.unsafePath }
        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == geteuid(), info.st_size <= maximumBytes else { throw LocalWorkRecoveryError.unsafePath }
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw LocalWorkRecoveryError.unsafePath }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true); defer { try? handle.close() }
        var opened = stat()
        guard fstat(descriptor, &opened) == 0, (opened.st_mode & S_IFMT) == S_IFREG,
              opened.st_uid == geteuid(), opened.st_dev == info.st_dev, opened.st_ino == info.st_ino,
              opened.st_size >= 0, opened.st_size <= maximumBytes else { throw LocalWorkRecoveryError.unsafePath }
        let data = try handle.read(upToCount: maximumBytes+1) ?? Data()
        guard data.count <= maximumBytes else { throw LocalWorkRecoveryError.invalid }
        return data
    }
    static func write(_ data: Data?, to url: URL) throws {
        if let data {
            let temporary = url.deletingLastPathComponent().appendingPathComponent(".workhub-recovery-"+UUID().uuidString)
            let descriptor = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
            guard descriptor >= 0 else { throw LocalWorkRecoveryError.unsafePath }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close(); try? FileManager.default.removeItem(at: temporary) }
            try handle.write(contentsOf: data); try handle.synchronize(); try handle.close()
            guard Darwin.rename(temporary.path, url.path) == 0 else { throw LocalWorkRecoveryError.unsafePath }
        } else if Darwin.unlink(url.path) != 0 && errno != ENOENT { throw LocalWorkRecoveryError.unsafePath }
        let directory = Darwin.open(url.deletingLastPathComponent().path, O_RDONLY)
        guard directory >= 0 else { throw LocalWorkRecoveryError.unsafePath }
        defer { Darwin.close(directory) }
        guard Darwin.fsync(directory) == 0 else { throw LocalWorkRecoveryError.unsafePath }
    }
}
