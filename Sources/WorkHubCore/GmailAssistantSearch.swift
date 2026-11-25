import Foundation

public enum GmailSearchWindow: Int, CaseIterable, Sendable {
    case day = 1, week = 7, month = 30
    public var title: String { self == .day ? "Last 24 hours" : "Last \(rawValue) days" }
}

public enum GmailSearchError: LocalizedError {
    case invalidQuery, invalidResponse, changed, invalidBudget, expired
    public var errorDescription: String? {
        switch self {
        case .invalidQuery: "Enter a Gmail query of 1–1,000 UTF-8 bytes with balanced quotes/groups, then choose a recent time window. No search was sent."
        case .invalidResponse: "Gmail search metadata could not be validated; it was not treated as an empty mailbox."
        case .changed: "A Gmail search result changed identity while it was read. Search again before choosing it."
        case .invalidBudget: "The email search limits are invalid. No provider request was made."
        case .expired: "These temporary Gmail search results are unavailable or older than 15 minutes. Run Find emails again."
        }
    }
}

public struct GmailSearchQuery: Equatable, Sendable {
    public let text: String
    public let window: GmailSearchWindow
    public let since: Date
    public let through: Date
    public init(text: String, window: GmailSearchWindow, through: Date = .now) throws {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 1000, !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) || [0x202A,0x202B,0x202C,0x202D,0x202E,0x2066,0x2067,0x2068,0x2069].contains($0.value) }), through.timeIntervalSince1970.isFinite, through.timeIntervalSince1970 >= Double(window.rawValue*86400), through < .distantFuture else { throw GmailSearchError.invalidQuery }
        var groups: [Unicode.Scalar] = [], quoted = false, escaped = false
        for scalar in text.unicodeScalars {
            if escaped { escaped = false; continue }
            if scalar == "\\" { escaped = true; continue }
            if scalar == "\"" { quoted.toggle(); continue }
            if quoted { continue }
            if scalar == "(" || scalar == "{" { groups.append(scalar) }
            if scalar == ")" || scalar == "}" {
                guard let open = groups.popLast(), (open == "(" && scalar == ")") || (open == "{" && scalar == "}") else { throw GmailSearchError.invalidQuery }
            }
        }
        guard !quoted, !escaped, groups.isEmpty else { throw GmailSearchError.invalidQuery }
        self.text = text; self.window = window; self.through = through; since = through.addingTimeInterval(-Double(window.rawValue*86400))
    }
    public var providerQuery: String {
        "(\(text)) after:\(Int64(floor(since.timeIntervalSince1970))) before:\(Int64(ceil(through.timeIntervalSince1970))) -in:drafts -in:trash -in:spam"
    }
}

public struct GmailSearchMatch: Equatable, Sendable {
    public let item: GmailAttentionItem
    public let reportedSent: Bool
    public var headerBody: String {
        "From: "+item.sender+" · Subject: "+item.subject+" · Reported message time: "+item.receivedAt.formatted(.iso8601)+" · "+(reportedSent ? "provider SENT label; delivery/read/responsibility unverified" : "SENT label not reported; authorship/reply state unverified")
    }
}
public struct GmailSearchResult: Equatable, Sendable {
    public let query: GmailSearchQuery
    public let matches: [GmailSearchMatch]
    public let coverage: String
    public let checkedAt: Date
    public func isFresh(now: Date = .now) -> Bool { checkedAt <= now.addingTimeInterval(60) && now.timeIntervalSince(checkedAt) <= 900 }
    public var records: [AssistantEvidenceRecord] {
        matches.enumerated().map { index, match in .init(reference: "[GE\(index+1)]", body: match.headerBody, category: .importantEmail, link: match.item.sourceURL) }
    }
}
public struct GmailSearchSession: Equatable, Sendable {
    public let id = UUID()
    public let scopeID: String
    public let result: GmailSearchResult
    public init(scopeID: String, result: GmailSearchResult) { self.scopeID = scopeID; self.result = result }
    public func isCurrent(scopeID: String, queryText: String, window: GmailSearchWindow, now: Date = .now) -> Bool {
        self.scopeID == scopeID && result.query.text == queryText && result.query.window == window && result.isFresh(now: now)
    }
    public func choices(attention: [GmailAttentionItem]) -> [GmailAttentionItem] {
        var seen = Set<String>()
        return (result.matches.map(\.item)+attention.prefix(25)).filter { seen.insert($0.id).inserted }
    }
}
public struct GmailSearchReadRequest: Sendable {
    public enum Kind: Equatable, Sendable { case list(String?), metadata(String) }
    public let kind: Kind
    public let query: GmailSearchQuery
    public let timeout: TimeInterval
    public var url: URL? {
        var components = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages")!
        switch kind {
        case .list(let cursor):
            components.queryItems = [.init(name: "q", value: query.providerQuery), .init(name: "maxResults", value: "25"), .init(name: "includeSpamTrash", value: "false"), .init(name: "fields", value: "messages(id,threadId),nextPageToken")]
            if let cursor { components.queryItems?.append(.init(name: "pageToken", value: cursor)) }
        case .metadata(let id):
            components.path += "/"+id
            components.queryItems = [.init(name: "format", value: "metadata"), .init(name: "metadataHeaders", value: "From"), .init(name: "metadataHeaders", value: "Subject"), .init(name: "fields", value: "id,threadId,labelIds,internalDate,payload(headers(name,value))")]
        }
        return components.url
    }
}

