import Foundation

/// A host-selected MR, never a model-supplied URL or identifier. No token or
/// account identity enters the model context.
public struct GitLabConversationTarget: Equatable, Sendable {
    public let id: Int
    public let projectID: Int
    public let iid: Int
    public let url: URL
    public let expectedHead: String?
    public init(id: Int, projectID: Int, iid: Int, url: URL, expectedHead: String?) {
        self.id = id; self.projectID = projectID; self.iid = iid; self.url = url; self.expectedHead = expectedHead
    }
    public func validate(root: URL) throws {
        guard id > 0, projectID > 0, iid > 0, ProviderURLPolicy.isSameOriginHTTPS(url, as: root),
              url.query == nil, url.fragment == nil, expectedHead.map(Self.isHead) ?? true else { throw GitLabConversationError.invalidTarget }
    }
    public static func isHead(_ value: String) -> Bool {
        [40, 64].contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
    }
}

public enum GitLabConversationError: LocalizedError {
    case invalidTarget, invalidResponse, changed, invalidBudget
    public var errorDescription: String? {
        switch self {
        case .invalidTarget: "Choose one current GitLab MR from the loaded queue before including discussion text."
        case .invalidResponse: "GitLab's conversation sample could not be validated. It was not treated as an empty discussion."
        case .changed: "The selected MR identity or commit changed. Refresh Reviews, select it again and ask against the current version."
        case .invalidBudget: "The MR conversation read limits are invalid. No provider request was made."
        }
    }
}

public struct GitLabConversationRequest: Sendable {
    public enum Kind: Equatable, Sendable { case detail, discussions(page: Int) }
    public let kind: Kind
    public let target: GitLabConversationTarget
    public let timeout: TimeInterval
    public var path: String {
        let base = "/api/v4/projects/\(target.projectID)/merge_requests/\(target.iid)"
        switch kind { case .detail: return base; case .discussions(let page): return base+"/discussions?per_page=20&page=\(page)" }
    }
    public var maximumBytes: Int { kind == .detail ? 512 * 1024 : 2 * 1024 * 1024 }
}

public struct GitLabConversationResponse: Sendable {
    public let data: Data
    public let nextPage: String?
    public let link: String?
    public init(data: Data, nextPage: String? = nil, link: String? = nil) { self.data = data; self.nextPage = nextPage; self.link = link }
}

public struct GitLabConversationContext: Sendable {
    public let records: [AssistantEvidenceRecord]
    public let coverage: String
    public let isPartial: Bool
    public let checkedAt: Date
    public let verifiedHead: String?
}

public enum GitLabConversationFailureDisposition: Sendable { case retainPartial, abort }

