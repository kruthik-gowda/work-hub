import Foundation
import Security
import WorkHubCore

struct GitLabUser: Decodable, Sendable {
    let id: Int
    let username: String
    let name: String
}

struct GitLabMergeRequest: Decodable, Sendable {
    let id: Int
    let iid: Int
    let project_id: Int
    let title: String
    let web_url: String
    let updated_at: String
    let draft: Bool?
    let author: Author
    let references: References?
    let head_pipeline: GitLabPipelineSnapshot?
    let sha: String?

    struct Author: Decodable, Sendable { let id: Int; let name: String; let username: String }
    struct References: Decodable, Sendable { let full: String? }
}

enum GitLabReviewActivity: Sendable {
    case authorReplied(needsYourReply: Bool)
    case newComment(username: String?, isBot: Bool)
    case quiet
    case unavailable(reason: String)
}

struct GitLabReviewQueue: Sendable {
    let mergeRequests: [GitLabMergeRequest]
    let activityByMergeRequestID: [Int: GitLabReviewActivity]
    let inspectedCount: Int
    let paginationStatus: GitLabPaginationStatus
    let authoredQueue: GitLabAuthoredMRQueue
    let detailCheckedIDs: Set<Int>
    let connectionRevision: UInt64
}

enum GitLabAuthoredMRActivity: Sendable {
    case latestComment(GitLabRecentComment)
    case noComments
    case unavailable(String)
}

struct GitLabAuthoredMRQueue: Sendable {
    let mergeRequests: [GitLabMergeRequest]
    let activityByMergeRequestID: [Int: GitLabAuthoredMRActivity]
    let inspectedCount: Int
    let hasMore: Bool
    let unavailableReason: String?
}

struct GitLabPipelineSecurityResult: Sendable {
    let mergeRequest: GitLabMergeRequest
    let findings: [GitLabSecurityFinding]?
    let hasMore: Bool
    let unavailableReason: String?
}

enum GitLabPaginationStatus: Sendable {
    case complete(pages: Int)
    case pageLimitReached(maxPages: Int)
    case metadataMissing(page: Int)
    case partialFailure(page: Int, message: String)

    var summary: String {
        switch self {
        case .complete(let pages):
            "All review queue pages loaded (\(pages))."
        case .pageLimitReached(let maxPages):
            "Showing a partial queue: stopped at the \(maxPages)-page safety limit."
        case .metadataMissing(let page):
            "Showing a partial queue: GitLab pagination data was incomplete after page \(page)."
        case .partialFailure(let page, let message):
            "Showing a partial queue: page \(page) could not be loaded. \(message)"
        }
    }
}

struct GitLabAccount: Codable, Sendable {
    let baseURL: String
    let userID: Int
    let username: String
    let name: String
}

enum GitLabConnectionError: LocalizedError {
    case invalidURL
    case badResponse
    case unauthorized
    case forbidden
    case rateLimited(until: Date?)
    case http(Int)
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidURL: "Enter a valid HTTPS GitLab address."
        case .badResponse: "GitLab returned a response Work Hub could not read."
        case .unauthorized: "GitLab rejected this token. Check that it is valid and has read_api access."
        case .forbidden: "GitLab denied access. Confirm your account can access the projects and the token has read_api access."
        case .rateLimited(let until):
            if let until { "GitLab rate limited this request. Try again after \(until.formatted(date: .omitted, time: .shortened))." }
            else { "GitLab rate limited this request. Wait briefly before refreshing." }
        case .http(let code): "GitLab returned HTTP \(code)."
        case .keychain(let status): "macOS Keychain error (\(status))."
        }
    }
}

enum GitLabConnection {
    private static let revision = ConnectionRevision()
    static var currentRevision: UInt64 { revision.current() }
    private static let service = "com.local.workhub.gitlab"
    private static let accountDefaultsKey = "gitlabAccount"
    private static let lastReviewSuccessKey = "gitlabReviewQueueLastSuccess"

    static var lastReviewQueueSuccess: Date? {
        UserDefaults.standard.object(forKey: lastReviewSuccessKey) as? Date
    }

