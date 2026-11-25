import Foundation

/// Additive storage: existing daily-tasks.json and connector credentials are never migrated.
public struct WorkflowDecision: Codable, Equatable, Sendable {
    public var handledVersion: String?
    public var snoozedVersion: String?
    public var snoozedUntil: Date?
    public var priority: DailyTaskPriority?
    public var changedAt: Date?
    public var history: [WorkflowHistory] = []

    public init() {}
    public func isHandled(version: String) -> Bool { handledVersion == version }
    public func isSnoozed(version: String, now: Date = .now) -> Bool {
        snoozedVersion == version && (snoozedUntil ?? .distantPast) > now
    }
}

public struct WorkflowHistory: Codable, Equatable, Sendable {
    public let at: Date
    public let action: String
}

public enum LocalReviewState: String, CaseIterable, Hashable, Sendable {
    case ready = "Ready", inProgress = "In progress", waiting = "Waiting", needsAttention = "Needs attention", doneLocally = "Done locally"

    /// Old chat versions saved Reviewing. Interpret it without rewriting the
    /// user's file; only an explicit state change saves the canonical title.
    public static func resolve(_ value: String) -> Self? {
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "ready": .ready
        case "in progress", "reviewing": .inProgress
        case "waiting": .waiting
        case "needs attention": .needsAttention
        case "done locally": .doneLocally
        default: nil
        }
    }
}

public struct ReviewProgress: Codable, Equatable, Sendable {
    public static let steps = ["Understand scope", "Review changes", "Assess findings", "Draft discussion", "Verify follow-up"]
    public var completedSteps: Set<Int> = []
    public var draft = ""
    public var state = "Ready"
    public var waitingReason: String?
    public var reviewedVersion: String?
    public var reviewOutput: String?
    public var history: [WorkflowHistory] = []
    public init() {}
    public var localState: LocalReviewState? { LocalReviewState.resolve(state) }
    public var stateTitle: String { localState?.rawValue ?? state }
    public mutating func setLocalState(_ value: LocalReviewState) {
        if value != .waiting || localState != .waiting { waitingReason = nil }
        state = value.rawValue
    }
    public func isStale(currentVersion: String) -> Bool {
        reviewedVersion != nil && reviewedVersion != currentVersion
    }
}

public struct DailyWorkflowDocument: Codable, Equatable, Sendable {
    public var schemaVersion = 1
    public var decisions: [String: WorkflowDecision] = [:]
    public var reviews: [String: ReviewProgress] = [:]
    public init() {}
}

public struct WorkflowDecisionUndo: Sendable {
    public let id: String
    public let previous: WorkflowDecision?
    public let saved: WorkflowDecision
}

public enum DailyWorkflowError: LocalizedError {
    case unsupportedVersion, invalidValue, changedTask, reviewDraftChanged
    public var errorDescription: String? {
        switch self {
        case .unsupportedVersion: "This workflow file belongs to a newer Work Hub. It was left unchanged."
        case .invalidValue: "This local change is too large or invalid. Your saved work was left unchanged."
        case .changedTask: "This task changed after capture, so Undo left it intact."
        case .reviewDraftChanged: "This review draft changed elsewhere. The saved version was kept. Copy your unsaved text before loading the saved draft."
        }
    }
}

public struct DailyWorkflowStore: Sendable {
    public let fileURL: URL
    public init(fileURL: URL) { self.fileURL = fileURL }
    public static func applicationStore() -> Self {
        Self(fileURL: DailyTaskStore.applicationStore().fileURL.deletingLastPathComponent().appendingPathComponent("daily-workflows.json"))
    }
    public func load() throws -> DailyWorkflowDocument {
        try LocalWorkRecoveryGate.prepare(fileURL)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .init() }
        let document = try JSONDecoder().decode(DailyWorkflowDocument.self, from: PrivateLocalStorage.readData(at: fileURL))
        guard document.schemaVersion == 1 else { throw DailyWorkflowError.unsupportedVersion }
        return document
    }
    public func changeDecision(id: String, action: String, now: Date = .now, change: (inout WorkflowDecision) -> Void) throws {
        _ = try changeDecisionWithUndo(id: id, action: action, now: now, change: change)
    }
    public func changeDecisionWithUndo(id: String, action: String, now: Date = .now, change: (inout WorkflowDecision) -> Void) throws -> WorkflowDecisionUndo {
        var document = try load()
        let previous = document.decisions[id]
        var decision = document.decisions[id] ?? .init()
        change(&decision)
        decision.changedAt = now
        decision.history.append(WorkflowHistory(at: now, action: action))
        decision.history = Array(decision.history.suffix(40))
        document.decisions[id] = decision
        try save(document)
        return WorkflowDecisionUndo(id: id, previous: previous, saved: decision)
    }
    public func undoDecision(_ undo: WorkflowDecisionUndo) throws {
        var document = try load()
        guard document.decisions[undo.id] == undo.saved else { throw DailyWorkflowError.changedTask }
        document.decisions[undo.id] = undo.previous
        try save(document)
    }
    public func changeReview(id: String, action: String, now: Date = .now, expectedDraft: String? = nil, change: (inout ReviewProgress) -> Void) throws {
        var document = try load()
        var progress = document.reviews[id] ?? .init()
        if let expectedDraft, progress.draft != expectedDraft { throw DailyWorkflowError.reviewDraftChanged }
        change(&progress)
        guard progress.completedSteps.allSatisfy({ ReviewProgress.steps.indices.contains($0) }),
              progress.draft.count <= 20_000, (progress.waitingReason?.count ?? 0) <= 1000, (progress.reviewOutput?.count ?? 0) <= 60_000 else { throw DailyWorkflowError.invalidValue }
        progress.history.append(WorkflowHistory(at: now, action: action))
        progress.history = Array(progress.history.suffix(40))
        document.reviews[id] = progress
        try save(document)
    }
    private func save(_ document: DailyWorkflowDocument) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try PrivateLocalStorage.writeData(encoder.encode(document), to: fileURL)
    }
}

extension DailyTaskStore {
    /// Undo only an untouched insertion; never remove a task edited/completed in another surface.
    public func undoInsertion(_ inserted: DailyTask) throws {
        var tasks = try load()
        guard let index = tasks.firstIndex(where: { $0.id == inserted.id }), tasks[index] == inserted else {
            throw DailyWorkflowError.changedTask
        }
        tasks.remove(at: index)
        try save(tasks)
    }
}
