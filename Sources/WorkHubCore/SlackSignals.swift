import Foundation

public struct SlackChannel: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let isPrivate: Bool

    public init(id: String, name: String, isPrivate: Bool = false) {
        self.id = id
        self.name = name
        self.isPrivate = isPrivate
    }
}

/// A minimal signal derived from a selected channel. It intentionally omits
/// message text and author profile data.
public struct SlackMentionSignal: Equatable, Identifiable, Sendable {
    public let id: String
    public let channelID: String
    public let channelName: String
    public let timestamp: Date
    public let channelURL: URL

    public var sourceKey: String { "slack-mention-\(channelID)-\(id)" }

    public init(id: String, channelID: String, channelName: String, timestamp: Date, channelURL: URL) {
        self.id = id
        self.channelID = channelID
        self.channelName = channelName
        self.timestamp = timestamp
        self.channelURL = channelURL
    }
}

public enum SlackSignalFreshness {
    public static let staleAfter: TimeInterval = 15 * 60

    public static func isStale(lastSuccess: Date?, now: Date = .now) -> Bool {
        guard let lastSuccess else { return false }
        return lastSuccess > now || now.timeIntervalSince(lastSuccess) >= staleAfter
    }
}

public enum SlackHistoryPageDecision: Equatable, Sendable {
    case complete
    case next(String)
    case partial
}

/// Validates cursor-based Slack history paging before another request is made.
public enum SlackHistoryPagination {
    public static let maximumPagesPerChannel = 3

    public static func decision(
        hasMore: Bool?,
        nextCursor: String?,
        seenCursors: Set<String>,
        pageIndex: Int,
        maximumPages: Int = maximumPagesPerChannel
    ) -> SlackHistoryPageDecision {
        guard let hasMore else { return .partial }
        guard hasMore else { return .complete }
        guard maximumPages > 0, pageIndex >= 0, pageIndex < maximumPages - 1,
              let cursor = nextCursor?.trimmingCharacters(in: .whitespacesAndNewlines),
              !cursor.isEmpty, !seenCursors.contains(cursor) else { return .partial }
        return .next(cursor)
    }
}

public struct SlackMessageCandidate: Sendable {
    public let timestamp: String
    public let text: String
    public let userID: String?
    public let botID: String?

    public init(timestamp: String, text: String, userID: String? = nil, botID: String? = nil) {
        self.timestamp = timestamp
        self.text = text
        self.userID = userID
        self.botID = botID
    }
}

public struct SlackSetuTriageSignal: Equatable, Identifiable, Sendable {
    public enum Category: String, Codable, CaseIterable, Sendable {
        case onCallAlert
        case incidentUpdate
        case mergeRequestFollowUp
        case directAsk
        case FYI
        case uncertain

        public var displayName: String {
            switch self {
            case .onCallAlert: "On-call alert"
            case .incidentUpdate: "Incident update"
            case .mergeRequestFollowUp: "MR follow-up"
            case .directAsk: "Direct ask"
            case .FYI: "FYI"
            case .uncertain: "Needs review"
            }
        }

        public var priority: DailyTaskPriority {
            switch self {
            case .onCallAlert: .urgent
            case .directAsk, .mergeRequestFollowUp: .high
            case .incidentUpdate, .FYI, .uncertain: .normal
            }
        }
    }

    public enum Confidence: String, Codable, Sendable {
        case high
        case medium
        case low
    }

    public let id: String
    public let channelID: String
    public let channelName: String
    public let timestamp: Date
    public let channelURL: URL
    public let category: Category
    public let confidence: Confidence
    /// Describes the local rule that matched; never contains message excerpts.
    public let evidence: String

    public var sourceKey: String { "slack-setu-\(channelID)-\(id)" }

    public init(id: String, channelID: String, channelName: String, timestamp: Date, channelURL: URL, category: Category, confidence: Confidence, evidence: String) {
        self.id = id
        self.channelID = channelID
        self.channelName = channelName
        self.timestamp = timestamp
        self.channelURL = channelURL
        self.category = category
        self.confidence = confidence
        self.evidence = evidence
    }
}

/// A body-free, high-confidence security signal from explicitly selected
/// channels. Message text is inspected only while applying local rules.
public struct SlackSecuritySignal: Equatable, Identifiable, Sendable {
    public let id: String
    public let channelID: String
    public let channelName: String
    public let timestamp: Date
    public let channelURL: URL

    public var sourceKey: String { "slack-security-\(channelID)-\(id)" }

    public init(id: String, channelID: String, channelName: String, timestamp: Date, channelURL: URL) {
        self.id = id
        self.channelID = channelID
        self.channelName = channelName
        self.timestamp = timestamp
        self.channelURL = channelURL
    }
}

public enum SlackSecuritySignalParser {
    public static func signals(messages: [SlackMessageCandidate], channel: SlackChannel, teamID: String, since: Date, now: Date = .now) -> [SlackSecuritySignal] {
        guard !channel.isPrivate,
              let channelURL = URL(string: "https://app.slack.com/client/\(teamID)/\(channel.id)") else { return [] }
        let matches: [SlackSecuritySignal] = messages.compactMap { message in
            guard let epoch = Double(message.timestamp), epoch.isFinite else { return nil }
            let timestamp = Date(timeIntervalSince1970: epoch)
            guard timestamp >= since, timestamp <= now.addingTimeInterval(60), isHighConfidenceConcern(message.text) else { return nil }
            return SlackSecuritySignal(id: message.timestamp, channelID: channel.id, channelName: channel.name, timestamp: timestamp, channelURL: channelURL)
        }.sorted { $0.timestamp > $1.timestamp }
        var seen = Set<String>()
        return matches.filter { seen.insert($0.sourceKey).inserted }
    }

