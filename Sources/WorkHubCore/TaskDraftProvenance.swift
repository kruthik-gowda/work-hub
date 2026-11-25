import Foundation

public enum TaskDraftEvidenceError: LocalizedError {
    case invalid, unknownReference, changed
    public var errorDescription: String? {
        switch self {
        case .invalid: "A draft is invalid or too large. Review its title, detail and evidence before saving."
        case .unknownReference: "The model named evidence outside the selected context. Remove that reference or choose a listed source. No task was saved."
        case .changed: "Selected evidence or its account scope changed since generation. Remove the link or refresh and generate again. No task was saved."
        }
    }
}

/// Host-created references. Provider IDs/URLs stay out of the model prompt;
/// only the short reference appears there. Persistence requires user review.
public struct TaskDraftEvidence: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case task, source, meeting }
    public let reference: String
    public let kind: Kind
    public let title: String
    public let sourceLabel: String
    public let sourceKey: String?
    public let evidenceURL: URL?
    public let localTaskID: UUID?
    public let meetingOccurrenceID: String?
    public let workItemID: String?
    public let fingerprint: String
    public let scopeDigest: String?
    public var id: String { reference }
    public static func validReference(_ value: String) -> Bool { value.range(of: #"^[TSM][1-9][0-9]?$"#, options: .regularExpression) != nil }
}
public struct DailyTaskAIProvenance: Codable, Equatable, Sendable {
    public let runner: String
    public let model: String
    public let reviewedAt: Date
    public let evidence: [TaskDraftEvidence]
}
public struct ReviewedTaskDraft: Sendable {
    public let draft: DailyTaskDraft
    public let evidence: [TaskDraftEvidence]
    // Created only by a context's validated review, never model-decoded.
    fileprivate init(draft: DailyTaskDraft, evidence: [TaskDraftEvidence]) { self.draft = draft; self.evidence = evidence }
}

public struct TaskDraftContext: Sendable {
    public struct State: Sendable {
        public let tasks: [DailyTask]
        public let sources: [LocalTaskSuggestion]
        public let meetings: [MeetingSummary]
        public let sourceScopeID: String
        public let sourceItemIDs: [String: String]
        public init(tasks: [DailyTask], sources: [LocalTaskSuggestion], meetings: [MeetingSummary], sourceScopeID: String, sourceItemIDs: [String: String] = [:]) {
            self.tasks = tasks; self.sources = sources; self.meetings = meetings; self.sourceScopeID = sourceScopeID; self.sourceItemIDs = sourceItemIDs
        }
    }
    public let evidence: [TaskDraftEvidence]
    public init(state: State, includeSources: Bool, includeCalendar: Bool, includeGmailMetadata: Bool = false, maximumRows: Int = 20) {
        evidence = Self.build(state, includeSources: includeSources, includeCalendar: includeCalendar, includeGmailMetadata: includeGmailMetadata, limit: max(0, min(20, maximumRows)))
    }
    public func reviewed(_ draft: DailyTaskDraft, current: State) throws -> ReviewedTaskDraft {
        guard !SlackTaskDiscovery.isVagueTask(draft.title) else { throw SlackTaskDiscovery.Failure.vague }
        guard !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, draft.title.count <= 120, draft.detail.count <= 240,
              draft.sourceRefs.count <= 3, Set(draft.sourceRefs).count == draft.sourceRefs.count,
              draft.sourceRefs.allSatisfy(TaskDraftEvidence.validReference) else { throw TaskDraftEvidenceError.invalid }
        let currentEvidence = Self.build(current, includeSources: true, includeCalendar: true, includeGmailMetadata: true, limit: Int.max)
        let resolved = try draft.sourceRefs.map { reference -> TaskDraftEvidence in
            guard let selected = evidence.first(where: { $0.reference == reference }) else { throw TaskDraftEvidenceError.unknownReference }
            guard currentEvidence.contains(where: { $0.kind == selected.kind && $0.fingerprint == selected.fingerprint && $0.scopeDigest == selected.scopeDigest }) else { throw TaskDraftEvidenceError.changed }
            return selected
        }
        return .init(draft: draft, evidence: resolved)
    }
    fileprivate static func taskFingerprint(_ task: DailyTask) -> String {
        // Includes exact source metadata so a later account/link edit cannot
        // silently be inherited from an old local task preview.
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return SourceNotificationStateStore.digest(String(decoding: (try? encoder.encode(task)) ?? Data(), as: UTF8.self))
    }
    private static func build(_ state: State, includeSources: Bool, includeCalendar: Bool, includeGmailMetadata: Bool, limit: Int) -> [TaskDraftEvidence] {
        var values = state.tasks.filter { $0.state == .open && $0.sourceLabel?.caseInsensitiveCompare("Gmail") != .orderedSame }.prefix(limit).enumerated().map { index, task in
            TaskDraftEvidence(reference: "T"+String(index+1), kind: .task, title: task.title, sourceLabel: task.sourceLabel ?? "Local task", sourceKey: task.sourceKey, evidenceURL: safeURL(task.evidenceURL), localTaskID: task.id, meetingOccurrenceID: nil, workItemID: "task:"+task.id.uuidString, fingerprint: taskFingerprint(task), scopeDigest: nil)
        }
        let scope = SourceNotificationStateStore.digest(state.sourceScopeID)
        if includeSources || includeGmailMetadata {
            values += DailyTaskDrafting.selectedSources(state.sources, includeSources: includeSources, includeGmailMetadata: includeGmailMetadata).prefix(limit).enumerated().map { index, source in
                let fields = [source.sourceKey, source.sourceLabel, source.title, source.detail, source.taskCategory.rawValue, String(source.priority.rawValue), source.evidenceURL?.absoluteString ?? "", source.signalAt.map { String($0.timeIntervalSince1970) } ?? ""]
                let encoder = JSONEncoder(); let bytes = (try? encoder.encode(fields)) ?? Data()
                return TaskDraftEvidence(reference: "S"+String(index+1), kind: .source, title: source.title, sourceLabel: source.sourceLabel, sourceKey: source.sourceKey, evidenceURL: safeURL(source.evidenceURL), localTaskID: nil, meetingOccurrenceID: nil, workItemID: state.sourceItemIDs[source.sourceKey], fingerprint: SourceNotificationStateStore.digest(String(decoding: bytes, as: UTF8.self)), scopeDigest: scope)
            }
        }
        if includeCalendar {
            values += state.meetings.prefix(limit).enumerated().map { index, meeting in
                let fields = [meeting.id, meeting.title, String(meeting.startsAt.timeIntervalSince1970), String(meeting.endsAt.timeIntervalSince1970), String(meeting.isAllDay)]
                let bytes = (try? JSONEncoder().encode(fields)) ?? Data()
                // A join link is not the event's provenance URL. Keep event
                // context identity; opening it resolves the current Calendar.
                return TaskDraftEvidence(reference: "M"+String(index+1), kind: .meeting, title: meeting.title, sourceLabel: "Calendar", sourceKey: nil, evidenceURL: nil, localTaskID: nil, meetingOccurrenceID: meeting.id, workItemID: MeetingAgenda.key(meeting), fingerprint: SourceNotificationStateStore.digest(String(decoding: bytes, as: UTF8.self)), scopeDigest: scope)
            }
        }
        return values
    }
    private static func safeURL(_ value: URL?) -> URL? {
        guard let value, value.scheme?.lowercased() == "https", value.host != nil, value.user == nil, value.password == nil else { return nil }
        return value
    }
}

extension DailyTaskStore {
    /// Evidence comes only from the reviewed host catalogue. Recheck linked
    /// local records against the latest on-disk task list before one atomic save.
    @discardableResult public func addReviewedAIDrafts(_ selections: [ReviewedTaskDraft], model: String, runner: String, on day: Date = .now, calendar: Calendar = .current) throws -> [DailyTask] {
        guard selections.count <= 6, model.utf8.count <= 300, runner.utf8.count <= 300 else { throw TaskDraftEvidenceError.invalid }
        var tasks = try load()
        for selection in selections {
            for reference in selection.evidence where reference.kind == .task {
                guard let task = tasks.first(where: { $0.id == reference.localTaskID }), task.state == .open, TaskDraftContext.taskFingerprint(task) == reference.fingerprint else { throw TaskDraftEvidenceError.changed }
            }
        }
        let unique = Self.uniqueAIDrafts(selections.map(\.draft), against: tasks)
        var inserted: [DailyTask] = []
        for draft in unique {
            guard let selection = selections.first(where: { $0.draft == draft }) else { throw TaskDraftEvidenceError.invalid }
            let primary = selection.evidence.first(where: { $0.kind == .source }) ?? selection.evidence.first
            let key = primary.map { "ai-evidence:"+$0.fingerprint+":"+draft.category.rawValue+":"+SourceNotificationStateStore.digest(draft.title) }
            let task = DailyTask(title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines), detail: draft.detail.trimmingCharacters(in: .whitespacesAndNewlines), origin: .aiCLI, priority: draft.priority.taskPriority, category: draft.category, sourceLabel: primary?.sourceLabel ?? runner, sourceKey: key, evidenceURL: primary?.evidenceURL, aiProvenance: .init(runner: runner, model: model, reviewedAt: .now, evidence: selection.evidence), scheduledFor: calendar.startOfDay(for: day))
            tasks.append(task); inserted.append(task)
        }
        if !inserted.isEmpty { try save(tasks) }; return inserted
    }
}
