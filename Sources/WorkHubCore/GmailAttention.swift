import Foundation

enum GmailMessageIDPolicy {
    static func isValid(_ value: String, allowPadding: Bool = false, maximumLength: Int) -> Bool {
        guard !value.isEmpty, value.utf8.count <= maximumLength else { return false }
        return value.utf8.allSatisfy { byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
                || byte == 45 || byte == 95 || (allowPadding && byte == 61)
        }
    }
}

public struct GmailMessageMetadataCandidate: Sendable {
    public let id: String
    public let threadID: String?
    public let labels: [String]
    public let internalDateMilliseconds: String
    public let headers: [(name: String, value: String)]

    public init(id: String, labels: [String], internalDateMilliseconds: String, headers: [(name: String, value: String)], threadID: String? = nil) {
        self.id = id
        self.threadID = threadID
        self.labels = labels
        self.internalDateMilliseconds = internalDateMilliseconds
        self.headers = headers
    }
}

public struct GmailAttentionItem: Equatable, Identifiable, Sendable {
    public let id: String
    public let threadID: String?
    public let sender: String
    public let subject: String
    public let receivedAt: Date
    public let sourceURL: URL

    public var sourceKey: String { "gmail-message-\(id)" }

    public init(id: String, sender: String, subject: String, receivedAt: Date, sourceURL: URL, threadID: String? = nil) {
        self.id = id
        self.threadID = threadID.flatMap { GmailMessageIDPolicy.isValid($0, maximumLength: 256) ? $0 : nil }
        self.sender = sender
        self.subject = subject
        self.receivedAt = receivedAt
        self.sourceURL = sourceURL
    }
}

/// Builds a small attention list from Gmail message metadata only. Message
/// bodies, snippets, attachments, and all headers except From/Subject are ignored.
public enum GmailAttentionParser {
    public static func parse(_ candidates: [GmailMessageMetadataCandidate], limit: Int = 25) -> [GmailAttentionItem] {
        let sortedItems = candidates.compactMap(parseOne)
            .sorted { lhs, rhs in
                if lhs.receivedAt != rhs.receivedAt { return lhs.receivedAt > rhs.receivedAt }
                if lhs.id != rhs.id { return lhs.id < rhs.id }
                if lhs.sender != rhs.sender { return lhs.sender.localizedCaseInsensitiveCompare(rhs.sender) == .orderedAscending }
                return lhs.subject.localizedCaseInsensitiveCompare(rhs.subject) == .orderedAscending
            }
        var seenIDs = Set<String>()
        let uniqueItems = sortedItems.filter { seenIDs.insert($0.id).inserted }
        return Array(uniqueItems.prefix(max(0, limit)))
    }

    private static func parseOne(_ candidate: GmailMessageMetadataCandidate) -> GmailAttentionItem? {
        let labels = Set(candidate.labels)
        guard labels.contains("INBOX"), labels.contains("UNREAD"), labels.contains("IMPORTANT"),
              GmailMessageIDPolicy.isValid(candidate.id, maximumLength: 256),
              let milliseconds = Double(candidate.internalDateMilliseconds), milliseconds.isFinite,
              let url = URL(string: "https://mail.google.com/mail/u/0/#all/\(candidate.id)") else { return nil }
        let headers = Dictionary(candidate.headers.compactMap { header -> (String, String)? in
            let name = header.name.lowercased()
            guard name == "from" || name == "subject" else { return nil }
            return (name, header.value)
        }, uniquingKeysWith: { first, _ in first })
        let sender = safeHeader(headers["from"] ?? "Unknown sender", limit: 200)
        let subject = safeHeader(headers["subject"] ?? "(No subject)", limit: 300)
        guard !sender.isEmpty, !subject.isEmpty else { return nil }
        return GmailAttentionItem(
            id: candidate.id,
            sender: sender,
            subject: subject,
            receivedAt: Date(timeIntervalSince1970: milliseconds / 1_000),
            sourceURL: url,
            threadID: candidate.threadID
        )
    }

    private static func safeHeader(_ value: String, limit: Int) -> String {
        let flattened = value.components(separatedBy: .newlines).joined(separator: " ")
        let safeScalars = flattened.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        return String(String(safeScalars).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit))
    }
}

