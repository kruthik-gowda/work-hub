import Foundation

public struct RootlyIncidentCandidate: Sendable {
    public let id: String
    public let number: Int?
    public let title: String
    public let status: String
    public let severity: String?
    public let updatedAt: String?
    public let url: String?
    public let slackChannelName: String?
    public let slackChannelURL: String?

    public init(id: String, number: Int?, title: String, status: String, severity: String?, updatedAt: String?, url: String?, slackChannelName: String?, slackChannelURL: String?) {
        self.id = id; self.number = number; self.title = title; self.status = status; self.severity = severity
        self.updatedAt = updatedAt; self.url = url; self.slackChannelName = slackChannelName; self.slackChannelURL = slackChannelURL
    }
}

public struct RootlyIncidentMetadata: Equatable, Sendable {
    public let id: String
    public let number: Int?
    public let title: String
    public let status: String
    public let severity: String?
    public let updatedAt: String?
    public let url: URL?
    public let slackChannelName: String?
    public let slackChannelURL: URL?
}

public struct RootlyIncidentListResponse: Decodable, Sendable {
    public let data: [RootlyIncidentResource]
    public let meta: RootlyIncidentPageMetadata?
}

public struct RootlyIncidentPageMetadata: Decodable, Sendable {
    public let next_cursor: String?
}

public enum RootlyIncidentPageDecision: Equatable, Sendable {
    case complete
    case next(String)
    case partial
}

/// Conservatively evaluates Rootly cursor metadata before another request.
/// A full page without a cursor is ambiguous and must not imply completeness.
public enum RootlyIncidentPagination {
    public static let pageSize = 100
    public static let maximumPages = 3

    public static func decision(
        itemCount: Int,
        nextCursor: String?,
        seenCursors: Set<String>,
        pageIndex: Int
    ) -> RootlyIncidentPageDecision {
        guard itemCount >= 0, pageIndex >= 0, pageIndex < maximumPages else { return .partial }
        let cursor = nextCursor?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let cursor, !cursor.isEmpty else {
            return itemCount >= pageSize ? .partial : .complete
        }
        guard !seenCursors.contains(cursor), pageIndex < maximumPages - 1 else { return .partial }
        return .next(cursor)
    }
}

public struct RootlyIncidentResource: Decodable, Sendable {
    public let id: String
    public let attributes: RootlyIncidentAttributes

    public var safeMetadata: RootlyIncidentMetadata? {
        RootlyIncidentParser.active([RootlyIncidentCandidate(
            id: id, number: attributes.sequential_id, title: attributes.title, status: attributes.status,
            severity: attributes.severity?.data?.attributes.name, updatedAt: attributes.updated_at, url: attributes.url,
            slackChannelName: attributes.slack_channel_name, slackChannelURL: attributes.slack_channel_url ?? attributes.slack_channel_deep_link
        )]).first
    }
}

public struct RootlyIncidentAttributes: Decodable, Sendable {
    public let title: String
    public let status: String
    public let sequential_id: Int?
    public let updated_at: String?
    public let url: String?
    public let slack_channel_name: String?
    public let slack_channel_url: String?
    public let slack_channel_deep_link: String?
    public let severity: RootlySeverityRelationship?

}

public struct RootlySeverityRelationship: Decodable, Sendable {
    public let data: RootlySeverityResource?
}

public struct RootlySeverityResource: Decodable, Sendable {
    public let id: String
    public let attributes: RootlySeverityAttributes
}

public struct RootlySeverityAttributes: Decodable, Sendable {
    public let name: String?
}

public enum RootlyIncidentParser {
    private static let activeStatuses: Set<String> = ["started", "in_triage", "mitigated"]

    public static func active(_ candidates: [RootlyIncidentCandidate]) -> [RootlyIncidentMetadata] {
        candidates.compactMap { candidate in
            guard activeStatuses.contains(candidate.status.lowercased()) else { return nil }
            return RootlyIncidentMetadata(id: candidate.id, number: candidate.number, title: candidate.title,
                                          status: candidate.status, severity: candidate.severity, updatedAt: candidate.updatedAt,
                                          url: httpsURL(candidate.url), slackChannelName: candidate.slackChannelName,
                                          slackChannelURL: httpsURL(candidate.slackChannelURL))
        }
    }

    private static func httpsURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, (url.port ?? 443) == 443,
              ["rootly.com", "slack.com"].contains(where: { host == $0 || host.hasSuffix(".\($0)") }) else { return nil }
        return url
    }
}

public enum RootlyIncidentTaskSuggester {
    public static func suggestion(for incident: RootlyIncidentMetadata) -> LocalTaskSuggestion {
        suggestion(for: incident, now: .now)
    }

    public static func suggestion(for incident: RootlyIncidentMetadata, now: Date) -> LocalTaskSuggestion {
        let number = incident.number.map { "#\($0) · " } ?? ""
        let recency = RootlyIncidentRecency(updatedAt: incident.updatedAt, now: now)
        let details = ["Provider status: \(incident.status.replacingOccurrences(of: "_", with: " "))", incident.severity.map { "Severity: \($0)" }, recency.disclosure]
            .compactMap { $0 }.joined(separator: " · ")
        let normalizedSeverity = String((incident.severity?.lowercased() ?? "").filter { $0.isLetter || $0.isNumber })
        let priority: DailyTaskPriority
        if !recency.isRecent { priority = .normal }
        else if normalizedSeverity.contains("critical") || ["sev0", "sev1", "0", "1"].contains(normalizedSeverity) {
            priority = .urgent
        } else if normalizedSeverity.contains("high") || normalizedSeverity == "sev2" || normalizedSeverity == "2" {
            priority = .high
        } else if normalizedSeverity.contains("low") || normalizedSeverity == "sev4" || normalizedSeverity == "4" {
            priority = .routine
        } else {
            priority = .normal
        }
        return LocalTaskSuggestion(
            title: "\(recency.isRecent ? "Review incident" : "Verify older or undated incident"): \(number)\(incident.title)",
            detail: details,
            sourceLabel: "Rootly",
            sourceKey: "rootly|incident:\(incident.id)",
            evidenceURL: incident.url,
            priority: priority,
            signalAt: recency.date
        )
    }
}

public struct RootlyIncidentRecency: Sendable {
    public let date: Date?
    public let isRecent: Bool
    public init(updatedAt: String?, now: Date = .now) {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let parsed = updatedAt.flatMap { fractional.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
        date = parsed.flatMap { $0 <= now.addingTimeInterval(300) ? $0 : nil }
        isRecent = date.map { now.timeIntervalSince($0) <= 7 * 24 * 60 * 60 } ?? false
    }
    public var disclosure: String {
        guard let date else { return "Update time unavailable; verify current status in Rootly." }
        return "Updated \(date.formatted(date: .abbreviated, time: .shortened))\(isRecent ? "" : " · older than 7 days; provider still marks it active, not a newly reported incident")."
    }
}