    static var account: GitLabAccount? {
        guard let data = UserDefaults.standard.data(forKey: accountDefaultsKey) else { return nil }
        return try? JSONDecoder().decode(GitLabAccount.self, from: data)
    }

    static func connect(baseURL: String, token: String) async throws -> GitLabAccount {
        let expected = revision.beginReplacement()
        return try await ProviderReadScope.$leases.withValue([revision.readLease(expected: expected)]) {
            let root = try validatedRoot(baseURL)
            let user: GitLabUser = try await request(path: "/api/v4/user", root: root, token: token)
            return try revision.completeReplacement(ifCurrent: expected) {
                try store(token: token, host: root.host ?? "gitlab.com")
                let account = GitLabAccount(baseURL: root.absoluteString, userID: user.id, username: user.username, name: user.name)
                UserDefaults.standard.removeObject(forKey: lastReviewSuccessKey)
                let data = try JSONEncoder().encode(account); UserDefaults.standard.set(data, forKey: accountDefaultsKey)
                return account
            }.value
        }
    }

    static func loadReviewQueue() async throws -> GitLabReviewQueue {
        let expected = revision.current()
        return try await ProviderReadScope.$leases.withValue([revision.readLease(expected: expected)]) {
            do {
                let queue = try await loadReviewQueueAttempt()
                return try revision.perform(ifCurrent: expected) {
                    let partial: Bool
                    if case .complete = queue.paginationStatus { partial = false } else { partial = true }
                    UserDefaults.standard.set(Date(), forKey: lastReviewSuccessKey)
                    SourceSyncLedger.recordBestEffort(source: "GitLab", outcome: partial || queue.authoredQueue.unavailableReason != nil ? .partial : .success)
                    return queue
                }
            } catch {
                try? revision.perform(ifCurrent: expected) { SourceSyncLedger.recordBestEffort(source: "GitLab", outcome: .unavailable) }
                throw error
            }
        }
    }

    static func fetchAssistantConversation(_ choice: GitLabAssistantConversationChoice) async throws -> GitLabConversationContext {
        try Task.checkCancellation(); try ProviderReadScope.validate()
        guard currentRevision == choice.connectionRevision else { throw ProviderReadScopeError.changed }
        return try await ProviderReadScope.$leases.withValue(ProviderReadScope.leases+[revision.readLease(expected: choice.connectionRevision)]) {
            try ProviderReadScope.validate()
            guard let account else { throw GitLabConnectionError.unauthorized }
            let root = try validatedRoot(account.baseURL)
            try choice.target.validate(root: root)
            guard let host = root.host else { throw GitLabConnectionError.invalidURL }
            let token = try await readToken(host: host)
            try ProviderReadScope.validate()
            return try await GitLabConversationContextReader.read(target: choice.target, root: root, validate: {
                try ProviderReadScope.validate()
            }, classifyFailure: conversationFailureDisposition, request: { input in
                let (data, response) = try await requestResponse(path: input.path, root: root, token: token, timeout: input.timeout, maximumBytes: input.maximumBytes)
                return .init(data: data, nextPage: response.value(forHTTPHeaderField: "X-Next-Page"), link: response.value(forHTTPHeaderField: "Link"))
            })
        }
    }

    static func fetchCodeContext(_ choice: GitLabAssistantConversationChoice) async throws -> GitLabCodeContext {
        try Task.checkCancellation(); try ProviderReadScope.validate()
        guard currentRevision == choice.connectionRevision else { throw ProviderReadScopeError.changed }
        return try await ProviderReadScope.$leases.withValue(ProviderReadScope.leases+[revision.readLease(expected:choice.connectionRevision)]) {
            guard let account else { throw GitLabConnectionError.unauthorized }
            let root = try validatedRoot(account.baseURL)
            try choice.target.validate(root:root)
            guard choice.target.expectedHead != nil, let host = root.host else { throw GitLabConversationError.invalidTarget }
            let token = try await readToken(host:host)
            return try await GitLabCodeReader.read(target:choice.target,root:root,validate:{ try ProviderReadScope.validate() },request:{ input in
                let (data,response) = try await requestResponse(path:input.path,root:root,token:token,timeout:input.timeout,maximumBytes:input.maximumBytes)
                return .init(data:data,nextPage:response.value(forHTTPHeaderField:"X-Next-Page"),link:response.value(forHTTPHeaderField:"Link"))
            })
        }
    }