public struct GmailAttentionConversation: Sendable {
    public let latest: GmailAttentionItem
    public let loadedMessageCount: Int
}

public enum GmailAttentionGrouping {
    /// Group only by provider thread ID. Equal subjects alone are not evidence
    /// of one conversation. Counts cover the loaded sample, never the mailbox.
    public static func conversations(_ items: [GmailAttentionItem]) -> [GmailAttentionConversation] {
        var seen = Set<String>()
        let groups = Dictionary(grouping: items.filter { seen.insert($0.id).inserted }) {
            $0.threadID.map { "thread:\($0)" } ?? "message:\($0.id)"
        }
        return groups.values.compactMap { messages in
            guard let latest = messages.sorted(by: {
                $0.receivedAt == $1.receivedAt ? $0.id < $1.id : $0.receivedAt > $1.receivedAt
            }).first else { return nil }
            return GmailAttentionConversation(latest: latest, loadedMessageCount: messages.count)
        }.sorted {
            $0.latest.receivedAt == $1.latest.receivedAt ? $0.latest.id < $1.latest.id : $0.latest.receivedAt > $1.latest.receivedAt
        }
    }
}

public struct GmailAttentionFetch: Sendable {
    public let items: [GmailAttentionItem]
    public let isPartial: Bool
    public let unavailableCount: Int
    public let unavailableReason: String?
    public let refreshedAt: Date
}

public struct GmailAssistantContent: Equatable, Sendable {
    public let messageID: String
    public let plainText: String
    public let isTruncated: Bool
}

/// Extracts plain text only. HTML, attachments, inline filenames, and headers
/// are not returned to the assistant. The caller bounds the request to a user
/// selected message and previews the result before local inference.
public enum GmailAssistantContentParser {
    public static let maximumCharacters = 3_000

    public static func parse(messageID: String, payload: GmailMIMEPayload) -> GmailAssistantContent? {
        var pieces: [String] = []
        var pending = [(payload, 0)], inspected = 0, decodedBytes = 0, partial = false
        while let (part, depth) = pending.popLast() {
            guard inspected < 128 else { partial = true; break }
            inspected += 1
            // An attached multipart message's descendants are attachments too.
            // Never descend through that boundary to find apparent plain text.
            if isAttachment(part) { continue }
            if part.mimeType?.lowercased() == "text/plain", let encoded = part.body?.data,
               let data = decodeBase64URL(encoded), let text = String(data: data, encoding: .utf8), !text.isEmpty {
                let remaining = 64_000-decodedBytes
                var bounded = "", bytes = 0, textClipped = false
                for scalar in text.unicodeScalars {
                    guard bytes+scalar.utf8.count <= remaining else { textClipped = true; break }
                    bounded.unicodeScalars.append(scalar); bytes += scalar.utf8.count
                }
                pieces.append(bounded); decodedBytes += bytes
                if textClipped { partial = true; break }
            }
            if let children = part.parts, !children.isEmpty {
                guard depth < 16 else { partial = true; continue }
                let available = max(0, 128-inspected-pending.count)
                if children.count > available { partial = true }
                pending.append(contentsOf: children.prefix(available).reversed().map { ($0, depth+1) })
            }
        }
        let text = pieces.joined(separator: "\n\n")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let safe = String(text.unicodeScalars.filter { scalar in
            scalar == "\n" || scalar == "\t" || !CharacterSet.controlCharacters.contains(scalar)
        })
        let normalized = safe.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        return GmailAssistantContent(messageID: messageID, plainText: String(normalized.prefix(maximumCharacters)), isTruncated: partial || normalized.count > maximumCharacters)
    }

    private static func isAttachment(_ part: GmailMIMEPayload) -> Bool {
        if ["message/rfc822", "message/global"].contains(part.mimeType?.lowercased() ?? "") { return true }
        if part.filename?.isEmpty == false { return true }
        return part.headers?.contains(where: { header in
            guard header.name.caseInsensitiveCompare("Content-Disposition") == .orderedSame else { return false }
            let value = header.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return value.hasPrefix("attachment") || value.range(of: #"(?:^|;)\s*filename\*?\s*="#, options: .regularExpression) != nil
        }) == true
    }

    private static func decodeBase64URL(_ value: String) -> Data? {
        guard GmailMessageIDPolicy.isValid(value, allowPadding: true, maximumLength: 512_000) else { return nil }
        var base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 { base64 += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: base64)
    }
}

public struct GmailMIMEPayload: Decodable, Sendable {
    public let mimeType: String?
    public let filename: String?
    public let body: Body?
    public let parts: [GmailMIMEPayload]?
    public let headers: [Header]?

