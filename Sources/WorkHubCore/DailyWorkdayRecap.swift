import Foundation

/// Formats a local-only review of today's task and meeting actions plus the
/// source follow-ups currently held in memory. It never infers attendance or
/// that a loaded provider snapshot is current.
public enum DailyWorkdayRecap {
    /// Describes only the current connection/scope and bounded local ledger
    /// metadata. It never implies that an unchecked or stale source is clear.
    public static func sourceCheckLine(
        source: String,
        isConnected: Bool,
        scopeIsSelected: Bool = true,
        scopeNote: String? = nil,
        latestRecord: SourceSyncLedgerRecord?,
        historyAvailable: Bool,
        staleAfter: TimeInterval,
        now: Date = .now
    ) -> String {
        guard isConnected else { return "\(source) · not connected" }
        let prefix = "\(source) · "
        guard scopeIsSelected else {
            return prefix + ([scopeNote, "unchecked"].compactMap { $0 }.joined(separator: "; "))
        }
        guard historyAvailable else { return prefix + "local refresh history unavailable" }
        guard let latestRecord else {
            return prefix + ([scopeNote, "no refresh recorded locally"].compactMap { $0 }.joined(separator: "; "))
        }

        let attempt = latestRecord.attemptedAt.formatted(date: .omitted, time: .shortened)
        var details = switch latestRecord.outcome {
        case .success: "last refresh succeeded at \(attempt)"
        case .partial: "last refresh was partial at \(attempt)"
        case .unavailable: "last refresh was unavailable at \(attempt)"
        }
        if let lastSuccessAt = latestRecord.lastSuccessAt {
            let successTime = lastSuccessAt.formatted(date: .omitted, time: .shortened)
            if SourceFreshness.isStale(lastSuccess: lastSuccessAt, now: now, staleAfter: staleAfter) {
                details += "; last successful data is stale (\(successTime))"
            } else if latestRecord.outcome != .success {
                details += "; last success at \(successTime)"
            }
        } else if latestRecord.outcome != .success {
            details += "; no successful refresh yet"
        }
        return prefix + ([scopeNote, details].compactMap { $0 }.joined(separator: "; "))
    }

    public static func format(
        tasks: DailyTaskDaySummary,
        meetings: MeetingActionDaySummary,
        sourceSuggestions: [LocalTaskSuggestion],
        sourceCoverage: [String] = [],
        day: Date = .now
    ) -> String {
        var sections = ["Day review · \(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))"]

        let urgentCount = tasks.openTasks.filter { $0.priority == .urgent }.count
        let highCount = tasks.openTasks.filter { $0.priority == .high }.count
        let prioritySummary = [
            urgentCount > 0 ? "\(urgentCount) urgent" : nil,
            highCount > 0 ? "\(highCount) high" : nil
        ].compactMap { $0 }.joined(separator: " · ")
        let prioritySuffix = prioritySummary.isEmpty ? "" : " · \(prioritySummary)"
        var taskLines = ["Tasks · \(tasks.completedTasks.count) completed · \(tasks.openTasks.count) open · \(tasks.deferredTasks.count) planned for tomorrow\(prioritySuffix)"]
        let categorySummary = tasks.taskCategoryCounts
            .map { "\($0.category.displayName) \($0.count)" }
            .joined(separator: " · ")
        if !categorySummary.isEmpty { taskLines.append("Categories · \(categorySummary) · categories do not indicate urgency") }
        appendTaskList("Completed", tasks.completedTasks, to: &taskLines)
        appendTaskList("Overdue", tasks.overdueTasks, to: &taskLines)
        let overdueIDs = Set(tasks.overdueTasks.map(\.id))
        let dueToday = tasks.openTasks.filter { !overdueIDs.contains($0.id) }
        appendTaskList("Still open today", dueToday, to: &taskLines)
        appendTaskList("Tomorrow", tasks.deferredTasks, to: &taskLines)
        sections.append(taskLines.joined(separator: "\n"))

        if meetings.total == 0 {
            sections.append("Meeting actions · none recorded today")
        } else {
            sections.append("Meeting actions · \(meetings.joined) Join action(s) selected · \(meetings.snoozed) snoozed · \(meetings.dismissed) dismissed · \(meetings.skipped) marked skipped. These are local choices, not confirmed attendance.")
        }

        if sourceCoverage.isEmpty {
            sections.append("Source checks · no coverage summary available; this recap is not an all-clear.")
        } else {
            sections.append("Source checks ·\n" + sourceCoverage.map { "• \($0)" }.joined(separator: "\n"))
        }

        let sourceCounts = Dictionary(grouping: sourceSuggestions, by: \.sourceLabel)
            .mapValues(\.count)
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
        if sourceCounts.isEmpty {
            sections.append("Loaded source follow-ups · none currently held in this session. This is not an all-clear: check Overview for disconnected, unchecked, stale, or unavailable sources.")
        } else {
            let counts = sourceCounts.map { "\($0.key) \($0.value)" }.joined(separator: " · ")
            var sourceLines = ["Loaded source follow-ups · \(counts) · may be stale; check Overview freshness"]
            let rankedSuggestions = sourceSuggestions.sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                if lhs.sourceLabel != rhs.sourceLabel { return lhs.sourceLabel.localizedCaseInsensitiveCompare(rhs.sourceLabel) == .orderedAscending }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
            for suggestion in rankedSuggestions.prefix(5) {
                let flattenedTitle = String(suggestion.title.map { character in
                    character.isNewline || character.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) ? " " : character
                })
                let title = String(flattenedTitle.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(120))
                guard !title.isEmpty else { continue }
                let priority = switch suggestion.priority {
                case .urgent: "URGENT · "
                case .high: "HIGH · "
                case .routine: "Routine · "
                case .normal: ""
                }
                sourceLines.append("• \(priority)\(suggestion.sourceLabel) · \(title)")
            }
            if rankedSuggestions.count > 5 { sourceLines.append("• and \(rankedSuggestions.count - 5) more") }
            sections.append(sourceLines.joined(separator: "\n"))
        }

        return sections.joined(separator: "\n\n")
    }

    private static func appendTaskList(_ heading: String, _ tasks: [DailyTask], to lines: inout [String]) {
        guard !tasks.isEmpty else { return }
        lines.append("\(heading) · \(tasks.count)")
        for task in tasks.prefix(5) {
            let title = String(task.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
            let priority = switch task.priority {
            case .urgent?: "URGENT · "
            case .high?: "HIGH · "
            case .routine?: "Routine · "
            default: ""
            }
            lines.append("• \(priority)\(title)")
        }
        if tasks.count > 5 { lines.append("• and \(tasks.count - 5) more") }
    }
}