    static func conversationFailureDisposition(_ error: Error) -> GitLabConversationFailureDisposition {
        if error is CancellationError || error is ProviderReadScopeError || error is ConnectorCredentialError || error is NetworkAccessError { return .abort }
        if let error = error as? GitLabConnectionError {
            switch error { case .unauthorized, .forbidden, .keychain, .invalidURL: return .abort; default: break }
        }
        return .retainPartial
    }

    private static func loadReviewQueueAttempt() async throws -> GitLabReviewQueue {
        guard let account else { throw GitLabConnectionError.unauthorized }
        let root = try validatedRoot(account.baseURL)
        guard let host = root.host else { throw GitLabConnectionError.invalidURL }
        let token = try await readToken(host: host)
        async let authoredQueueTask = Self.loadAuthoredMRQueue(account: account, root: root, token: token)
        let maxPages = 20
        var items: [GitLabMergeRequest] = []
        var seenIDs = Set<Int>()
        var pagesFetched = 0
        var paginationStatus: GitLabPaginationStatus = .complete(pages: 0)
        var page = 1
        while pagesFetched < maxPages {
            let path = "/api/v4/merge_requests?scope=all&state=opened&reviewer_id=\(account.userID)&per_page=100&order_by=updated_at&sort=desc&page=\(page)"
            let pageItems: [GitLabMergeRequest]
            let response: HTTPURLResponse
            do {
                let (data, pageResponse) = try await requestResponse(path: path, root: root, token: token)
                pageItems = try JSONDecoder().decode([GitLabMergeRequest].self, from: data)
                response = pageResponse
            } catch {
                if pagesFetched == 0 { throw error }
                paginationStatus = .partialFailure(page: page, message: error.localizedDescription)
                break
            }
            for item in pageItems where seenIDs.insert(item.id).inserted {
                items.append(item)
            }
            pagesFetched += 1

            let step = GitLabPagination.step(
                currentPage: page,
                nextPageHeader: response.value(forHTTPHeaderField: "X-Next-Page"),
                linkHeader: response.value(forHTTPHeaderField: "Link")
            )
            guard step.isValid else {
                paginationStatus = .metadataMissing(page: page)
                break
            }
            guard let nextPage = step.nextPage else {
                if pageItems.count >= 100 && !step.hasMetadata {
                    paginationStatus = .metadataMissing(page: page)
                } else {
                    paginationStatus = .complete(pages: pagesFetched)
                }
                break
            }
            if pagesFetched == maxPages {
                paginationStatus = .pageLimitReached(maxPages: maxPages)
                break
            }
            page = nextPage
        }

        let inspected = Array(items.prefix(25))
        let activity = await withTaskGroup(of: (Int, GitLabReviewActivity).self, returning: [Int: GitLabReviewActivity].self) { group in
            var next = 0
            var values: [Int: GitLabReviewActivity] = [:]
            for item in inspected.prefix(4) {
                group.addTask { (item.id, await Self.discussionActivity(for: item, account: account, root: root, token: token)) }
                next += 1
            }
            while let (id, result) = await group.next() {
                values[id] = result
                if next < inspected.count {
                    let item = inspected[next]
                    group.addTask { (item.id, await Self.discussionActivity(for: item, account: account, root: root, token: token)) }
                    next += 1
                }
            }
            return values
        }
        let authoredQueue = await authoredQueueTask
        // Prioritize recent authored work, then review requests. Hydrate at
        // most eight exact MRs; list APIs often omit head_pipeline entirely.
        var candidateIDs = Set<Int>()
        let candidates = Array((authoredQueue.mergeRequests + items).filter { candidateIDs.insert($0.id).inserted }.prefix(8))
        let details = await withTaskGroup(of: (Int, GitLabMergeRequest?).self, returning: [Int: GitLabMergeRequest].self) { group in
            var next = 0, values: [Int: GitLabMergeRequest] = [:]
            func add(_ item: GitLabMergeRequest) {
                group.addTask {
                    do {
                        let detail: GitLabMergeRequest = try await request(path: "/api/v4/projects/\(item.project_id)/merge_requests/\(item.iid)", root: root, token: token)
                        guard detail.id == item.id, detail.project_id == item.project_id, detail.iid == item.iid else { return (item.id, nil) }
                        return (item.id, detail)
                    } catch { return (item.id, nil) }
                }
            }
            for item in candidates.prefix(4) { add(item); next += 1 }
            while let (id, detail) = await group.next() {
                if let detail { values[id] = detail }
                if next < candidates.count { add(candidates[next]); next += 1 }
            }
            return values
        }
        items = items.map { details[$0.id] ?? $0 }
        let hydratedAuthored = GitLabAuthoredMRQueue(mergeRequests: authoredQueue.mergeRequests.map { details[$0.id] ?? $0 }, activityByMergeRequestID: authoredQueue.activityByMergeRequestID, inspectedCount: authoredQueue.inspectedCount, hasMore: authoredQueue.hasMore, unavailableReason: authoredQueue.unavailableReason)
        try ProviderReadScope.validate()
        return GitLabReviewQueue(mergeRequests: items, activityByMergeRequestID: activity, inspectedCount: inspected.count, paginationStatus: paginationStatus, authoredQueue: hydratedAuthored, detailCheckedIDs: Set(details.keys), connectionRevision: currentRevision)
    }

