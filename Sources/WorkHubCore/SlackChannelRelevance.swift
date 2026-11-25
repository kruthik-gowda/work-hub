import Foundation

public struct SlackRelevanceContext: Sendable {
    public let projects: [String]
    public let roles: [String]
    public let emailSubjects: [String]
    public init(projects: [String], roles: [String], emailSubjects: [String]) {
        self.projects = Array(projects.prefix(50))
        self.roles = Array(roles.prefix(8))
        self.emailSubjects = Array(emailSubjects.prefix(25))
    }
}

public struct SlackChannelActivityEvidence: Sendable {
    public let channelID: String
    public let directMentions: Int
    public let ownMessages: Int
    public init(channelID: String, directMentions: Int, ownMessages: Int) {
        self.channelID = channelID
        self.directMentions = min(max(0, directMentions), 15)
        self.ownMessages = min(max(0, ownMessages), 15)
    }
}

public struct SlackChannelRecommendation: Codable, Equatable, Sendable {
    public let channel: SlackChannel
    public let score: Int
    public let reasons: [String]
}

/// Local, explainable relevance, not model training. No message text, email
/// subjects, or project context is retained in the result.
public enum SlackChannelRelevance {
    public static let maximumCandidates = 8
    public static let maximumHistoryMessages = 15
    public static let lookback: TimeInterval = 7 * 24 * 60 * 60

    private static let ignored: Set<String> = [
        "setu", "team", "channel", "group", "review", "merge", "request", "updated", "important", "unread",
        "from", "this", "that", "with", "your", "have", "will", "subject", "email", "notification", "update", "updates",
        "gitlab", "github", "google", "gmail", "work", "personal", "main", "master", "on", "call", "oncall"
    ]

    private static func terms(_ strings: [String]) -> Set<String> {
        var values = Set(strings.flatMap { String($0.prefix(300)).lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted) }
            .filter { ($0.count >= 3 || $0 == "fe" || $0 == "be") && !ignored.contains($0) && $0.rangeOfCharacter(from: .letters) != nil })
        if !values.isDisjoint(with: ["fe", "frontend", "front"]) { values.subtract(["fe", "front"]); values.insert("frontend") }
        if !values.isDisjoint(with: ["be", "backend"]) { values.subtract(["be"]); values.insert("backend") }
        return values
    }

    public static func ranked(channels: [SlackChannel], context: SlackRelevanceContext, activity: [SlackChannelActivityEvidence] = []) -> [SlackChannelRecommendation] {
        let projectTerms = terms(context.projects)
        let roleTerms = terms(context.roles)
        let mailTerms = terms(context.emailSubjects)
        let evidence = Dictionary(activity.map { ($0.channelID, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        return channels.filter { !$0.isPrivate && seen.insert($0.id).inserted }.compactMap { channel in
            let channelTerms = terms([channel.name])
            let projects = channelTerms.intersection(projectTerms)
            let roles = channelTerms.intersection(roleTerms)
            let mail = channelTerms.intersection(mailTerms).subtracting(projects.union(roles))
            var score = min(projects.count, 3) * 7 + min(roles.count, 3) * 8 + min(mail.count, 2) * 2
            var reasons: [String] = []
            if !roles.isEmpty { reasons.append("Matches on-call context: \(roles.sorted().joined(separator: ", "))") }
            if !projects.isEmpty { reasons.append("Matches current MR projects: \(projects.sorted().joined(separator: ", "))") }
            if !mail.isEmpty { reasons.append("Matches recent email subjects") }
            if let activity = evidence[channel.id] {
                if activity.directMentions > 0 {
                    score += 12 + min(activity.directMentions, 3) * 2
                    reasons.append("\(activity.directMentions) direct mention(s) in sampled history")
                }
                if activity.ownMessages > 0 {
                    score += 10 + min(activity.ownMessages, 3) * 2
                    reasons.append("You posted in sampled history")
                }
            }
            guard score >= 7 else { return nil }
            return SlackChannelRecommendation(channel: channel, score: score, reasons: reasons)
        }.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            let order = $0.channel.name.localizedCaseInsensitiveCompare($1.channel.name)
            return order == .orderedSame ? $0.channel.id < $1.channel.id : order == .orderedAscending
        }
    }
}
