import Foundation

public enum SlackAssistantWindow: String, CaseIterable, Sendable {
    case today, last24Hours, last7Days
    public var title: String { switch self { case .today: "Today"; case .last24Hours: "Last 24 hours"; case .last7Days: "Last 7 days (168 hours)" } }
    public func start(now: Date, calendar: Calendar = .current) -> Date {
        switch self { case .today: calendar.startOfDay(for: now); case .last24Hours: now.addingTimeInterval(-86400); case .last7Days: now.addingTimeInterval(-7*86400) }
    }
    public static func validate(since: Date, through: Date) throws {
        guard since.timeIntervalSince1970.isFinite, through.timeIntervalSince1970.isFinite, since <= through, through.timeIntervalSince(since) <= 7*86400 else { throw SlackContextSampleError.invalidWindow }
    }
}

public struct SlackContextConversation: Sendable {
    public let id: String
    public let label: String
    public init(id: String, label: String) { self.id = id; self.label = label }
}

public struct SlackContextReadRequest: Sendable {
    public enum Method: String, Sendable { case history = "conversations.history", replies = "conversations.replies" }
    public let method: Method
    public let channelID: String
    public let root: String?
    public let since: Date
    public let through: Date
    public let timeout: TimeInterval
    public let cursor: String?
    public init(method: Method, channelID: String, root: String?, since: Date, through: Date, timeout: TimeInterval, cursor: String? = nil) {
        self.method = method; self.channelID = channelID; self.root = root; self.since = since; self.through = through; self.timeout = timeout; self.cursor = cursor
    }
    public var fields: [URLQueryItem] {
        var fields: [URLQueryItem] = [.init(name: "channel", value: channelID), .init(name: "limit", value: String(SlackThreadContext.maximumMessages)), .init(name: "oldest", value: String(since.timeIntervalSince1970)), .init(name: "latest", value: String(through.timeIntervalSince1970)), .init(name: "inclusive", value: "true")]
        if let root { fields.append(.init(name: "ts", value: root)) }
        if let cursor { fields.append(.init(name: "cursor", value: cursor)) }
        return fields
    }
}

public enum SlackContextFailureDisposition: Sendable { case skip, stop, abort }
public enum SlackContextSampleError: LocalizedError {
    case invalidWindow, invalidSelection, permission, invalidResponse, rateLimited, invalidBudget
    public var errorDescription: String? {
        switch self {
        case .invalidWindow: "Choose a Slack context window within the last seven days."
        case .invalidSelection: "Choose the Slack conversations to read before asking."
        case .permission: "Slack rejected this read permission. Check the selected connection and workspace policy; no partial answer was used."
        case .invalidResponse: "Slack returned an unreadable conversation sample."
        case .rateLimited: "Slack rate limited this question. Completed samples are retained; wait before reading again."
        case .invalidBudget: "The Slack context read limits are invalid. No provider request was made."
        }
    }
}