    private static func loadAuthoredMRQueue(account: GitLabAccount, root: URL, token: String) async -> GitLabAuthoredMRQueue {
        do {
            let path = "/api/v4/merge_requests?scope=created_by_me&state=opened&per_page=100&order_by=updated_at&sort=desc&page=1"
            let (data, response) = try await requestResponse(path: path, root: root, token: token)
            let allItems = try JSONDecoder().decode([GitLabMergeRequest].self, from: data)
            let items = Array(allItems.prefix(25))
            let step = GitLabPagination.step(
                currentPage: 1,
                nextPageHeader: response.value(forHTTPHeaderField: "X-Next-Page"),
                linkHeader: response.value(forHTTPHeaderField: "Link")
            )
            let hasMore = !step.isValid || step.nextPage != nil || (!step.hasMetadata && allItems.count >= 100)
            let inspected = Array(items.prefix(10))
            let activity = await withTaskGroup(of: (Int, GitLabAuthoredMRActivity).self, returning: [Int: GitLabAuthoredMRActivity].self) { group in
                var next = 0
                var values: [Int: GitLabAuthoredMRActivity] = [:]
                func add(_ item: GitLabMergeRequest) {
                    group.addTask { (item.id, await Self.latestAuthoredMRComment(for: item, account: account, root: root, token: token)) }
                }
                for item in inspected.prefix(3) { add(item); next += 1 }
                while let (id, result) = await group.next() {
                    values[id] = result
                    if next < inspected.count { add(inspected[next]); next += 1 }
                }
                return values
            }
            return GitLabAuthoredMRQueue(mergeRequests: items, activityByMergeRequestID: activity, inspectedCount: inspected.count, hasMore: hasMore, unavailableReason: nil)
        } catch {
            return GitLabAuthoredMRQueue(mergeRequests: [], activityByMergeRequestID: [:], inspectedCount: 0, hasMore: false, unavailableReason: error.localizedDescription)
        }
    }

