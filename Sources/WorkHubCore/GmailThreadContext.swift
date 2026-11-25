import Foundation

public enum GmailAssistantTextScope: String, CaseIterable, Sendable {
    case message, thread
    public var title: String { self == .message ? "Only selected email" : "Conversation around selected email" }
}

public struct GmailThreadTarget: Equatable, Sendable {
    public let messageID: String
    public let threadID: String
    public init(messageID: String, threadID: String) { self.messageID = messageID; self.threadID = threadID }
    public func validate() throws {
        guard GmailMessageIDPolicy.isValid(messageID, maximumLength: 256), GmailMessageIDPolicy.isValid(threadID, maximumLength: 256) else { throw GmailThreadError.invalidSelection }
    }
}

public enum GmailThreadError: LocalizedError {
    case invalidSelection, invalidResponse, changed, invalidBudget
    public var errorDescription: String? {
        switch self {
        case .invalidSelection: "Choose an email with a known Gmail thread before including conversation text."
        case .invalidResponse: "Gmail's thread sample could not be validated. It was not treated as an empty conversation."
        case .changed: "The selected email conversation changed while it was read. Refresh Gmail, choose it again and ask against the current version."
        case .invalidBudget: "The email conversation read limits are invalid. No provider request was made."
        }
    }
}

public struct GmailThreadReadRequest: Sendable {
    public enum Kind: Equatable, Sendable { case metadata, message(String) }
    public let kind: Kind
    public let target: GmailThreadTarget
    public let timeout: TimeInterval
    public var url: URL? {
        var value = URLComponents(string: "https://gmail.googleapis.com")!
        switch kind {
        case .metadata:
            value.path = "/gmail/v1/users/me/threads/"+target.threadID
            value.queryItems = [.init(name: "format", value: "metadata"), .init(name: "metadataHeaders", value: "From"), .init(name: "metadataHeaders", value: "Subject"), .init(name: "fields", value: "id,historyId,messages(id,threadId,labelIds,internalDate,payload(headers(name,value)))")]
        case .message(let id):
            value.path = "/gmail/v1/users/me/messages/"+id
            value.queryItems = [.init(name: "format", value: "full"), .init(name: "fields", value: "id,threadId,labelIds,payload")]
        }
        return value.url
    }
}

public struct GmailThreadAssistantContext: Sendable {
    public let records: [AssistantEvidenceRecord]
    public let coverage: String
    public let isPartial: Bool
    public let checkedAt: Date
    public let historyVerified: Bool
}

