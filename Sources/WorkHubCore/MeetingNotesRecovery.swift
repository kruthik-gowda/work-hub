import Foundation
import Darwin

public struct MeetingNotesRetentionPreferences: Sendable {
    public static let key = "workHubReviewedNotesRetentionDaysV1"
    public static let availableDays = [7, 30, 90, 180, 365]
    public let days: Int
    public init(days: Int) { self.days = Self.availableDays.contains(days) ? days : 0 }
    public static func load(from defaults: UserDefaults = .standard) -> Self { .init(days: defaults.integer(forKey: key)) }
    public func cutoff(now: Date = .now, calendar: Calendar = .current) -> Date? { days == 0 ? nil : calendar.date(byAdding: .day, value: -days, to: now) }
}
public enum MeetingNoteRestoreMode: String, Sendable { case keep, add, copy, replace }
public struct MeetingNotesRestorePreview: Identifiable, Sendable {
    public let id = UUID()
    public let incoming: [SavedMeetingNote]
    public let current: [SavedMeetingNote]
    fileprivate let copies: [UUID: SavedMeetingNote]
    fileprivate init(incoming: [SavedMeetingNote], current: [SavedMeetingNote]) {
        self.incoming = incoming; self.current = current
        copies = Dictionary(uniqueKeysWithValues: incoming.map { note in
            (note.id, SavedMeetingNote(id: UUID(), createdAt: note.createdAt, title: note.title, meetingOccurrenceID: note.meetingOccurrenceID, summary: note.summary, sectionNotes: note.sectionNotes, captureWarnings: note.captureWarnings, processingCoverage: note.processingCoverage, acceptedTaskIDs: note.acceptedTaskIDs))
        })
    }
    public func defaultMode(for note: SavedMeetingNote) -> MeetingNoteRestoreMode { current.contains(where: { $0.id == note.id }) ? .keep : .add }
    public func isConflict(_ note: SavedMeetingNote) -> Bool { current.first(where: { $0.id == note.id }).map { $0 != note } ?? false }
}

extension MeetingNotesStore {
    public func removalPreview(olderThan cutoff: Date) throws -> [SavedMeetingNote] {
        guard cutoff.timeIntervalSince1970.isFinite else { throw MeetingNotesStoreError.invalid }
        return try load().notes.filter { $0.createdAt < cutoff }.sorted { $0.createdAt < $1.createdAt }
    }
    @discardableResult public func remove(expected: [SavedMeetingNote]) throws -> MeetingNotesUndo {
        let before = try load(); var after = before
        try requireCurrent(expected, in: before)
        let ids = Set(expected.map(\.id)); after.notes.removeAll { ids.contains($0.id) }
        try write(after); return .init(before: before, after: after)
    }
    /// A reviewed-note-only backup; caller chooses the destination explicitly.
    public func archiveData(expected: [SavedMeetingNote]) throws -> Data {
        let current = try load(); try requireCurrent(expected, in: current)
        var document = MeetingNotesDocument(); document.notes = expected
        try Self.validate(document)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(document)
    }
    public static func readArchive(_ data: Data) throws -> MeetingNotesDocument {
        guard data.count <= 8_000_000 else { throw MeetingNotesStoreError.invalid }
        struct Header: Decodable { let schemaVersion: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw MeetingNotesStoreError.invalid }
        guard header.schemaVersion == 1 else { throw MeetingNotesStoreError.newerVersion }
        guard let document = try? JSONDecoder().decode(MeetingNotesDocument.self, from: data) else { throw MeetingNotesStoreError.invalid }
        try validate(document); return document
    }
    public func restorePreview(archive: Data) throws -> MeetingNotesRestorePreview {
        let incoming = try Self.readArchive(archive)
        return .init(incoming: incoming.notes, current: try load().notes)
    }
    @discardableResult public func restore(_ preview: MeetingNotesRestorePreview, choices: [UUID: MeetingNoteRestoreMode]) throws -> MeetingNotesUndo {
        let before = try load(); var after = before
        let incomingIDs = Set(preview.incoming.map(\.id))
        guard choices.keys.allSatisfy(incomingIDs.contains), choices.values.contains(where: { $0 != .keep }) else { throw MeetingNotesStoreError.invalid }
        for note in preview.incoming {
            let mode = choices[note.id] ?? .keep
            guard mode != .keep else { continue }
            let expected = preview.current.first { $0.id == note.id }, existing = before.notes.first { $0.id == note.id }
            guard existing == expected else { throw MeetingNotesStoreError.changed }
            switch mode {
            case .keep: break
            case .add:
                guard expected == nil else { throw MeetingNotesStoreError.changed }; after.notes.append(note)
            case .copy:
                guard expected != nil, expected != note, let copy = preview.copies[note.id], !after.notes.contains(where: { $0.id == copy.id }) else { throw MeetingNotesStoreError.changed }
                after.notes.append(copy)
            case .replace:
                guard expected != nil, expected != note, let index = after.notes.firstIndex(where: { $0.id == note.id }) else { throw MeetingNotesStoreError.changed }
                after.notes[index] = note
            }
        }
        try write(after); return .init(before: before, after: after)
    }
    private func requireCurrent(_ expected: [SavedMeetingNote], in document: MeetingNotesDocument) throws {
        guard !expected.isEmpty, expected.count <= 200, Set(expected.map(\.id)).count == expected.count else { throw MeetingNotesStoreError.invalid }
        guard expected.allSatisfy({ note in document.notes.first(where: { $0.id == note.id }) == note }) else { throw MeetingNotesStoreError.changed }
    }
}