/// Shared one-question reader for explicitly selected public channels or DMs.
/// The caller supplies its own scoped credential transport; no token is stored
/// here. Later failures retain completed samples, while revocation/cancellation
/// always discard the entire question. This is not a history archive/search.
public enum SlackConversationContextReader {
    public static let maximumHistoryPagesPerConversation = 3
    public static let maximumHistoryPages = 60
    public static let maximumReplyPagesPerThread = 3
    private struct Candidate {
        let conversation: SlackContextConversation
        let timestamp: String
        let text: String
        let time: Date
        let reasons: [String]
        let root: String?
        let replyCount: Int
        let authorID: String?
        let isBot: Bool?
    }
    public static func read(conversations: [SlackContextConversation], teamID: String, userID: String, aliases: [String], directMessage: Bool, since: Date, through: Date = .now, maximumDuration: TimeInterval = 55,
                            validate: @Sendable () throws -> Void,
                            classifyFailure: @Sendable (Error) -> SlackContextFailureDisposition,
                            request: @escaping @Sendable (SlackContextReadRequest) async throws -> SlackConversationReadPage) async throws -> SlackAssistantContext {
        try SlackAssistantWindow.validate(since: since, through: through)
        func identifier(_ value: String) -> Bool { (1...64).contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) } }
        guard !conversations.isEmpty, conversations.count <= 10_000, Set(conversations.map(\.id)).count == conversations.count,
              identifier(teamID), identifier(userID), conversations.allSatisfy({ identifier($0.id) }) else { throw SlackContextSampleError.invalidSelection }
        guard maximumDuration.isFinite, (1...55).contains(maximumDuration) else { throw SlackContextSampleError.invalidBudget }
        let start = ContinuousClock.now
        func remaining() -> TimeInterval { let d = start.duration(to: .now).components; return max(0, maximumDuration - Double(d.seconds) - Double(d.attoseconds) / 1e18) }
        var candidates: [Candidate] = [], partial = false
        var inspected = 0, failedHistory = 0, expanded = 0, failedThreads = 0, stopped = false, historyPages = 0, threadPages = 0, historyAttempts = 0, historyLimited = false
        func check() throws { try Task.checkCancellation(); try validate() }
        func bounded(_ value: String, bytes maximum: Int) -> String {
            var text = "", bytes = 0
            for scalar in value.unicodeScalars { guard bytes+scalar.utf8.count <= maximum else { break }; text.unicodeScalars.append(scalar); bytes += scalar.utf8.count }
            return text
        }
        func append(_ message: SlackConversationReadPage.Message, conversation: SlackContextConversation, root: String? = nil) {
            guard SlackThreadContext.isTimestamp(message.ts), let seconds = Double(message.ts), seconds >= since.timeIntervalSince1970, seconds <= through.timeIntervalSince1970 else { partial = true; return }
            if let parent = message.thread_ts, !SlackThreadContext.isTimestamp(parent) { partial = true; return }
            let text = (message.text ?? "").unicodeScalars.filter { $0 == "\n" || $0 == "\t" || !CharacterSet.controlCharacters.contains($0) }.map(String.init).joined()
            let clean = bounded(String(text.prefix(400)),bytes:1600)
            guard !clean.isEmpty else { if (message.reply_count ?? 0) > 0 { partial = true }; return }
            partial = partial || text != clean
            let reasons = SlackContextRelevance.reasons(text: clean, senderID: message.user, userID: userID, aliases: aliases, directMessage: directMessage)
            candidates.append(.init(conversation: conversation, timestamp: message.ts, text: clean, time: Date(timeIntervalSince1970: seconds), reasons: reasons, root: root ?? message.thread_ts, replyCount: max(0, message.reply_count ?? 0), authorID: message.user, isBot: message.bot_id != nil || message.subtype == "bot_message" ? true : (message.user == nil ? nil : false)))
        }
        func page(_ input: SlackContextReadRequest) async throws -> SlackConversationReadPage {
            try check()
            let page = try await withThrowingTaskGroup(of: SlackConversationReadPage.self) { group in
                defer { group.cancelAll() }
                group.addTask { try await request(input) }
                group.addTask { try await Task.sleep(for: .seconds(input.timeout)); throw URLError(.timedOut) }
                guard let value = try await group.next() else { throw CancellationError() }; return value
            }
            try check()
            if !page.ok {
                if ["invalid_auth", "not_authed", "token_revoked", "account_inactive", "missing_scope", "org_login_required", "no_permission", "access_denied", "not_allowed_token_type"].contains(page.error ?? "") { throw SlackContextSampleError.permission }
                if ["ratelimited", "rate_limited"].contains(page.error ?? "") { throw SlackContextSampleError.rateLimited }
                throw SlackContextSampleError.invalidResponse
            }
            guard page.messages != nil else { throw SlackContextSampleError.invalidResponse }
            return page
        }
        func nextCursor(_ response: SlackConversationReadPage, seen: inout Set<String>) -> String? {
            guard let cursor = response.response_metadata?.next_cursor, !cursor.isEmpty else {
                if response.has_more != false { partial = true }; return nil
            }
            guard cursor.utf8.count <= 2048, cursor.utf8.allSatisfy({ (33...126).contains($0) }), seen.insert(cursor).inserted else { partial = true; return nil }
            return cursor
        }
        func disposition(_ error: Error) throws -> SlackContextFailureDisposition {
            try check()
            if error is CancellationError { throw error }
            if case SlackContextSampleError.permission = error { throw error }
            if case SlackContextSampleError.rateLimited = error { return .stop }
            return classifyFailure(error)
        }
        var pending = conversations.map { ($0, Optional<String>.none) }, inspectedIDs = Set<String>(), historyCursors: [String: Set<String>] = [:]
        // Sample each conversation once before deepening any busy channel.
        historyRounds: for _ in 0..<maximumHistoryPagesPerConversation {
            var next: [(SlackContextConversation, String?)] = []
            for (conversation, cursor) in pending {
                try check()
                guard remaining() >= 1 else { partial = true; stopped = true; break historyRounds }
                guard historyAttempts < maximumHistoryPages else { partial = true; historyLimited = true; break historyRounds }
                historyAttempts += 1
                do {
                    let response = try await page(.init(method: .history, channelID: conversation.id, root: nil, since: since, through: through, timeout: min(15, remaining()), cursor: cursor))
                    historyPages += 1
                    if inspectedIDs.insert(conversation.id).inserted { inspected += 1 }
                    let messages = response.messages ?? []
                    partial = partial || messages.count > SlackThreadContext.maximumMessages
                    for message in messages.prefix(SlackThreadContext.maximumMessages) { append(message, conversation: conversation) }
                    var seen = historyCursors[conversation.id] ?? []
                    if let cursor = nextCursor(response, seen: &seen) { next.append((conversation, cursor)) }
                    historyCursors[conversation.id] = seen
                } catch {
                    let handling = try disposition(error)
                    if handling == .abort { throw error }
                    failedHistory += 1; partial = true
                    if handling == .stop { stopped = true; break historyRounds }
                }
            }
            pending = next
            if pending.isEmpty { break }
        }
        partial = partial || !pending.isEmpty
        func ordered(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
            if lhs.reasons.isEmpty != rhs.reasons.isEmpty { return !lhs.reasons.isEmpty }
            if lhs.time != rhs.time { return lhs.time > rhs.time }
            return lhs.conversation.id+":"+lhs.timestamp < rhs.conversation.id+":"+rhs.timestamp
        }
        candidates.sort(by: ordered)
        var seenRoots = Set<String>()
        let roots = candidates.filter { $0.replyCount > 0 && ($0.root == nil || $0.root == $0.timestamp) && seenRoots.insert($0.conversation.id+":"+$0.timestamp).inserted }
        partial = partial || roots.count > SlackThreadContext.maximumThreads
        if !stopped {
            for root in roots.prefix(SlackThreadContext.maximumThreads) {
                try check()
                guard remaining() >= 1 else { partial = true; stopped = true; break }
                do {
                    var cursor: String?, cursors = Set<String>(), replyCount = 0
                    for index in 0..<maximumReplyPagesPerThread {
                        try check()
                        guard remaining() >= 1 else { partial = true; stopped = true; break }
                        let response = try await page(.init(method: .replies, channelID: root.conversation.id, root: root.timestamp, since: since, through: through, timeout: min(15, remaining()), cursor: cursor))
                        let replies = try SlackThreadContext.replies(from: response, root: root.timestamp, since: since, through: through, requireRoot: index == 0)
                        threadPages += 1; partial = partial || replies.partial
                        if index == 0 {
                            expanded += 1
                            if let currentRoot = response.messages?.first {
                                candidates.removeAll { $0.conversation.id == root.conversation.id && $0.timestamp == root.timestamp }
                                append(currentRoot, conversation: root.conversation, root: root.timestamp)
                            }
                        }
                        replyCount += replies.messages.count
                        for message in replies.messages { append(message, conversation: root.conversation, root: root.timestamp) }
                        cursor = nextCursor(response, seen: &cursors)
                        if cursor == nil { break }
                        if index == maximumReplyPagesPerThread-1 { partial = true }
                    }
                    partial = partial || root.replyCount > replyCount
                } catch {
                    let handling = try disposition(error)
                    if handling == .abort { throw error }
                    partial = true; failedThreads += 1
                    if handling == .stop { stopped = true; break }
                }
            }
        }
        partial = partial || inspected < conversations.count || expanded < roots.count
        candidates.sort(by: ordered)
        var messages: [SlackContextMessage] = []
        var records: [AssistantEvidenceRecord] = []
        var lines: [String] = [], links: [String: URL] = [:], categories: [String: LocalWorkAssistantChat.InsightCategory] = [:], seen = Set<String>(), bytes = 0
        for value in candidates {
            guard seen.insert(value.conversation.id+":"+value.timestamp).inserted else { partial = true; continue }
            let reference = "[\(directMessage ? "D" : "S")\(lines.count+1)]"
            let kind = value.root != nil && value.root != value.timestamp ? "thread reply" : "message"
            let label = bounded(String(value.conversation.label.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(String.init).joined().prefix(120)),bytes:480)
            let line = "\(reference) \(directMessage ? "DM" : "Slack #")\(label) · \(value.time.formatted()) · \(kind) · \(value.reasons.joined(separator: ", ")) · \(value.text)"
            guard lines.count < 30, bytes + line.utf8.count + (lines.isEmpty ? 0 : 1) <= 8000 else { partial = true; continue }
            bytes += line.utf8.count + (lines.isEmpty ? 0 : 1); lines.append(line)
            categories[reference] = AssistantEvidenceCategory.slackTopic(value.text)
            var link = URLComponents(string: "https://app.slack.com/client/\(teamID)/\(value.conversation.id)")
            link?.queryItems = [.init(name: "message_ts", value: value.timestamp)]
            if let root = value.root { link?.queryItems?.append(.init(name: "thread_ts", value: root)) }
            links[reference] = link?.url
            messages.append(.init(teamID:teamID, accountUserID:userID, channelID:value.conversation.id, label:label, timestamp:value.timestamp, root:value.root, excerpt:value.text, directMessage:directMessage, reference:reference, authorID:value.authorID, isBot:value.isBot))
            records.append(.init(reference: reference, body: "Message text: "+value.text+"\nSource: "+(directMessage ? "DM " : "Slack #")+label+" · "+value.time.formatted()+" · "+kind+" · "+value.reasons.joined(separator: ", "), category: categories[reference], link: link?.url, hasSpecificTopic: categories[reference] != .FYI))
        }
        try check()
        let coverage = "PARTIAL: \(inspected)/\(conversations.count) selected \(directMessage ? "DMs" : "public channels") sampled; \(historyPages) history pages succeeded (up to 3/conversation, 15 messages/page, 60 history attempts/question; one round across selected conversations before deeper pages); \(failedHistory) history reads unavailable; \(expanded)/\(roots.count) discovered selected-window threads expanded (up to 3 threads, 3 pages/thread, 15 messages/page); \(threadPages) thread pages succeeded; \(failedThreads) thread reads unavailable; 55-second read budget; 30 rows/8 KB preview cap"+(historyLimited ? "; history request cap reached" : "")+(stopped ? "; stopped at a service or time limit" : "")+(partial ? "; additional history, thread or text omissions" : "; sampled pages exhausted")+"; replies to parents outside the selected window were not searched; non-atomic sample, edits/new replies can change; no full-history or absence-of-mentions claim"
        return .init(text: lines.joined(separator: "\n"), references: Set(categories.keys), categoryByReference: categories, links: links, isPartial: true, coverage: coverage, records: records, messages: messages, successfulHistoryPages: historyPages)
    }
}
