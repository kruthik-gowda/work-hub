import Foundation

/// Produces a deterministic, deduplicated view of source follow-ups without
/// changing or persisting the provider suggestions themselves.
public enum DailyBriefingRanker {
    public static func ordered(_ suggestions: [LocalTaskSuggestion], limit: Int = 8) -> [LocalTaskSuggestion] {
        var uniqueBySourceKey: [String: LocalTaskSuggestion] = [:]
        for suggestion in suggestions {
            guard let existing = uniqueBySourceKey[suggestion.sourceKey] else {
                uniqueBySourceKey[suggestion.sourceKey] = suggestion
                continue
            }
            if suggestion.priority > existing.priority {
                uniqueBySourceKey[suggestion.sourceKey] = suggestion
            }
        }

        return uniqueBySourceKey.values.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            if lhs.signalAt != rhs.signalAt { return (lhs.signalAt ?? .distantPast) > (rhs.signalAt ?? .distantPast) }
            let sourceOrder = lhs.sourceLabel.localizedCaseInsensitiveCompare(rhs.sourceLabel)
            if sourceOrder != .orderedSame { return sourceOrder == .orderedAscending }
            let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return lhs.sourceKey < rhs.sourceKey
        }.prefix(max(0, limit)).map { $0 }
    }

    /// Keeps urgent work first and rotates sources within each urgency tier,
    /// so a burst of MR notifications cannot hide a direct Slack ask or mail.
    public static func balanced(_ suggestions: [LocalTaskSuggestion], limit: Int = 5) -> [LocalTaskSuggestion] {
        let sorted = ordered(suggestions, limit: suggestions.count)
        var result: [LocalTaskSuggestion] = []
        for priority in [DailyTaskPriority.urgent, .high, .normal, .routine] {
            let tier = sorted.filter { $0.priority == priority }
            var sources: [String] = []
            var groups: [String: [LocalTaskSuggestion]] = [:]
            for item in tier {
                if groups[item.sourceLabel] == nil { sources.append(item.sourceLabel) }
                groups[item.sourceLabel, default: []].append(item)
            }
            let rounds = groups.values.map(\.count).max() ?? 0
            for round in 0..<rounds {
                for source in sources {
                    if let items = groups[source], round < items.count { result.append(items[round]) }
                }
            }
        }
        return Array(result.prefix(max(0, limit)))
    }
}