/// Writes only supplied reviewed data. No directory permissions are changed,
/// credentials discovered or automatic backup directory scanned.
public enum ReviewedLocalDataExport {
    public static func write(_ data: Data, to file: URL, forbiddenDirectory: URL, maximumBytes: Int = 8_000_000) throws {
        guard maximumBytes > 0, maximumBytes <= 64_000_000, data.count <= maximumBytes, file.isFileURL, !file.lastPathComponent.isEmpty else { throw MeetingNotesStoreError.invalid }
        let roots = [forbiddenDirectory.standardizedFileURL.path, forbiddenDirectory.resolvingSymlinksInPath().path]
        let resolvedParent = file.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(file.lastPathComponent).standardizedFileURL.path
        let targets = [file.standardizedFileURL.path, file.resolvingSymlinksInPath().path, resolvedParent]
        guard !targets.contains(where: { path in roots.contains(where: { path == $0 || path.hasPrefix($0+"/") }) }) else { throw MeetingNotesStoreError.invalid }
        let temporary = file.deletingLastPathComponent().appendingPathComponent(".workhub-export-"+UUID().uuidString)
        let descriptor = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
        guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        do {
            try handle.write(contentsOf: data); try handle.synchronize(); try handle.close()
            guard Darwin.rename(temporary.path, file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            let directory = Darwin.open(file.deletingLastPathComponent().path, O_RDONLY)
            guard directory >= 0 else { throw CocoaError(.fileWriteUnknown) }
            defer { Darwin.close(directory) }
            guard Darwin.fsync(directory) == 0 else { throw CocoaError(.fileWriteUnknown) }
        } catch { try? handle.close(); throw error }
    }
    public static func markdown(_ note: SavedMeetingNote, includeSectionNotes: Bool = false) -> Data {
        func block(_ text: String) -> String {
            let longest = text.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0
            let fence = String(repeating: "`", count: max(3, longest+1))
            return fence+"\n"+text+"\n"+fence+"\n"
        }
        var text = "# Reviewed meeting notes\n\n"+block(note.title)+"\nSaved: "+ISO8601DateFormatter().string(from: note.createdAt)+"\n\n## Reviewed summary\n\n"+block(note.summary)+"\n## Processing coverage\n\n"+block(note.processingCoverage)
        if !note.captureWarnings.isEmpty { text += "\n## Coverage warnings\n\n"+block(note.captureWarnings.joined(separator: "\n")) }
        if includeSectionNotes && !note.sectionNotes.isEmpty { text += "\n## Original AI section notes - verify against the session\n\n"+block(note.sectionNotes.joined(separator: "\n\n")) }
        text += "\nRaw audio and the full live transcript are not included. This export does not prove attendance, task completion or source changes.\n"
        return Data(text.utf8)
    }
}