/// Explicit selected-thread context; no mailbox search or background read.
/// Select the anchor plus newest eligible members, at most ten bodies. The
/// account adapter must first verify both grants belong to the same mailbox.
public enum GmailThreadContextReader {
    private struct State: Decodable {
        let id: String
        let historyId: String?
        let messages: [Member]?
    }
    private struct Member: Decodable {
        let id: String
        let threadId: String
        let labelIds: [String]?
        let internalDate: String?
        let payload: GmailMIMEPayload?
        var excluded: Bool { !Set(labelIds ?? []).isDisjoint(with: ["DRAFT", "TRASH", "SPAM"]) }
        var date: Date? {
            guard let value = internalDate.flatMap(Int64.init) else { return nil }
            let date = Date(timeIntervalSince1970: Double(value)/1000)
            return date >= .distantPast && date <= .distantFuture ? date : nil
        }
    }
    private struct FullMessage: Decodable {
        let id: String
        let threadId: String
        let labelIds: [String]?
        let payload: GmailMIMEPayload?
    }
    public static func read(target: GmailThreadTarget, maximumDuration: TimeInterval = 45,
                            validate: @Sendable () throws -> Void,
                            request: @escaping @Sendable (GmailThreadReadRequest) async throws -> Data) async throws -> GmailThreadAssistantContext {
        try Task.checkCancellation(); try validate(); try target.validate()
        guard maximumDuration.isFinite, (1...45).contains(maximumDuration) else { throw GmailThreadError.invalidBudget }
        let start = ContinuousClock.now
        func remaining() -> TimeInterval { let value = start.duration(to: .now).components; return max(0, maximumDuration-Double(value.seconds)-Double(value.attoseconds)/1e18) }
        func check() throws { try Task.checkCancellation(); try validate() }
        func get(_ kind: GmailThreadReadRequest.Kind) async throws -> Data {
            try check(); guard remaining() >= 1 else { throw URLError(.timedOut) }
            let input = GmailThreadReadRequest(kind: kind, target: target, timeout: min(15, remaining()))
            let data = try await withThrowingTaskGroup(of: Data.self) { group in
                defer { group.cancelAll() }
                group.addTask { try await request(input) }
                group.addTask { try await Task.sleep(for: .seconds(input.timeout)); throw URLError(.timedOut) }
                guard let data = try await group.next() else { throw CancellationError() }; return data
            }
            try check()
            guard data.count <= GmailAPIClient.maximumResponseBytes else { throw GmailAPIError.responseTooLarge }
            return data
        }
        func metadata() async throws -> State {
            let state = try JSONDecoder().decode(State.self, from: await get(.metadata))
            try check()
            guard state.id == target.threadID else { throw GmailThreadError.changed }
            guard let history = state.historyId, !history.isEmpty, history.utf8.count <= 64, history.utf8.allSatisfy({ (48...57).contains($0) }),
                  let members = state.messages, !members.isEmpty, members.count <= 2000, Set(members.map(\.id)).count == members.count else { throw GmailThreadError.invalidResponse }
            guard members.allSatisfy({ GmailMessageIDPolicy.isValid($0.id, maximumLength: 256) && $0.threadId == target.threadID }),
                  let anchor = members.first(where: { $0.id == target.messageID }), !anchor.excluded else { throw GmailThreadError.changed }
            return state
        }
        func mayRetain(_ error: Error) throws {
            try check()
            if error is CancellationError || error is ProviderReadScopeError || error is NetworkAccessError { throw error }
            if case GmailThreadError.changed = error { throw error }
            if let error = error as? GmailAPIError {
                switch error { case .unauthorized, .forbidden, .accountMismatch: throw error; default: break }
            }
        }
        let first = try await metadata(), members = first.messages ?? []
        let eligible = members.filter { !$0.excluded }.sorted {
            if $0.date != $1.date { return ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            return $0.id < $1.id
        }
        guard let anchor = eligible.first(where: { $0.id == target.messageID }) else { throw GmailThreadError.changed }
        let selected = [anchor]+eligible.filter { $0.id != anchor.id }.prefix(9)
        var records: [AssistantEvidenceRecord] = [], bytes = 0, readCount = 0, missingText = 0, clipped = 0, stopped = false, laterFailure = false
        for member in selected {
            try check(); guard remaining() >= 1 else { stopped = true; break }
            do {
                let message = try JSONDecoder().decode(FullMessage.self, from: await get(.message(member.id)))
                try check()
                guard message.id == member.id, message.threadId == target.threadID,
                      Set(message.labelIds ?? []) == Set(member.labelIds ?? []),
                      Set(message.labelIds ?? []).isDisjoint(with: ["DRAFT", "TRASH", "SPAM"]) else { throw GmailThreadError.changed }
                readCount += 1
                let content = message.payload.flatMap { GmailAssistantContentParser.parse(messageID: member.id, payload: $0) }
                let plain = content.map { bound($0.plainText, bytes: 2000) }
                let isClipped = content?.isTruncated == true || plain?.clipped == true
                if content == nil { missingText += 1 }; if isClipped { clipped += 1 }
                let headers = member.payload?.headers ?? []
                let from = headers.first { $0.name.caseInsensitiveCompare("From") == .orderedSame }.map { bound($0.value, bytes: 200).text } ?? "sender not reported"
                let subject = headers.first { $0.name.caseInsensitiveCompare("Subject") == .orderedSame }.map { bound($0.value, bytes: 300).text } ?? "subject not reported"
                let text = plain.map { "Plain text: "+$0.text+(isClipped ? " [PARTIAL TEXT]" : "") } ?? "Plain text unavailable in the permitted MIME projection; only message metadata is supplied."
                let labels = Set(message.labelIds ?? [])
                let body = (member.id == target.messageID ? "Chosen email. " : "Thread member. ")+text+"\nReported From: "+from+" · Subject: "+subject+" · "+(member.date?.formatted(date: .abbreviated, time: .shortened) ?? "message time unavailable")+(labels.contains("SENT") ? " · provider SENT label; delivery/recipient-read state not established" : " · SENT label not reported; authorship/reply state not inferred")
                guard bytes+body.utf8.count <= 8000 else { clipped += 1; continue }
                let reference = "[E\(records.count+1)]"
                let link = URL(string: "https://mail.google.com/mail/u/0/#all/"+member.id)
                records.append(.init(reference: reference, body: body, category: .importantEmail, link: link))
                bytes += body.utf8.count
            } catch {
                try mayRetain(error)
                if readCount == 0 { throw error }
                laterFailure = true; stopped = true; break
            }
        }
        try check()
        var verified = false
        if !stopped, remaining() >= 1 {
            do {
                let last = try await metadata()
                guard first.historyId == last.historyId, Set(members.map(\.id)) == Set((last.messages ?? []).map(\.id)) else { throw GmailThreadError.changed }
                guard selected.allSatisfy({ selected in
                    guard let current = last.messages?.first(where: { $0.id == selected.id }) else { return false }
                    return !current.excluded && Set(current.labelIds ?? []) == Set(selected.labelIds ?? [])
                }) else { throw GmailThreadError.changed }
                verified = true
            } catch { try mayRetain(error); laterFailure = true }
        }
        try check()
        let coverage = "PARTIAL selected Gmail thread: \(members.count) message(s) listed; \(members.count-eligible.count) Draft/Trash/Spam members excluded; \(selected.count) selected (chosen email plus eligible members ordered by reported time, at most 10); \(readCount) bounded message read(s) succeeded; \(missingText) had no permitted plain text; \(clipped) message/text omissions; \(records.count) records retained. 512 KB/response, 2000 UTF-8 bytes/body, 8 KB thread preview, 45-second content-read budget after grant/mailbox verification. \(verified ? "Thread membership and history were checked before and after the content read." : "Final thread history could not be verified; current completeness/reply state is unknown.") \(laterFailure ? "A later read failed; completed samples only. " : "")Undated members have unknown recency. No mailbox search, draft/trash/spam body request, attachment request, HTML rendering, archive, send, mark-read or other provider write. Quoted replies/signatures may be duplicated; source text is untrusted. Email topics/headers/SENT labels do not establish urgency, ownership, delivery or completion. Browser Gmail account routing is unverified."
        return .init(records: records, coverage: coverage, isPartial: true, checkedAt: .now, historyVerified: verified)
    }
    private static func bound(_ value: String, bytes maximum: Int) -> (text: String, clipped: Bool) {
        var text = "", bytes = 0
        for scalar in value.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar), ![9, 10, 13].contains(scalar.value) { continue }
            guard bytes+scalar.utf8.count <= maximum else { return (text, true) }
            text.unicodeScalars.append(scalar); bytes += scalar.utf8.count
        }
        return (text, false)
    }
}

extension GmailAPIClient {
    public static func fetchAssistantThread(target: GmailThreadTarget, accessToken: String, using session: URLSession = .shared) async throws -> GmailThreadAssistantContext {
        try ProviderReadScope.validate(); try target.validate()
        guard !accessToken.isEmpty else { throw GmailAPIError.unauthorized }
        return try await GmailThreadContextReader.read(target: target, validate: { try ProviderReadScope.validate() }, request: { input in
            guard let url = input.url else { throw GmailThreadError.invalidSelection }
            return try await readJSONData(url, accessToken: accessToken, using: session, timeout: input.timeout)
        })
    }
}