/// Search is an explicit metadata operation with the separate read-only grant.
/// No selected-text, attention, alert, task, archive or provider-write side effect.
public enum GmailAssistantSearchReader {
    private struct List: Decodable { let messages: [Reference]?; let nextPageToken: String? }
    private struct Reference: Decodable { let id: String; let threadId: String? }
    private struct Metadata: Decodable {
        let id: String; let threadId: String?; let labelIds: [String]?; let internalDate: String?; let payload: GmailMIMEPayload?
    }
    public static func read(query: GmailSearchQuery, maximumDuration: TimeInterval = 45,
                            validate: @Sendable () throws -> Void,
                            request: @escaping @Sendable (GmailSearchReadRequest) async throws -> Data) async throws -> GmailSearchResult {
        try Task.checkCancellation(); try validate()
        guard maximumDuration.isFinite, (1...45).contains(maximumDuration) else { throw GmailSearchError.invalidBudget }
        let start = ContinuousClock.now
        func remaining() -> TimeInterval { let d = start.duration(to: .now).components; return max(0, maximumDuration-Double(d.seconds)-Double(d.attoseconds)/1e18) }
        func check() throws { try Task.checkCancellation(); try validate() }
        func get(_ kind: GmailSearchReadRequest.Kind) async throws -> Data {
            try check(); guard remaining() >= 1 else { throw URLError(.timedOut) }
            let input = GmailSearchReadRequest(kind: kind, query: query, timeout: min(15, remaining()))
            let data = try await withThrowingTaskGroup(of: Data.self) { group in
                defer { group.cancelAll() }
                group.addTask { try await request(input) }
                group.addTask { try await Task.sleep(for: .seconds(input.timeout)); throw URLError(.timedOut) }
                guard let value = try await group.next() else { throw CancellationError() }; return value
            }
            try check(); guard data.count <= GmailAPIClient.maximumResponseBytes else { throw GmailAPIError.responseTooLarge }; return data
        }
        func mayRetain(_ error: Error) throws {
            try check()
            if error is CancellationError || error is ProviderReadScopeError || error is NetworkAccessError { throw error }
            if case GmailSearchError.changed = error { throw error }
            if let api = error as? GmailAPIError { switch api { case .unauthorized, .forbidden, .accountMismatch: throw error; default: break } }
        }
        var matches: [GmailSearchMatch] = [], seenIDs: [String: String] = [:], cursors = Set<String>(), cursor: String?
        var listPages = 0, metadataReads = 0, unavailable = 0, excluded = 0, outsideWindow = 0, bytes = 0, omitted = 0, stopped = false, failedLater = false
        searchPages: for index in 0..<2 {
            do {
                let page = try JSONDecoder().decode(List.self, from: await get(.list(cursor))); listPages += 1
                let references = page.messages ?? []
                guard references.count <= 25 else { throw GmailSearchError.invalidResponse }
                for reference in references {
                    try check()
                    guard GmailMessageIDPolicy.isValid(reference.id, maximumLength: 256), reference.threadId.map({ GmailMessageIDPolicy.isValid($0, maximumLength: 256) }) ?? true else { throw GmailSearchError.invalidResponse }
                    let listedThread = reference.threadId ?? ""
                    if let prior = seenIDs[reference.id] { guard prior == listedThread else { throw GmailSearchError.changed }; omitted += 1; continue }
                    seenIDs[reference.id] = listedThread
                    guard matches.count < 20, remaining() >= 1 else { omitted += 1; stopped = true; break searchPages }
                    do {
                        let value = try JSONDecoder().decode(Metadata.self, from: await get(.metadata(reference.id))); metadataReads += 1
                        guard value.id == reference.id, reference.threadId == nil || value.threadId == reference.threadId,
                              value.threadId.map({ GmailMessageIDPolicy.isValid($0, maximumLength: 256) }) ?? true else { throw GmailSearchError.changed }
                        guard let labels = value.labelIds else { unavailable += 1; continue }
                        guard Set(labels).isDisjoint(with: ["DRAFT", "TRASH", "SPAM"]) else { excluded += 1; continue }
                        guard let ms = value.internalDate.flatMap(Int64.init) else { unavailable += 1; continue }
                        let date = Date(timeIntervalSince1970: Double(ms)/1000)
                        guard date >= query.since, date <= query.through else { outsideWindow += 1; continue }
                        let headers = value.payload?.headers ?? []
                        let sender = header(headers, "From", fallback: "Unknown sender", maximum: 200), subject = header(headers, "Subject", fallback: "(No subject)", maximum: 300)
                        let match = GmailSearchMatch(item: .init(id: value.id, sender: sender, subject: subject, receivedAt: date, sourceURL: URL(string: "https://mail.google.com/mail/u/0/#all/"+value.id)!, threadID: value.threadId), reportedSent: labels.contains("SENT"))
                        let size = match.headerBody.utf8.count
                        guard bytes+size <= 8000 else { omitted += 1; continue }
                        bytes += size
                        matches.append(match)
                    } catch {
                        try mayRetain(error)
                        unavailable += 1
                        // A failed metadata read ends this sample; avoid retry
                        // storms and never consume more calls after rate limits.
                        if matches.isEmpty { throw error }
                        failedLater = true; stopped = true; break searchPages
                    }
                }
                guard let next = page.nextPageToken, !next.isEmpty else { break }
                guard next.utf8.count <= 2048, next.utf8.allSatisfy({ (33...126).contains($0) }), cursors.insert(next).inserted else { stopped = true; break }
                cursor = next
                if index == 1 { stopped = true }
            } catch {
                try mayRetain(error)
                if matches.isEmpty { throw error }
                failedLater = true; stopped = true; break
            }
        }
        try check()
        let coverage = "PARTIAL Gmail search metadata: \(listPages) list page(s), \(seenIDs.count) unique listed IDs inspected, \(metadataReads) successful metadata read(s), \(matches.count) retained header(s); \(excluded) Draft/Trash/Spam excluded; \(outsideWindow) outside-window and \(unavailable) unavailable/missing metadata; \(omitted) duplicate/size/row omissions. At most 2×25 listed IDs, 20 headers/8 KB, 512 KB/response and 45 seconds after grant/mailbox verification. \(stopped ? "Stopped at a page, result, service or time limit. " : "Sampled list pages exhausted. ")\(failedLater ? "A later read failed; completed samples only. " : "")Query/window match is provider-reported and client date/labels checked, not a complete mailbox or thread search. API aliases/thread-wide behavior can differ from Gmail UI. No body/snippet/attachment, send, mark-read or archive request. SENT labels do not establish delivery, recipient reading, responsibility or completion. Search is not the important-unread attention feed. Browser account routing is unverified."
        return .init(query: query, matches: matches, coverage: coverage, checkedAt: .now)
    }
    private static func header(_ headers: [GmailMIMEPayload.Header], _ name: String, fallback: String, maximum: Int) -> String {
        let raw = headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value ?? fallback
        let flattened = raw.components(separatedBy: .newlines).joined(separator: " ")
        let text = flattened.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(String.init).joined().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var result = "", bytes = 0
        for scalar in text.unicodeScalars { guard bytes+scalar.utf8.count <= maximum else { break }; result.unicodeScalars.append(scalar); bytes += scalar.utf8.count }
        return result.isEmpty ? fallback : result
    }
}

extension GmailAPIClient {
    public static func searchAssistantMetadata(query: GmailSearchQuery, accessToken: String, using session: URLSession = .shared) async throws -> GmailSearchResult {
        try ProviderReadScope.validate(); guard !accessToken.isEmpty else { throw GmailAPIError.unauthorized }
        return try await GmailAssistantSearchReader.read(query: query, validate: { try ProviderReadScope.validate() }, request: { input in
            guard let url = input.url else { throw GmailSearchError.invalidQuery }
            return try await readJSONData(url, accessToken: accessToken, using: session, timeout: input.timeout)
        })
    }
}