/// One explicit question. Three 20-discussion pages, 20 notes per discussion,
/// 30 retained records / 8 KB, 45 seconds. No diff, file or attachment read.
/// Account/question leases are supplied by the adapter and checked around all
/// requests and decoding. Completed samples survive later isolated failures;
/// cancellation, revocation and changed MR identity/head discard everything.
public enum GitLabConversationContextReader {
    private struct Header: Decodable {
        let id: Int
        let project_id: Int
        let iid: Int
        let web_url: String
        let sha: String?
    }
    private struct Discussion: Decodable {
        let id: String
        let notes: [Note]
    }
    private struct Note: Decodable {
        struct Author: Decodable { let id: Int; let username: String?; let bot: Bool? }
        let id: Int
        let body: String
        let author: Author
        let created_at: String?
        let updated_at: String?
        let system: Bool
        let resolvable: Bool?
        let resolved: Bool?
        let project_id: Int?
        let noteable_id: Int?
        let noteable_type: String?
    }
    private struct Candidate {
        let id: Int
        let thread: Int
        let body: String
        let author: String
        let bot: Bool?
        let time: Date?
        let resolution: String
        let clipped: Bool
    }
    public static func read(target: GitLabConversationTarget, root: URL, maximumDuration: TimeInterval = 45,
                            validate: @Sendable () throws -> Void,
                            classifyFailure: @Sendable (Error) -> GitLabConversationFailureDisposition,
                            request: @escaping @Sendable (GitLabConversationRequest) async throws -> GitLabConversationResponse) async throws -> GitLabConversationContext {
        try Task.checkCancellation(); try validate(); try target.validate(root: root)
        guard maximumDuration.isFinite, (1...45).contains(maximumDuration) else { throw GitLabConversationError.invalidBudget }
        let start = ContinuousClock.now
        func remaining() -> TimeInterval { let d = start.duration(to: .now).components; return max(0, maximumDuration - Double(d.seconds) - Double(d.attoseconds) / 1e18) }
        func check() throws { try Task.checkCancellation(); try validate() }
        func get(_ kind: GitLabConversationRequest.Kind) async throws -> GitLabConversationResponse {
            try check()
            guard remaining() >= 1 else { throw URLError(.timedOut) }
            let input = GitLabConversationRequest(kind: kind, target: target, timeout: min(15, remaining()))
            let response = try await withThrowingTaskGroup(of: GitLabConversationResponse.self) { group in
                defer { group.cancelAll() }
                group.addTask { try await request(input) }
                group.addTask { try await Task.sleep(for: .seconds(input.timeout)); throw URLError(.timedOut) }
                guard let response = try await group.next() else { throw CancellationError() }
                return response
            }
            try check()
            guard response.data.count <= input.maximumBytes else { throw GitLabConversationError.invalidResponse }
            return response
        }
        func header() async throws -> String {
            let response = try await get(.detail)
            let value = try JSONDecoder().decode(Header.self, from: response.data)
            try check()
            guard value.id == target.id, value.project_id == target.projectID, value.iid == target.iid,
                  URL(string: value.web_url) == target.url else { throw GitLabConversationError.changed }
            guard let sha = value.sha, GitLabConversationTarget.isHead(sha) else { throw GitLabConversationError.invalidResponse }
            if let expected = target.expectedHead, expected.lowercased() != sha.lowercased() { throw GitLabConversationError.changed }
            return sha.lowercased()
        }
        func handling(_ error: Error) throws -> GitLabConversationFailureDisposition {
            try check()
            if error is CancellationError { throw error }
            if case GitLabConversationError.changed = error { throw error }
            return classifyFailure(error)
        }
        let firstHead = try await header()
        var pageNumber = 1, pages = 0, discussions = 0, notesInspected = 0, systemNotes = 0, malformedNotes = 0
        var candidates: [Candidate] = [], seenDiscussions = Set<String>(), noteParents: [Int: String] = [:]
        var omissions = false, exhausted = false, stopped = false, laterFailure = false
        scan: while pageNumber <= 3 {
            try check()
            guard remaining() >= 1 else { stopped = true; break }
            do {
                let response = try await get(.discussions(page: pageNumber))
                let values = try JSONDecoder().decode([Discussion].self, from: response.data)
                try check()
                guard values.count <= 20 else { throw GitLabConversationError.invalidResponse }
                // Reject an unrelated parent before using any text from this
                // page. Author names/body text never establish note identity.
                var pageParents = noteParents
                for discussion in values {
                    guard !discussion.id.isEmpty, discussion.id.utf8.count <= 128,
                          discussion.id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { throw GitLabConversationError.invalidResponse }
                    for note in discussion.notes.prefix(20) {
                        guard note.id > 0, note.author.id > 0,
                              note.project_id.map({ $0 == target.projectID }) ?? true,
                              note.noteable_id.map({ $0 == target.id }) ?? true,
                              note.noteable_type.map({ $0 == "MergeRequest" }) ?? true,
                              pageParents[note.id].map({ $0 == discussion.id }) ?? true else { throw GitLabConversationError.changed }
                        pageParents[note.id] = discussion.id
                    }
                }
                for discussion in values {
                    if !seenDiscussions.insert(discussion.id).inserted { omissions = true; continue }
                    discussions += 1
                    if discussion.notes.count > 20 { omissions = true }
                    for note in discussion.notes.prefix(20) {
                        notesInspected += 1
                        guard noteParents[note.id] == nil else { omissions = true; continue }
                        noteParents[note.id] = discussion.id
                        if note.system { systemNotes += 1; continue }
                        let cleaned = bounded(note.body, maximumBytes: 1200)
                        guard !cleaned.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { malformedNotes += 1; omissions = true; continue }
                        let author = note.author.username.map { bounded($0, maximumBytes: 80).text }.flatMap { $0.isEmpty ? nil : $0 } ?? "username not reported"
                        let time = note.updated_at.flatMap(parseDate) ?? note.created_at.flatMap(parseDate)
                        let resolution = note.resolvable == true ? (note.resolved.map { $0 ? "resolved at read" : "unresolved at read" } ?? "resolution not reported") : (note.resolvable == false ? "not resolvable" : "resolution capability not reported")
                        candidates.append(.init(id: note.id, thread: discussions, body: cleaned.text, author: author, bot: note.author.bot, time: time, resolution: resolution, clipped: cleaned.clipped))
                    }
                }
                pages += 1
                let decision = GitLabDiscussionPagination.decision(currentPage: pageNumber, itemCount: values.count, perPage: 20, maxPages: 3, nextPageHeader: response.nextPage, linkHeader: response.link)
                switch decision.outcome {
                case .complete: exhausted = true; break scan
                case .next(let next): pageNumber = next
                case .unavailable: omissions = true; break scan
                }
            } catch {
                let disposition = try handling(error)
                if disposition == .abort || pages == 0 { throw error }
                laterFailure = true; stopped = true
                break
            }
        }
        try check()
        var finalHead: String?
        // A rate/time stop must not start an extra request. Other later
        // failures are also disclosed rather than retried behind the preview.
        if !stopped, remaining() >= 1 {
            do {
                let head = try await header()
                guard head == firstHead else { throw GitLabConversationError.changed }
                finalHead = head
            } catch {
                let disposition = try handling(error)
                if disposition == .abort { throw error }
                laterFailure = true
            }
        }
        candidates.sort {
            if $0.time != $1.time { return ($0.time ?? .distantPast) > ($1.time ?? .distantPast) }
            return $0.id > $1.id
        }
        var records: [AssistantEvidenceRecord] = [], bytes = 0
        for note in candidates {
            let reference = "[Q\(records.count+1)]"
            let kind = note.bot.map { $0 ? "bot account reported by provider" : "account not marked as bot by provider" } ?? "bot classification not reported"
            let body = "Note text: "+note.body+(note.clipped ? " [TEXT CLIPPED]" : "")+"\nThread \(note.thread) · @\(note.author) · \(kind) · \(note.time?.formatted(date: .abbreviated, time: .shortened) ?? "note time unavailable") · \(note.resolution). A resolution flag is not code verification."
            guard records.count < 30, bytes+body.utf8.count <= 8000 else { omissions = true; continue }
            var link = URLComponents(url: target.url, resolvingAgainstBaseURL: false); link?.fragment = "note_\(note.id)"
            records.append(.init(reference: reference, body: body, category: .mergeRequestReview, link: link?.url))
            bytes += body.utf8.count; omissions = omissions || note.clipped
        }
        try check()
        let headCoverage = finalHead == nil ? "MR head was checked before reading but could not be rechecked; current-commit applicability is unknown" : "MR identity and head were checked before and after this read"
        let coverage = "PARTIAL selected GitLab MR conversation: \(pages) page(s), \(discussions) discussion(s), \(notesInspected) notes inspected; \(systemNotes) system notes excluded; \(malformedNotes) empty/unusable notes excluded; \(records.count) non-system note text record(s) retained. Up to 3×20 discussions, 20 notes/discussion, 1200 bytes/note, 30 records/8 KB, 45 seconds. \(exhausted ? "Discussion pagination exhausted." : "Discussion pagination incomplete.") \(headCoverage). \(laterFailure ? "A later read failed; completed samples only. " : "")\(omissions ? "Additional discussion, note or text omissions. " : "")Comment edits can race this sample; diffs, file contents, attachments and system-note text were not read. No full-history, absence-of-feedback, ownership, code-correctness or Sensei-verification claim."
        return .init(records: records, coverage: coverage, isPartial: true, checkedAt: .now, verifiedHead: finalHead)
    }
    private static func bounded(_ value: String, maximumBytes: Int) -> (text: String, clipped: Bool) {
        var text = "", bytes = 0
        for scalar in value.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar), ![9, 10, 13].contains(scalar.value) { continue }
            guard bytes+scalar.utf8.count <= maximumBytes else { return (text, true) }
            text.unicodeScalars.append(scalar); bytes += scalar.utf8.count
        }
        return (text, false)
    }
    private static func parseDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}
