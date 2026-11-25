import Foundation

/// Topic hints affect the chat badge, never task urgency, ownership, alert
/// eligibility or source permissions. Mixed topics stay general for the model.
public enum AssistantEvidenceCategory {
    public static func slackTopic(_ text: String) -> LocalWorkAssistantChat.InsightCategory {
        if SlackSecuritySignalParser.isHighConfidenceConcern(text) { return .security }
        let patterns: [(String, LocalWorkAssistantChat.InsightCategory)] = [
            (#"\b(?:pipelines?|builds?|deployments?|rollouts?|canary|ci/cd|continuous integration)\b"#, .buildPipeline),
            (#"\b(?:merge requests?|pull requests?|code reviews?)\b"#, .mergeRequestReview),
            (#"\b(?:meetings?|standups?|stand-ups?|calendar invites?)\b"#, .meeting),
            (#"\b(?:incidents?|on-call|on call|sev[0-3])\b"#, .onCallIncident)
        ]
        let matches = patterns.compactMap { pattern, category in text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) == nil ? nil : category }
        return matches.count == 1 ? matches[0] : .FYI
    }
    public static func resolve(_ proposed: LocalWorkAssistantChat.InsightCategory, cited: Set<LocalWorkAssistantChat.InsightCategory>, specificTopics: Set<LocalWorkAssistantChat.InsightCategory> = []) -> LocalWorkAssistantChat.InsightCategory {
        if proposed == .general || proposed == .uncertain { return proposed }
        if cited == [.uncertain] { return .uncertain }
        let specific = cited.subtracting([.general, .uncertain, .task, .FYI])
        // Prefer a single explicit topic only when every cited specific hint
        // agrees. Generic MR-family hints do not lock an answer's subtopic;
        // mixed evidence, uncertainty and possible security stay flexible.
        if specificTopics.count == 1, specificTopics == specific, let known = specificTopics.first, proposed != .security { return known }
        if specific.count == 1, let known = specific.first {
            if proposed == .task || proposed == .FYI { return known }
            // A quoted mention of "email"/"meeting" must not relabel a
            // single clearly typed source. Keep engineering subtopics flexible.
            if [.importantEmail, .meeting].contains(proposed), !cited.contains(proposed) { return known }
        }
        if proposed == .task, cited.count == 1 { return cited.first ?? proposed }
        return proposed
    }
}