    public init(mimeType: String?, filename: String? = nil, bodyData: String? = nil, parts: [GmailMIMEPayload]? = nil, headers: [Header]? = nil) {
        self.mimeType = mimeType
        self.filename = filename
        self.body = bodyData.map { Body(data: $0) }
        self.parts = parts
        self.headers = headers
    }

    public struct Header: Decodable, Sendable {
        public let name: String
        public let value: String
        public init(name: String, value: String) { self.name = name; self.value = value }
    }

    public struct Body: Decodable, Sendable {
        public let data: String?
        public init(data: String?) { self.data = data }
    }
}

public enum GmailAPIError: LocalizedError {
    case messageChanged
    case accountMismatch
    case unauthorized
    case forbidden
    case rateLimited(Date?)
    case http(Int)
    case invalidResponse
    case responseTooLarge

    public var errorDescription: String? {
        switch self {
        case .messageChanged: "The selected email changed or is now Draft/Trash/Spam. Refresh or search again before reading its text."
        case .accountMismatch: "The email-content grant belongs to a different Google account. Choose the account connected to Work Hub; its existing connection has been kept."
        case .unauthorized: "Google rejected the Gmail authorization. Reconnect Gmail in Work Hub."
        case .forbidden: "Google denied this Gmail read. Email text requires separate gmail.readonly consent; check the connected account and workspace policy."
        case .rateLimited(let retryAt): "Gmail rate limited this refresh. \(retryAt.map { "Try again at \($0.formatted(date: .omitted, time: .shortened))." } ?? "Wait before refreshing again.")"
        case .http(let status): "Gmail returned HTTP \(status)."
        case .invalidResponse: "Gmail returned a response Work Hub could not read."
        case .responseTooLarge: "The selected Gmail response exceeded Work Hub’s 512 KB safety limit. Choose a smaller message, selected-message mode, or metadata only."
        }
    }
}

/// Direct read-only Gmail attention, explicitly requested search metadata and
/// selected content. Attention stays unread/important Inbox metadata; optional
/// search/content use a separate grant. Supplied access tokens are never stored.
public enum GmailAPIClient {
    public static let metadataScope = "https://www.googleapis.com/auth/gmail.metadata"
    public static let readOnlyScope = "https://www.googleapis.com/auth/gmail.readonly"
    private static let endpoint = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages")!
    /// Both metadata and read-only grants support users.getProfile. Only the
    /// normalized mailbox digest is returned; addresses are not persisted.
    public static func mailboxIdentity(accessToken: String, using session: URLSession = .shared) async throws -> String {
        struct Profile: Decodable, Sendable { let emailAddress: String }
        guard !accessToken.isEmpty else { throw GmailAPIError.unauthorized }
        let value: Profile = try await get(URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/profile?fields=emailAddress")!, accessToken: accessToken, using: session)
        let email = value.emailAddress.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard email.utf8.count <= 320, email.split(separator: "@", omittingEmptySubsequences: false).count == 2,
              !email.hasPrefix("@"), !email.hasSuffix("@"), !email.contains(where: { $0.isWhitespace || $0.isNewline }),
              !email.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw GmailAPIError.invalidResponse }
        return SourceNotificationStateStore.digest(email)
    }
    public static let maximumResponseBytes = 512_000

    private enum MetadataOutcome: Sendable {
        case loaded(GmailMessageMetadataCandidate)
        case unavailable(String)
    }

