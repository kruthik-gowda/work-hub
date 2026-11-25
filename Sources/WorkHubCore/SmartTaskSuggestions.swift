import Foundation

public enum TaskSuggestionSignal: String, Sendable {
    case review, feedback, mention, email, pipeline, sourceRule, followUp
}

/// Inputs come from the app's already-loaded, consented source scope. No
/// provider access or model call happens in this policy.
public struct TaskSuggestionEvidence: Sendable {
    public let id: String
    public let version: String
    public let suggestion: LocalTaskSuggestion
    public let signal: TaskSuggestionSignal
    public let reason: String
    public let coverage: String
    public var fresh: Bool
    public var suppressed = false
    public var legacyKeys: Set<String> = []
    public var projectID: UUID?
    public var projectName: String?
    public var focused = false
    public var explicitReply = false
    public var reference: String?
    public init(id: String, version: String, suggestion: LocalTaskSuggestion, signal: TaskSuggestionSignal, reason: String, coverage: String, fresh: Bool) {
        self.id = id; self.version = version; self.suggestion = suggestion; self.signal = signal; self.reason = reason; self.coverage = coverage; self.fresh = fresh
    }
    public var explanation: String {
        ([reason] + (explicitReply ? ["You marked this to reply."] : []) + (focused ? ["Related to your current focus."] : []) + (projectName.map { ["Linked by you to "+$0+"."] } ?? [])).joined(separator: " ")
    }
}

public enum SmartTaskSuggestionPolicy {
    public static func isFresh(_ record: SourceSyncLedgerRecord?, offlineOnly: Bool, now: Date = .now) -> Bool {
        guard !offlineOnly, let record, record.outcome != .unavailable else { return false }
        return !SourceFreshness.isStale(lastSuccess: record.lastSuccessAt, now: now, staleAfter: ReadOnlySourceRefreshDisclosure.staleAfter(offlineOnly: false))
    }
    /// Conservative suppression includes completed/dismissed work. Merely
    /// refreshing a provider must never resurrect a decision you already made.
    public static func isTracked(_ entry: TaskSuggestionEvidence, tasks: [DailyTask]) -> Bool {
        tasks.contains { task in
            if task.sourceKey == entry.suggestion.sourceKey || entry.legacyKeys.contains(task.sourceKey ?? "") { return true }
            guard entry.signal != .followUp else { return false }
            let category = task.category.flatMap { $0 == .task ? nil : $0 } ?? DailyTaskCategory.forSource(task.sourceLabel ?? "", title: task.title, detail: task.detail)
            guard category == entry.suggestion.taskCategory else { return false }
            if task.aiProvenance?.evidence.contains(where: { evidence in
                guard evidence.kind == .source else { return false }
                if evidence.sourceKey == entry.suggestion.sourceKey || entry.legacyKeys.contains(evidence.sourceKey ?? "") { return true }
                return evidence.evidenceURL != nil && evidence.evidenceURL == entry.suggestion.evidenceURL
            }) == true { return true }
            if let url = entry.suggestion.evidenceURL, task.evidenceURL == url { return true }
            // Older accepted AI tasks may have an exact full MR reference but
            // no URL. Match only that complete reference with token boundaries.
            guard let reference = entry.reference, reference.contains("/"), reference.contains("!"), !reference.contains(where: \.isWhitespace) else { return false }
            let pattern = "(?<![A-Za-z0-9_./!-])"+NSRegularExpression.escapedPattern(for: reference)+"(?![A-Za-z0-9_./!-])"
            return (task.title+" "+task.detail).range(of: pattern, options: .regularExpression) != nil
        }
    }
    public static func ordered(_ inputs: [TaskSuggestionEvidence], tasks: [DailyTask], now: Date = .now, limit: Int = 40) -> [TaskSuggestionEvidence] {
        var unique: [String: TaskSuggestionEvidence] = [:]
        for item in inputs where item.fresh && !item.suppressed && !isTracked(item, tasks: tasks) {
            if let old = unique[item.suggestion.sourceKey], score(old, now: now) >= score(item, now: now) { continue }
            unique[item.suggestion.sourceKey] = item
        }
        return unique.values.sorted {
            let left = score($0, now: now), right = score($1, now: now)
            if left != right { return left > right }
            if $0.suggestion.signalAt != $1.suggestion.signalAt { return ($0.suggestion.signalAt ?? .distantPast) > ($1.suggestion.signalAt ?? .distantPast) }
            return $0.id < $1.id
        }.prefix(max(0, limit)).map { $0 }
    }
    private static func score(_ item: TaskSuggestionEvidence, now: Date) -> Int {
        let signal: Int = switch item.signal {
        case .followUp: 500
        case .feedback: 180
        case .mention: 160
        case .pipeline: 140
        case .review: 100
        case .sourceRule: 80
        case .email: 40
        }
        let priority = switch item.suggestion.priority { case .urgent: 90; case .high: 60; case .normal: 20; case .routine: 0 }
        let recent = item.suggestion.signalAt.map { now.timeIntervalSince($0) >= 0 && now.timeIntervalSince($0) < 86_400 ? 15 : 0 } ?? 0
        return signal + priority + (item.explicitReply ? 200 : 0) + (item.focused ? 120 : 0) + (item.projectID != nil ? 30 : 0) + recent
    }
}
