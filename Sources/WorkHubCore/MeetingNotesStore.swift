import Foundation

/// Only explicitly saved, reviewed notes. Raw audio and the full live
/// transcript never enter this store. Provider bodies are not discovered.
public struct SavedMeetingNote: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public var title: String
    public var meetingOccurrenceID: String?
    public var summary: String
    public var sectionNotes: [String]
    public var captureWarnings: [String]
    public var processingCoverage: String
    public var acceptedTaskIDs: [UUID]
    public init(id: UUID, createdAt: Date = .now, title: String, meetingOccurrenceID: String?, summary: String, sectionNotes: [String], captureWarnings: [String], processingCoverage: String, acceptedTaskIDs: [UUID]) {
        self.id = id; self.createdAt = createdAt; self.title = title; self.meetingOccurrenceID = meetingOccurrenceID; self.summary = summary; self.sectionNotes = sectionNotes; self.captureWarnings = captureWarnings; self.processingCoverage = processingCoverage; self.acceptedTaskIDs = acceptedTaskIDs
    }
}

public struct MeetingNotesDocument: Codable, Equatable, Sendable {
    public var schemaVersion = 1
    public var notes: [SavedMeetingNote] = []
    public init() {}
}

public enum MeetingNotesStoreError: LocalizedError {
    case invalid, newerVersion, changed
    public var errorDescription: String? {
        switch self {
        case .invalid: "Reviewed meeting notes are too large or invalid. Existing notes were kept."
        case .newerVersion: "These notes were saved by a newer Work Hub. The file was left unchanged."
        case .changed: "The notes changed since this preview. Review the current version first."
        }
    }
}

public struct MeetingNotesUndo: Sendable { public let before: MeetingNotesDocument; public let after: MeetingNotesDocument }
public struct MeetingNotesStore: Sendable {
    public let fileURL: URL
    public init(fileURL: URL) { self.fileURL = fileURL }
    public static func applicationStore() -> Self { .init(fileURL: DailyTaskStore.applicationStore().fileURL.deletingLastPathComponent().appendingPathComponent("reviewed-meeting-notes.json")) }
    public func load() throws -> MeetingNotesDocument {
        try LocalWorkRecoveryGate.prepare(fileURL)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .init() }
        let data = try PrivateLocalStorage.readData(at: fileURL)
        guard data.count <= 8_000_000 else { throw MeetingNotesStoreError.invalid }
        return try Self.readArchive(data)
    }
    @discardableResult public func save(_ note: SavedMeetingNote, expected: SavedMeetingNote? = nil) throws -> MeetingNotesUndo {
        let before = try load(); var after = before
        if let index = after.notes.firstIndex(where: { $0.id == note.id }) {
            guard let expected, after.notes[index] == expected else { throw MeetingNotesStoreError.changed }
            after.notes[index] = note
        } else {
            guard expected == nil else { throw MeetingNotesStoreError.changed }
            after.notes.append(note)
        }
        try write(after); return MeetingNotesUndo(before: before, after: after)
    }
    public func undo(_ operation: MeetingNotesUndo) throws {
        var current = try load()
        if current == operation.after { try write(operation.before); return }
        let before = Dictionary(uniqueKeysWithValues: operation.before.notes.map { ($0.id, $0) })
        let after = Dictionary(uniqueKeysWithValues: operation.after.notes.map { ($0.id, $0) })
        let changed = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }
        guard changed.allSatisfy({ id in current.notes.first(where: { $0.id == id }) == after[id] }) else { throw MeetingNotesStoreError.changed }
        for id in changed.sorted(by: { $0.uuidString < $1.uuidString }) {
            if let previous = before[id] {
                if let index = current.notes.firstIndex(where: { $0.id == id }) { current.notes[index] = previous }
                else { current.notes.append(previous) }
            } else { current.notes.removeAll { $0.id == id } }
        }
        try write(current)
    }
    func write(_ document: MeetingNotesDocument) throws {
        try Self.validate(document)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(document)
        guard data.count <= 8_000_000 else { throw MeetingNotesStoreError.invalid }
        try PrivateLocalStorage.writeData(data, to: fileURL)
    }
    static func validate(_ document: MeetingNotesDocument) throws {
        guard document.schemaVersion == 1, document.notes.count <= 200, Set(document.notes.map(\.id)).count == document.notes.count,
              document.notes.allSatisfy({ note in
                  note.createdAt.timeIntervalSince1970.isFinite && !note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && note.title.count <= 300 &&
                  (note.meetingOccurrenceID?.utf8.count ?? 0) <= 2000 && !note.summary.isEmpty && note.summary.utf8.count <= 12_000 &&
                  note.sectionNotes.count <= 512 && note.sectionNotes.allSatisfy { $0.utf8.count <= 3200 } &&
                  note.sectionNotes.reduce(0, { $0+$1.utf8.count }) <= 500_000 && note.captureWarnings.count <= 20 &&
                  note.captureWarnings.allSatisfy { $0.utf8.count <= 2000 } && note.processingCoverage.utf8.count <= 4000 &&
                  note.acceptedTaskIDs.count <= 2010 && Set(note.acceptedTaskIDs).count == note.acceptedTaskIDs.count
              }) else { throw MeetingNotesStoreError.invalid }
    }
}