    public static func fetchImportantUnread(accessToken: String, using session: URLSession = .shared) async throws -> GmailAttentionFetch {
        guard !accessToken.isEmpty else { throw GmailAPIError.unauthorized }
        var listComponents = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        listComponents.queryItems = [
            URLQueryItem(name: "maxResults", value: "25"),
            URLQueryItem(name: "labelIds", value: "INBOX"),
            URLQueryItem(name: "labelIds", value: "UNREAD"),
            URLQueryItem(name: "labelIds", value: "IMPORTANT")
        ]
        guard let listURL = listComponents.url else { throw GmailAPIError.invalidResponse }
        let list: MessageList = try await get(listURL, accessToken: accessToken, using: session)
        let references = Array((list.messages ?? []).prefix(25))
        let messages = await withTaskGroup(of: MetadataOutcome.self, returning: ([GmailMessageMetadataCandidate], Int, String?).self) { group in
            var next = 0
            for reference in references.prefix(4) {
                group.addTask {
                    do { return .loaded(try await fetchMetadata(reference.id, accessToken: accessToken, using: session)) }
                    catch let error as GmailAPIError { return .unavailable(error.localizedDescription) }
                    catch let error as NetworkAccessError { return .unavailable(error.localizedDescription) }
                    catch { return .unavailable("Gmail message metadata could not be read.") }
                }
                next += 1
            }
            var candidates: [GmailMessageMetadataCandidate] = []
            var unavailableCount = 0
            var unavailableReason: String?
            while let outcome = await group.next() {
                switch outcome {
                case .loaded(let candidate):
                    candidates.append(candidate)
                case .unavailable(let reason):
                    unavailableCount += 1
                    unavailableReason = unavailableReason ?? reason
                }
                if next < references.count {
                    let reference = references[next]
                    group.addTask {
                        do { return .loaded(try await fetchMetadata(reference.id, accessToken: accessToken, using: session)) }
                        catch let error as GmailAPIError { return .unavailable(error.localizedDescription) }
                        catch let error as NetworkAccessError { return .unavailable(error.localizedDescription) }
                        catch { return .unavailable("Gmail message metadata could not be read.") }
                    }
                    next += 1
                }
            }
            return (candidates, unavailableCount, unavailableReason)
        }
        let (candidates, unavailableCount, unavailableReason) = messages
        try ProviderReadScope.validate()
        return GmailAttentionFetch(
            items: GmailAttentionParser.parse(candidates, limit: 25),
            isPartial: list.nextPageToken != nil || unavailableCount > 0,
            unavailableCount: unavailableCount,
            unavailableReason: unavailableReason,
            refreshedAt: .now
        )
    }

    public static func fetchAssistantContent(messageID: String, accessToken: String, using session: URLSession = .shared) async throws -> GmailAssistantContent {
        guard !accessToken.isEmpty,
              !messageID.isEmpty,
              messageID.count <= 256,
              GmailMessageIDPolicy.isValid(messageID, allowPadding: true, maximumLength: 256),
              var components = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages/\(messageID)") else {
            throw GmailAPIError.invalidResponse
        }
        components.queryItems = [.init(name: "format", value: "metadata"), .init(name: "fields", value: "id,historyId,labelIds")]
        guard let frameURL = components.url else { throw GmailAPIError.invalidResponse }
        let frame: MessageFrame = try await get(frameURL, accessToken: accessToken, using: session)
        guard frame.id == messageID else { throw GmailAPIError.messageChanged }
        guard let labels = frame.labelIds, let history = frame.historyId, !history.isEmpty, history.utf8.count <= 64, history.utf8.allSatisfy({ (48...57).contains($0) }) else { throw GmailAPIError.invalidResponse }
        guard Set(labels).isDisjoint(with: ["DRAFT", "TRASH", "SPAM"]) else { throw GmailAPIError.messageChanged }
        components.queryItems = [.init(name: "format", value: "full"), .init(name: "fields", value: "id,historyId,labelIds,payload")]
        guard let url = components.url else { throw GmailAPIError.invalidResponse }
        let message: FullMessage = try await get(url, accessToken: accessToken, using: session)
        guard message.id == messageID, message.historyId == history, message.labelIds.map(Set.init) == Set(labels), Set(message.labelIds ?? []).isDisjoint(with: ["DRAFT", "TRASH", "SPAM"]) else { throw GmailAPIError.messageChanged }
        guard let payload = message.payload,
              let content = GmailAssistantContentParser.parse(messageID: messageID, payload: payload) else {
            throw GmailAPIError.invalidResponse
        }
        return content
    }

