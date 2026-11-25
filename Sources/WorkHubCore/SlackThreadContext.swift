import Foundation

/// Minimal read projection shared by history and thread replies. Attachments,
/// files, blocks and profile data are deliberately not represented.
public struct SlackConversationReadPage: Decodable, Sendable {
    public struct Metadata: Decodable, Sendable { public let next_cursor: String? }
    public struct Message: Decodable, Sendable {
        public let ts: String
        public let text: String?
        public let user: String?
        public let bot_id: String?
        public let subtype: String?
        public let thread_ts: String?
        public let reply_count: Int?
    }
    public let ok: Bool
    public let messages: [Message]?
    public let has_more: Bool?
    public let error: String?
    public let response_metadata: Metadata?
}

public enum SlackThreadContextError: LocalizedError {
    case invalid
    public var errorDescription: String? { "Slack's thread response did not match the requested conversation. Its text was discarded." }
}

public enum SlackThreadContext {
    public static let maximumThreads = 3
    public static let maximumMessages = 15
    public static func isTimestamp(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { (1...16).contains($0.utf8.count) && $0.utf8.allSatisfy { (48...57).contains($0) } } && Double(value)?.isFinite == true
    }
    /// A current-window root is requested inclusively. Require that exact root
    /// and exact parent references on every reply before any text is retained.
    /// This is bounded context, never proof of a full thread or task ownership.
    public static func replies(from page: SlackConversationReadPage, root: String, since: Date, through: Date, requireRoot: Bool = true) throws -> (messages: [SlackConversationReadPage.Message], partial: Bool) {
        guard isTimestamp(root), since.timeIntervalSince1970.isFinite, through.timeIntervalSince1970.isFinite,
              since <= through, through.timeIntervalSince(since) <= 7 * 86_400,
              let rootSeconds = Double(root), rootSeconds >= since.timeIntervalSince1970, rootSeconds <= through.timeIntervalSince1970,
              page.ok, let messages = page.messages,
              !requireRoot || (messages.first?.ts == root && (messages.first?.thread_ts.map({ $0 == root }) ?? true)) else { throw SlackThreadContextError.invalid }
        var seen = Set<String>(), replies: [SlackConversationReadPage.Message] = []
        var partial = page.has_more != false || page.response_metadata?.next_cursor?.isEmpty == false || messages.count > maximumMessages
        for message in messages.prefix(maximumMessages) {
            guard isTimestamp(message.ts), message.ts == root ? (message.thread_ts == nil || message.thread_ts == root) : message.thread_ts == root else { throw SlackThreadContextError.invalid }
            guard seen.insert(message.ts).inserted else { partial = true; continue }
            guard let seconds = Double(message.ts), seconds >= since.timeIntervalSince1970, seconds <= through.timeIntervalSince1970 else { partial = true; continue }
            if message.ts != root { replies.append(message) }
        }
        partial = partial || max(0, messages.first?.reply_count ?? 0) > replies.count
        return (replies, partial)
    }
}

public struct SlackAssistantContext: Sendable {
    public let text: String
    public let references: Set<String>
    public let categoryByReference: [String: LocalWorkAssistantChat.InsightCategory]
    public let links: [String: URL]
    public let isPartial: Bool
    public let coverage: String
    public let records: [AssistantEvidenceRecord]
    public let messages: [SlackContextMessage]
    public let successfulHistoryPages: Int
    public init(text: String, references: Set<String>, categoryByReference: [String: LocalWorkAssistantChat.InsightCategory], links: [String: URL], isPartial: Bool, coverage: String, records: [AssistantEvidenceRecord] = [], messages: [SlackContextMessage] = [], successfulHistoryPages: Int = 0) {
        self.successfulHistoryPages = successfulHistoryPages
        self.messages = messages
        self.text = text; self.references = references; self.categoryByReference = categoryByReference
        self.links = links; self.isPartial = isPartial; self.coverage = coverage; self.records = records
    }
}