    public static func isHighConfidenceConcern(_ rawText: String) -> Bool {
        let text = rawText.lowercased()
        let securityFinding = matches(#"\b(cve-\d{4}-\d{4,}|vulnerabilit(y|ies)|security advisory|security finding|secret (exposed|leaked)|credential(s)? (exposed|leaked)|token (exposed|leaked)|confirmed breach|actively exploited|active exploit)\b"#, in: text)
        guard securityFinding else { return false }
        let findingTerms = #"(cve-\d{4}-\d{4,}|vulnerabilit(y|ies)|security advisory|security finding|secret|credential|token|breach|exploit)"#
        let negatedBefore = #"\b(no|not|never|false positive|resolved|fixed|patched)\b.{0,50}\b"# + findingTerms + #"\b"#
        let resolvedAfter = #"\b"# + findingTerms + #"\b.{0,50}\b(no longer|not exploitable|not vulnerable|false positive|resolved|fixed|patched|mitigated)\b"#
        return !matches(negatedBefore, in: text) && !matches(resolvedAfter, in: text)
    }

    private static func matches(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}

/// Classifies messages from one user-configured immutable Slack sender ID.
/// Text is read only for the duration of classification and never returned.
public enum SlackSetuTriageParser {
    public static func isValidSenderID(_ value: String) -> Bool {
        value.range(of: #"^[A-Z0-9]{2,64}$"#, options: .regularExpression) != nil
    }

    public static func signals(
        messages: [SlackMessageCandidate],
        senderID: String,
        channel: SlackChannel,
        teamID: String,
        since: Date,
        now: Date = .now
    ) -> [SlackSetuTriageSignal] {
        guard isValidSenderID(senderID),
              let channelURL = URL(string: "https://app.slack.com/client/\(teamID)/\(channel.id)") else { return [] }
        let matches: [SlackSetuTriageSignal] = messages.compactMap { message in
            guard message.userID == senderID || message.botID == senderID,
                  let epoch = Double(message.timestamp), epoch.isFinite else { return nil }
            let timestamp = Date(timeIntervalSince1970: epoch)
            guard timestamp >= since, timestamp <= now.addingTimeInterval(60) else { return nil }
            let result = classify(message.text)
            return SlackSetuTriageSignal(
                id: message.timestamp,
                channelID: channel.id,
                channelName: channel.name,
                timestamp: timestamp,
                channelURL: channelURL,
                category: result.category,
                confidence: result.confidence,
                evidence: result.evidence
            )
        }.sorted { $0.timestamp > $1.timestamp }
        var seen = Set<String>()
        return matches.filter { seen.insert($0.sourceKey).inserted }
    }

    private static func classify(_ rawText: String) -> (category: SlackSetuTriageSignal.Category, confidence: SlackSetuTriageSignal.Confidence, evidence: String) {
        let text = rawText.lowercased()
        if matches(#"\b(sev[- ]?[01]|sev[- ]?2|on[- ]call|paging|paged|page you|critical alert)\b"#, in: text) {
            return (.onCallAlert, .high, "Matched local on-call or severity terms")
        }
        if matches(#"\b(incident|outage|degraded|mitigation|postmortem)\b"#, in: text) {
            return (.incidentUpdate, .high, "Matched local incident or service-health terms")
        }
        if matches(#"\b(merge request|pull request|mr|pr)\b|!\d+"#, in: text) {
            return (.mergeRequestFollowUp, .medium, "Matched local merge-request terms")
        }
        if matches(#"\b(can you|could you|would you|please|need you to|action required)\b"#, in: text) {
            return (.directAsk, .medium, "Matched local request wording")
        }
        if matches(#"\b(fyi|for your information|for awareness|no action needed)\b"#, in: text) {
            return (.FYI, .medium, "Matched local informational wording")
        }
        return (.uncertain, .low, "No local triage rule matched; review in Slack")
    }

    private static func matches(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}

public enum SlackSignalParser {
    public static func directMentions(
        messages: [SlackMessageCandidate],
        userID: String,
        channel: SlackChannel,
        teamID: String,
        since: Date,
        now: Date = .now
    ) -> [SlackMentionSignal] {
        guard let channelURL = URL(string: "https://app.slack.com/client/\(teamID)/\(channel.id)") else { return [] }
        let matches: [SlackMentionSignal] = messages.compactMap { message in
            guard let epoch = Double(message.timestamp), epoch.isFinite else { return nil }
            let timestamp = Date(timeIntervalSince1970: epoch)
            guard timestamp >= since, timestamp <= now.addingTimeInterval(60),
                  containsDirectMention(message.text, userID: userID) else { return nil }
            return SlackMentionSignal(id: message.timestamp, channelID: channel.id, channelName: channel.name, timestamp: timestamp, channelURL: channelURL)
        }.sorted { $0.timestamp < $1.timestamp }
        var seen = Set<String>()
        return matches.filter { seen.insert($0.sourceKey).inserted }
    }

    public static func containsDirectMention(_ text: String, userID: String) -> Bool {
        guard !userID.isEmpty else { return false }
        let marker = "<@\(userID)"
        var searchStart = text.startIndex
        while let range = text.range(of: marker, range: searchStart..<text.endIndex) {
            if range.upperBound < text.endIndex {
                let next = text[range.upperBound]
                if next == ">" || next == "|" { return true }
            }
            searchStart = range.upperBound
        }
        return false
    }
}