    private static func fetchMetadata(_ id: String, accessToken: String, using session: URLSession) async throws -> GmailMessageMetadataCandidate {
        guard !id.isEmpty,
              GmailMessageIDPolicy.isValid(id, maximumLength: 256),
              let url = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages/\(id)") else {
            throw GmailAPIError.invalidResponse
        }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "format", value: "metadata"),
            URLQueryItem(name: "metadataHeaders", value: "From"),
            URLQueryItem(name: "metadataHeaders", value: "Subject")
        ]
        guard let metadataURL = components.url else { throw GmailAPIError.invalidResponse }
        let message: MetadataMessage = try await get(metadataURL, accessToken: accessToken, using: session)
        guard let date = message.internalDate else { throw GmailAPIError.invalidResponse }
        let headers = (message.payload?.headers ?? []).map { (name: $0.name, value: $0.value) }
        return GmailMessageMetadataCandidate(id: message.id ?? id, labels: message.labelIds ?? [], internalDateMilliseconds: date, headers: headers, threadID: message.threadId)
    }

    private static func get<T: Decodable & Sendable>(_ url: URL, accessToken: String, using session: URLSession) async throws -> T {
        let data = try await readJSONData(url, accessToken: accessToken, using: session)
        let value = try JSONDecoder().decode(T.self, from: data)
        try ProviderReadScope.validate()
        return value
    }

    /// Shared internal read transport; callers construct only approved Gmail
    /// paths. No arbitrary URL, cookie, redirect or write is accepted.
    static func readJSONData(_ url: URL, accessToken: String, using session: URLSession = .shared, timeout: TimeInterval = 20) async throws -> Data {
        try ProviderReadScope.validate()
        try NetworkAccessPolicy.requireOnline()
        guard !accessToken.isEmpty else { throw GmailAPIError.unauthorized }
        guard url.scheme == "https", url.host == "gmail.googleapis.com", (url.port ?? 443) == 443,
              url.user == nil, url.password == nil, url.fragment == nil, url.path.hasPrefix("/gmail/v1/users/me/"),
              timeout.isFinite, timeout > 0, timeout <= 20 else { throw GmailAPIError.invalidResponse }
        var request = URLRequest(url: url)
        ProviderRequestPolicy.disableCaching(for: &request)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = timeout
        let (bytes, response) = try await session.bytes(for: request, delegate: GmailRedirectBlocker())
        try ProviderReadScope.validate()
        guard let response = response as? HTTPURLResponse else { throw GmailAPIError.invalidResponse }
        if response.expectedContentLength > Int64(maximumResponseBytes) {
            throw GmailAPIError.responseTooLarge
        }
        var data = Data()
        if response.expectedContentLength > 0 {
            data.reserveCapacity(min(Int(response.expectedContentLength), maximumResponseBytes))
        }
        for try await byte in bytes {
            guard data.count < maximumResponseBytes else { throw GmailAPIError.responseTooLarge }
            data.append(byte)
            if data.count & 4095 == 0 { try ProviderReadScope.validate() }
        }
        try ProviderReadScope.validate()
        switch response.statusCode {
        case 200..<300: return data
        case 401: throw GmailAPIError.unauthorized
        case 403: throw GmailAPIError.forbidden
        case 429:
            let headers = response.allHeaderFields.reduce(into: [String: String]()) { result, pair in
                if let key = pair.key as? String, let value = pair.value as? String { result[key] = value }
            }
            throw GmailAPIError.rateLimited(HTTPRetryAfter.retryDate(headers: headers))
        default: throw GmailAPIError.http(response.statusCode)
        }
    }

    private struct MessageList: Decodable, Sendable {
        let messages: [MessageReference]?
        let nextPageToken: String?
    }
    private struct MessageReference: Decodable, Sendable { let id: String }
    private struct MetadataMessage: Decodable, Sendable {
        let id: String?
        let threadId: String?
        let labelIds: [String]?
        let internalDate: String?
        let payload: Payload?
        struct Payload: Decodable, Sendable { let headers: [Header]? }
        struct Header: Decodable, Sendable { let name: String; let value: String }
    }
    private struct FullMessage: Decodable, Sendable {
        let id: String?
        let historyId: String?
        let labelIds: [String]?
        let payload: GmailMIMEPayload?
    }
    private struct MessageFrame: Decodable, Sendable { let id: String; let historyId: String?; let labelIds: [String]? }
}

private final class GmailRedirectBlocker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