    private static func latestAuthoredMRComment(for item: GitLabMergeRequest, account: GitLabAccount, root: URL, token: String) async -> GitLabAuthoredMRActivity {
        var notes: [GitLabCommentCandidate] = []
        var page = 1
        while page <= 3 {
            do {
                let path = "/api/v4/projects/\(item.project_id)/merge_requests/\(item.iid)/notes?per_page=100&sort=desc&order_by=created_at&page=\(page)"
                let (data, response) = try await requestResponse(path: path, root: root, token: token)
                let pageNotes = try JSONDecoder().decode([GitLabMRNote].self, from: data)
                notes.append(contentsOf: pageNotes.map {
                    GitLabCommentCandidate(authorID: $0.author.id, username: $0.author.username, isBot: $0.author.bot ?? false, createdAt: $0.created_at, isSystem: $0.system)
                })
                if let latest = GitLabAuthoredMRActivityParser.latestComment(notes, signedInUserID: account.userID) {
                    return .latestComment(latest)
                }
                let decision = GitLabDiscussionPagination.decision(
                    currentPage: page,
                    itemCount: pageNotes.count,
                    nextPageHeader: response.value(forHTTPHeaderField: "X-Next-Page"),
                    linkHeader: response.value(forHTTPHeaderField: "Link")
                )
                switch decision.outcome {
                case .complete: return .noComments
                case .next(let nextPage): page = nextPage
                case .unavailable(let reason): return .unavailable(reason)
                }
            } catch {
                return .unavailable(error.localizedDescription)
            }
        }
        return .unavailable("Comment scan reached its 3-page safety limit without a non-system comment.")
    }

    static func pipelineSecurityCandidates(queue: GitLabReviewQueue, limit: Int = 8) -> (items: [GitLabMergeRequest], hasMore: Bool) {
        let allRequests = queue.mergeRequests + queue.authoredQueue.mergeRequests
        let requestsByID = Dictionary(allRequests.map { ($0.id, $0) }, uniquingKeysWith: { first, second in
            (parseGitLabTimestamp(first.updated_at) ?? .distantPast) >= (parseGitLabTimestamp(second.updated_at) ?? .distantPast)
                ? first : second
        })
        func candidates(_ requests: [GitLabMergeRequest]) -> [GitLabPipelineCandidate] {
            requests.compactMap { request in
                guard let pipelineID = request.head_pipeline?.id else { return nil }
                return GitLabPipelineCandidate(
                    mergeRequestID: request.id,
                    pipelineID: pipelineID,
                    updatedAt: parseGitLabTimestamp(request.updated_at) ?? .distantPast
                )
            }
        }
        let selection = GitLabPipelineCandidateSelector.select(
            assigned: candidates(queue.mergeRequests),
            authored: candidates(queue.authoredQueue.mergeRequests),
            authoredListIsIncomplete: queue.authoredQueue.hasMore || queue.authoredQueue.unavailableReason != nil,
            limit: limit
        )
        let items = selection.candidates.compactMap { requestsByID[$0.mergeRequestID] }
        return (
            items,
            selection.hasMore || items.count < selection.candidates.count
        )
    }

