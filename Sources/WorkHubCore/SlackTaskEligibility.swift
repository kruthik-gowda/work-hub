import Foundation

/// Host decisions, before any model input. Unknown is held, never promoted to
/// a verification task. Project matching cannot establish personal ownership.
public enum SlackTaskEligibility {
    public enum Reason: String, Sendable {
        case eligibleDirect = "Direct request to you"
        case eligibleIssue = "Open Jira issue assigned to your connected Jira account"
        case eligibleDuty = "Request to your currently confirmed on-call group"
        case closed = "Linked Jira work is Done"
        case jiraUnknown = "Current Jira status could not be verified"
        case otherRecipient = "No confirmed personal assignment or current duty"
        case notification = "Notification or FYI, not a personal request"
        public var eligible: Bool { [.eligibleDirect, .eligibleIssue, .eligibleDuty].contains(self) }
    }
    public struct Duty: Equatable, Sendable {
        public let groupID: String
        public let endsAt: Date
        public let checkedAt: Date
        public init(groupID: String, endsAt: Date, checkedAt: Date) { self.groupID = groupID; self.endsAt = endsAt; self.checkedAt = checkedAt }
        public func current(now: Date) -> Bool { groupID.range(of: #"^S[A-Z0-9]{1,63}$"#, options: .regularExpression) != nil && endsAt > now && checkedAt <= now.addingTimeInterval(60) && now.timeIntervalSince(checkedAt) <= 300 }
    }
    public struct Row: Sendable {
        public let message: SlackContextMessage
        public let keys: [String]
        public let reason: Reason
    }
    public struct Report: Sendable {
        public let rows: [Row]
        public let checkedAt: Date
        public let validUntil: Date
        public func fresh(now: Date = .now) -> Bool { checkedAt <= now.addingTimeInterval(60) && now < validUntil }
        public var eligibleMessages: [SlackContextMessage] { rows.filter { $0.reason.eligible }.map(\.message) }
        public var needsJira: Bool { rows.contains { $0.reason == .jiraUnknown } }
        public var summary: String {
            let closed = rows.filter { $0.reason == .closed }.count, unknown = rows.filter { $0.reason == .jiraUnknown }.count
            let other = rows.filter { !$0.reason.eligible && $0.reason != .closed && $0.reason != .jiraUnknown }.count
            return "Personal-action check: \(eligibleMessages.count) eligible messages; \(closed) with Done work excluded; \(other) without a confirmed personal request excluded; \(unknown) held for unavailable Jira status. Checked \(checkedAt.formatted()). This covers the retained sample only."
        }
    }
    public static func keys(in text: String) -> [String] {
        let pattern = #"(?<![\p{L}\p{N}_-])[A-Z][A-Z0-9]{1,14}-[1-9][0-9]{0,8}(?![\p{L}\p{N}_-])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var seen = Set<String>()
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text).map { String(text[$0]) } }.filter { seen.insert($0).inserted }
    }
    public static func ambiguousSite(_ text: String, origin: String?) -> Bool {
        guard let origin, let expectedHost = URL(string: origin)?.host else { return false }
        let regex = try? NSRegularExpression(pattern: #"https?://[^\s<>|\"]+"#)
        return (regex?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []).contains { match in
            guard let range = Range(match.range, in: text), let url = URL(string: String(text[range])), url.path.hasPrefix("/browse/"), !keys(in: url.path).isEmpty else { return false }
            return url.scheme != "https" || url.host?.lowercased() != expectedHost.lowercased() || url.user != nil || url.password != nil || url.port != nil
        }
    }
    public static func referencedKeys(_ messages: [SlackContextMessage], siteOrigin: String? = nil) -> [String] {
        var seen = Set<String>(); return messages.filter { !ambiguousSite($0.excerpt, origin: siteOrigin) }.flatMap { keys(in: $0.excerpt) }.filter { seen.insert($0).inserted }
    }
    public static func assess(messages: [SlackContextMessage], issues: [String: JiraIssueStatus], jiraAccountID: String?, duty: Duty? = nil, now: Date = .now, siteOrigin: String? = nil) -> Report {
        let rows = messages.map { message -> Row in
            let keys = keys(in: message.excerpt)
            func row(_ reason: Reason) -> Row { .init(message: message, keys: keys, reason: reason) }
            guard message.isValid else { return row(.otherRecipient) }
            func status(_ key: String) -> JiraIssueStatus? { guard let value = issues[key], value.key == key, value.fresh(now: now) else { return nil }; return value }
            if !keys.isEmpty && ambiguousSite(message.excerpt, origin: siteOrigin) { return row(.jiraUnknown) }
            if keys.contains(where: { status($0)?.state == .done }) { return row(.closed) }
            // Mixed open/closed messages are conservatively held out as well;
            // create a separate direct request for the remaining work.
            if keys.contains(where: { status($0)?.state != .open }) { return row(.jiraUnknown) }
            if let jiraAccountID, !jiraAccountID.isEmpty, keys.contains(where: { status($0)?.assigneeID == jiraAccountID }) { return row(.eligibleIssue) }
            let text = message.excerpt.lowercased()
            let notification = text.range(of: #"\b(?:created a task|created an issue|commented on merge request|opened merge request|merged merge request|removed tag|taking time off)\b"#, options: .regularExpression) != nil
            guard message.authorID != nil, message.authorID != message.accountUserID, message.isBot == false, !notification else { return row(.notification) }
            // Require the request next to the exact recipient. CC, quoted tags,
            // "Alice requested Bob to review" and names elsewhere are not enough.
            func requested(_ tag: String) -> Bool {
                let action = #"(?:please|pls|can you|could you|would you|will you|need you to|do we have|could we|review|check|investigate|confirm|share|send|update|help|take a look)\b"#
                let prefix = #"(?:\A|[.!?\n]\s*|\bhey\s+|\bhi\s+|\bplease\s+|\bpls\s+)"#
                return text.range(of: prefix+tag+#"[\s,:;-]*"#+action, options: .regularExpression) != nil
            }
            let personalTag = "<@"+NSRegularExpression.escapedPattern(for: message.accountUserID.lowercased())+#"(?:\|[^>\n]+)?>"#
            if requested(personalTag) { return row(.eligibleDirect) }
            if let duty, duty.current(now: now), requested("<!subteam\\^"+NSRegularExpression.escapedPattern(for: duty.groupID.lowercased())+#"(?:\|[^>\n]+)?>"#) { return row(.eligibleDuty) }
            let request = text.range(of: #"\b(?:please|pls|can you|could you|would you|will you|need you to|who can|can someone|do we have)\b"#, options: .regularExpression) != nil
            guard request else { return row(.notification) }
            return row(.otherRecipient)
        }
        var until = now.addingTimeInterval(300)
        for row in rows where row.reason.eligible {
            for key in row.keys { if let issue = issues[key] { until = min(until, issue.checkedAt.addingTimeInterval(300)) } }
            if row.reason == .eligibleDuty, let duty { until = min(until, duty.endsAt, duty.checkedAt.addingTimeInterval(300)) }
        }
        return .init(rows: rows, checkedAt: now, validUntil: until)
    }
}