    private static func parseGitLabTimestamp(_ raw: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) { return date }
        let standard = ISO8601DateFormatter()
        return standard.date(from: raw)
    }

    static func loadPipelineSecurity(queue: GitLabReviewQueue) async throws -> [GitLabPipelineSecurityResult] {
        let expected = queue.connectionRevision
        return try await ProviderReadScope.$leases.withValue([revision.readLease(expected: expected)]) {
            try ProviderReadScope.validate()
            let value = try await loadPipelineSecurityAttempt(queue: queue)
            try ProviderReadScope.validate()
            return value
        }
    }
    private static func loadPipelineSecurityAttempt(queue: GitLabReviewQueue) async throws -> [GitLabPipelineSecurityResult] {
        do {
            guard let account else { throw GitLabConnectionError.unauthorized }
            let root = try validatedRoot(account.baseURL)
            guard let host = root.host else { throw GitLabConnectionError.invalidURL }
            let token = try await readToken(host: host)
            let selection = pipelineSecurityCandidates(queue: queue)
            let candidates = selection.items
            guard !candidates.isEmpty else {
                try revision.perform(ifCurrent: queue.connectionRevision) { SourceSyncLedger.recordBestEffort(source: "GitLab security reports", outcome: .partial) }
                return []
            }
            let results = await withTaskGroup(of: GitLabPipelineSecurityResult?.self, returning: [GitLabPipelineSecurityResult].self) { group in
                var results: [GitLabPipelineSecurityResult] = []
                var next = 0
                func add(_ item: GitLabMergeRequest) {
                    group.addTask {
                        guard let pipelineID = item.head_pipeline?.id else { return nil }
                        do {
                            let payload = try await Self.requestSecurityFindings(pipelineID: pipelineID, root: root, token: token)
                            return GitLabPipelineSecurityResult(mergeRequest: item, findings: payload.findings, hasMore: payload.hasMore, unavailableReason: nil)
                        } catch {
                            return GitLabPipelineSecurityResult(mergeRequest: item, findings: nil, hasMore: false, unavailableReason: error.localizedDescription)
                        }
                    }
                }
                for item in candidates.prefix(3) { add(item); next += 1 }
                while let result = await group.next() {
                    if let result { results.append(result) }
                    if next < candidates.count { add(candidates[next]); next += 1 }
                }
                return results
            }
            let failures = results.filter { $0.findings == nil }.count
            let outcome = GitLabSecurityBatchCoverage.outcome(
                requestedCount: candidates.count,
                resultCount: results.count,
                unavailableCount: failures,
                hasMorePages: results.contains(where: \.hasMore),
                reachedSafetyCap: selection.hasMore
            )
            try revision.perform(ifCurrent: queue.connectionRevision) { SourceSyncLedger.recordBestEffort(source: "GitLab security reports", outcome: outcome) }
            return results
        } catch {
            try? revision.perform(ifCurrent: queue.connectionRevision) { SourceSyncLedger.recordBestEffort(source: "GitLab security reports", outcome: .unavailable) }
            throw error
        }
    }

    private static func requestSecurityFindings(pipelineID: Int, root: URL, token: String) async throws -> (findings: [GitLabSecurityFinding], hasMore: Bool) {
        let report = try await GitLabSecurityReportClient.fetch(pipelineID: pipelineID, root: root, token: token)
        return (report.nodes, report.pageInfo.hasNextPage)
    }

    private static func discussionActivity(for item: GitLabMergeRequest, account: GitLabAccount, root: URL, token: String) async -> GitLabReviewActivity {
        do {
            var allDiscussions: [GitLabDiscussion] = []
            var page = 1
            while page <= 5 {
                let path = "/api/v4/projects/\(item.project_id)/merge_requests/\(item.iid)/discussions?per_page=100&page=\(page)"
                let (data, response) = try await requestResponse(path: path, root: root, token: token)
                let pageNotes = try JSONDecoder().decode([GitLabDiscussion].self, from: data)
                allDiscussions.append(contentsOf: pageNotes)
                let decision = GitLabDiscussionPagination.decision(
                    currentPage: page,
                    itemCount: pageNotes.count,
                    nextPageHeader: response.value(forHTTPHeaderField: "X-Next-Page"),
                    linkHeader: response.value(forHTTPHeaderField: "Link")
                )
                switch decision.outcome {
                case .complete:
                    page = 6
                case .next(let nextPage):
                    page = nextPage
                case .unavailable(let reason):
                    return .unavailable(reason: reason)
                }
            }
            let threads = allDiscussions.map { discussion in
                discussion.notes.map { note in
                    GitLabDiscussionNoteSignal(
                        authorID: note.author.id,
                        username: note.author.username,
                        isBot: note.author.bot ?? false,
                        createdAt: note.created_at,
                        isSystem: note.system,
                        resolvable: note.resolvable ?? false,
                        resolved: note.resolved ?? false
                    )
                }
            }
            switch GitLabDiscussionActivityParser.latestSignal(threads: threads, signedInUserID: account.userID, mergeRequestAuthorID: item.author.id) {
            case .authorReplied(let needsYourReply): return .authorReplied(needsYourReply: needsYourReply)
            case .newComment(let username, let isBot): return .newComment(username: username, isBot: isBot)
            case .quiet: return .quiet
            }
        } catch {
            return .unavailable(reason: error.localizedDescription)
        }
    }

    static func disconnect() throws {
        try revision.invalidate {
        if let account, let host = URL(string: account.baseURL)?.host { try removeToken(host: host) }
        UserDefaults.standard.removeObject(forKey: accountDefaultsKey)
        UserDefaults.standard.removeObject(forKey: lastReviewSuccessKey)
        }
    }

    static func isTrustedProviderURL(_ url: URL) -> Bool {
        guard let configuredRoot = account.flatMap({ URL(string: $0.baseURL) }) else { return false }
        return ProviderURLPolicy.isSameOriginHTTPS(url, as: configuredRoot)
    }

    private static func validatedRoot(_ value: String) throws -> URL {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: normalized), url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
            throw GitLabConnectionError.invalidURL
        }
        return url
    }

    private static func request<T: Decodable & Sendable>(path: String, root: URL, token: String) async throws -> T {
        let (data, _) = try await requestResponse(path: path, root: root, token: token)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func requestResponse(path: String, root: URL, token: String, timeout: TimeInterval = 20, maximumBytes: Int = 4 * 1_024 * 1_024) async throws -> (Data, HTTPURLResponse) {
        try NetworkAccessPolicy.requireOnline()
        guard let url = URL(string: path, relativeTo: root), ProviderURLPolicy.isSameOriginHTTPS(url, as: root),
              timeout.isFinite, timeout > 0, timeout <= 20, (1...4 * 1024 * 1024).contains(maximumBytes) else { throw GitLabConnectionError.invalidURL }
        var request = URLRequest(url: url)
        ProviderRequestPolicy.disableCaching(for: &request)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue(token, forHTTPHeaderField: "PRIVATE-TOKEN")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = timeout
        let (data, response) = try await BoundedHTTPResponseReader.read(request, using: .shared, maximumBytes: maximumBytes, delegate: RedirectBlocker())
        switch response.statusCode {
        case 200..<300: return (data, response)
        case 401: throw GitLabConnectionError.unauthorized
        case 403: throw GitLabConnectionError.forbidden
        case 429: throw GitLabConnectionError.rateLimited(until: HTTPRetryAfter.retryDate(headers: response.allHeaderFields.reduce(into: [:]) { result, pair in
            if let key = pair.key as? String, let value = pair.value as? String { result[key] = value }
        }))
        default: throw GitLabConnectionError.http(response.statusCode)
        }
    }

    private static func keychainQuery(host: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: host]
    }

    private static func store(token: String, host: String) throws {
        var query = keychainQuery(host: host)
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        let secret = Data(token.utf8)
        if status == errSecSuccess {
            let result = ConnectorCredentialStore.update(query as CFDictionary, [kSecValueData as String: secret] as CFDictionary)
            guard result == errSecSuccess else { throw GitLabConnectionError.keychain(result) }
        } else if status == errSecItemNotFound {
            query[kSecValueData as String] = secret
            query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let result = ConnectorCredentialStore.add(query as CFDictionary, nil)
            guard result == errSecSuccess else { throw GitLabConnectionError.keychain(result) }
        } else { throw GitLabConnectionError.keychain(status) }
    }

    private static func readToken(host: String) async throws -> String {
        let data = try await ConnectorCredentialStore.shared.readAsync(service: service, account: host)
        guard let token = String(data: data, encoding: .utf8), !token.isEmpty else { throw ConnectorCredentialError.keychain(errSecDecode) }
        return token
    }

    private static func removeToken(host: String) throws {
        let status = ConnectorCredentialStore.delete(keychainQuery(host: host) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw GitLabConnectionError.keychain(status) }
    }
}

private final class RedirectBlocker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Never forward a personal access token to a redirect target.
        completionHandler(nil)
    }
}

private struct GitLabDiscussion: Decodable, Sendable { let notes: [GitLabDiscussionNote] }
private struct GitLabMRNote: Decodable, Sendable {
    let author: NoteAuthor
    let created_at: String
    let system: Bool
    struct NoteAuthor: Decodable, Sendable { let id: Int; let username: String?; let bot: Bool? }
}
private struct GitLabDiscussionNote: Decodable, Sendable {
    let author: NoteAuthor
    let created_at: String
    let system: Bool
    let resolvable: Bool?
    let resolved: Bool?
    struct NoteAuthor: Decodable, Sendable { let id: Int; let username: String?; let bot: Bool? }
}
