import Foundation

public struct GitHubCommentSignalCandidate: Decodable, Sendable {
    public let user: Author?
    public let created_at: String?
    public let updated_at: String?

    public struct Author: Decodable, Sendable {
        public let login: String
        public let type: String?
    }

    public var signal: GitHubRecentComment? {
        guard let author = user, let date = GitHubCommentSignalParser.date(updated_at ?? created_at) else { return nil }
        return GitHubRecentComment(author: author.login, isBot: author.type?.lowercased() == "bot", updatedAt: date)
    }
}

public struct GitHubRecentComment: Equatable, Sendable {
    public let author: String
    public let isBot: Bool
    public let updatedAt: Date

    public init(author: String, isBot: Bool, updatedAt: Date) {
        self.author = author
        self.isBot = isBot
        self.updatedAt = updatedAt
    }
}

public enum GitHubCommentSignalParser {
    public static func latest(_ values: [GitHubCommentSignalCandidate]) -> GitHubRecentComment? {
        values.compactMap(\.signal).max { $0.updatedAt < $1.updatedAt }
    }

    fileprivate static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let ordinary = ISO8601DateFormatter()
        return ordinary.date(from: value)
    }
}

public struct GitHubReviewSignalCandidate: Decodable, Sendable {
    public let user: GitHubCommentSignalCandidate.Author?
    public let state: String?
    public let submitted_at: String?

    public var signal: GitHubRecentReview? {
        guard let author = user,
              let rawState = state?.uppercased(), !rawState.isEmpty,
              let date = GitHubCommentSignalParser.date(submitted_at) else { return nil }
        return GitHubRecentReview(author: author.login, isBot: author.type?.lowercased() == "bot", state: rawState, submittedAt: date)
    }
}

public struct GitHubRecentReview: Equatable, Sendable {
    public let author: String
    public let isBot: Bool
    public let state: String
    public let submittedAt: Date

    public var isChangesRequested: Bool { state == "CHANGES_REQUESTED" }
    public var displayText: String {
        switch state {
        case "APPROVED": "Approved"
        case "CHANGES_REQUESTED": "Changes requested"
        case "COMMENTED": "Review submitted"
        case "DISMISSED": "Review dismissed"
        default: "Review state · \(state)"
        }
    }
}

public enum GitHubReviewSignalParser {
    public static func latest(_ values: [GitHubReviewSignalCandidate]) -> GitHubRecentReview? {
        values.compactMap(\.signal).max { $0.submittedAt < $1.submittedAt }
    }
}

public struct GitHubAuthoredPRActivity: Sendable {
    public let request: GitHubReviewRequest
    public let latestComment: GitHubRecentComment?
    public let latestReview: GitHubRecentReview?
    public let checkRuns: GitHubCheckRunsSnapshot?
    public let checksUnavailableReason: String?
    public let reviewListIsPartial: Bool
    public let unavailableReason: String?
    public let isPartial: Bool

    public init(request: GitHubReviewRequest, latestComment: GitHubRecentComment?, latestReview: GitHubRecentReview? = nil, checkRuns: GitHubCheckRunsSnapshot? = nil, checksUnavailableReason: String? = nil, reviewListIsPartial: Bool = false, unavailableReason: String?, isPartial: Bool) {
        self.request = request
        self.latestComment = latestComment
        self.latestReview = latestReview
        self.checkRuns = checkRuns
        self.checksUnavailableReason = checksUnavailableReason
        self.reviewListIsPartial = reviewListIsPartial
        self.unavailableReason = unavailableReason
        self.isPartial = isPartial
    }
}

public struct GitHubAuthoredPRActivityResult: Sendable {
    public let entries: [GitHubAuthoredPRActivity]
    public let isPartial: Bool
    public let unavailableReason: String?
}

public enum GitHubAuthoredPRTaskSuggester {
    public static func suggestion(for activity: GitHubAuthoredPRActivity) -> LocalTaskSuggestion? {
        suggestions(for: activity).first
    }

    /// Returns each independent authored-PR follow-up. A review requesting
    /// changes and a later external comment can both need separate attention.
    public static func suggestions(for activity: GitHubAuthoredPRActivity) -> [LocalTaskSuggestion] {
        var suggestions: [LocalTaskSuggestion] = []
        if let review = activity.latestReview, review.isChangesRequested, !activity.reviewListIsPartial,
           let repository = activity.request.repository,
           let evidenceURL = activity.request.trustedHTMLURL {
            let timestamp = ISO8601DateFormatter().string(from: review.submittedAt)
            suggestions.append(LocalTaskSuggestion(
                title: "Review requested changes on \(repository)#\(activity.request.number)",
                detail: "Latest review requested changes by @\(review.author) at \(review.submittedAt.formatted(date: .abbreviated, time: .shortened)). Open the PR to inspect the review; review text is not copied into Today.",
                sourceLabel: "GitHub",
                sourceKey: "github|\(repository.lowercased())|pr:\(activity.request.number)|review:changes-requested:\(timestamp)",
                evidenceURL: evidenceURL,
                priority: .urgent
            ))
        }
        if let comment = activity.latestComment,
           comment.author.caseInsensitiveCompare(activity.request.author.login) != .orderedSame,
           let repository = activity.request.repository,
           let evidenceURL = activity.request.trustedHTMLURL {
            let timestamp = ISO8601DateFormatter().string(from: comment.updatedAt)
            let kind = comment.isBot ? "bot comment" : "comment"
            suggestions.append(LocalTaskSuggestion(
                title: "Review GitHub comment on \(repository)#\(activity.request.number)",
                detail: "Latest \(kind) by @\(comment.author) at \(comment.updatedAt.formatted(date: .abbreviated, time: .shortened)). Open the PR to decide whether action is needed; comment text is not copied into Today.",
                sourceLabel: "GitHub",
                sourceKey: "github|\(repository.lowercased())|pr:\(activity.request.number)|comment:\(timestamp)",
                evidenceURL: evidenceURL,
                priority: .high
            ))
        }
        if let repository = activity.request.repository,
           let snapshot = activity.checkRuns {
            suggestions += GitHubChecksTaskSuggester.suggestions(
                repository: repository,
                pullRequestNumber: activity.request.number,
                snapshot: snapshot,
                evidenceURL: activity.request.trustedHTMLURL
            )
        }
        return suggestions
    }
}

public enum GitHubAuthoredPRActivityClient {
    public static func load(token: String, using session: URLSession = .shared, maxPullRequests: Int = 10, includeChecks: Bool = false) async -> GitHubAuthoredPRActivityResult {
        do {
            var search = URLComponents(string: "https://api.github.com/search/issues")!
            search.queryItems = [URLQueryItem(name: "q", value: "is:open is:pr author:@me"), URLQueryItem(name: "sort", value: "updated"), URLQueryItem(name: "order", value: "desc"), URLQueryItem(name: "per_page", value: "100")]
            guard let searchURL = search.url else { throw GitHubReviewClientError.invalidResponse }
            let (data, _) = try await get(searchURL, token: token, using: session)
            let page = try JSONDecoder().decode(GitHubReviewSearchPage.self, from: data)
            let requests = Array(page.items.prefix(min(max(maxPullRequests, 1), 10)))
            let isPartial = page.incompleteResults || page.totalCount > requests.count
            let entries = await withTaskGroup(of: GitHubAuthoredPRActivity.self, returning: [GitHubAuthoredPRActivity].self) { group in
                var next = 0
                func add(_ request: GitHubReviewRequest) {
                    group.addTask { await inspect(request, token: token, using: session, includeChecks: includeChecks) }
                }
                for request in requests.prefix(3) { add(request); next += 1 }
                var result: [GitHubAuthoredPRActivity] = []
                while let entry = await group.next() {
                    result.append(entry)
                    if next < requests.count { add(requests[next]); next += 1 }
                }
                return result.sorted { $0.request.updatedAt > $1.request.updatedAt }
            }
            return GitHubAuthoredPRActivityResult(entries: entries, isPartial: isPartial, unavailableReason: nil)
        } catch {
            return GitHubAuthoredPRActivityResult(entries: [], isPartial: false, unavailableReason: error.localizedDescription)
        }
    }

    private static func inspect(_ request: GitHubReviewRequest, token: String, using session: URLSession, includeChecks: Bool) async -> GitHubAuthoredPRActivity {
        guard let repository = request.repository, request.number > 0,
              repository.split(separator: "/").count == 2,
              repository.split(separator: "/").allSatisfy({ $0.range(of: #"^[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil && $0 != "." && $0 != ".." }) else {
            return GitHubAuthoredPRActivity(request: request, latestComment: nil, unavailableReason: "GitHub returned an unsafe repository reference.", isPartial: false)
        }
        let commentEndpoints = [
            "https://api.github.com/repos/\(repository)/issues/\(request.number)/comments?per_page=100&sort=updated&direction=desc",
            "https://api.github.com/repos/\(repository)/pulls/\(request.number)/comments?per_page=100&sort=updated&direction=desc"
        ]
        var signals: [GitHubRecentComment] = []
        var latestReview: GitHubRecentReview?
        var checks: GitHubCheckRunsSnapshot?
        var checksUnavailableReason: String?
        var errors: [String] = []
        var partial = false
        for endpoint in commentEndpoints {
            guard let url = URL(string: endpoint) else { errors.append("Invalid GitHub activity endpoint."); continue }
            do {
                let (data, _) = try await get(url, token: token, using: session)
                let comments = try JSONDecoder().decode([GitHubCommentSignalCandidate].self, from: data)
                if let latest = GitHubCommentSignalParser.latest(comments) { signals.append(latest) }
                partial = partial || comments.count == 100
            } catch { errors.append(error.localizedDescription) }
        }
        var reviewPage = 1
        var reviewPagesFetched = 0
        var reviewSignals: [GitHubReviewSignalCandidate] = []
        var reviewListIsPartial = false
        let reviewPath = "/repos/\(repository)/pulls/\(request.number)/reviews"
        reviewLoop: while reviewPagesFetched < 3 {
            var components = URLComponents(string: "https://api.github.com\(reviewPath)")
            components?.queryItems = [URLQueryItem(name: "per_page", value: "100"), URLQueryItem(name: "page", value: String(reviewPage))]
            guard let url = components?.url else { errors.append("Invalid GitHub review endpoint."); break }
            do {
                let (data, response) = try await get(url, token: token, using: session)
                let reviews = try JSONDecoder().decode([GitHubReviewSignalCandidate].self, from: data)
                reviewSignals.append(contentsOf: reviews)
                reviewPagesFetched += 1
                let linkHeader = response.value(forHTTPHeaderField: "Link")
                switch GitHubReviewPagination.linkDecision(currentPage: reviewPage, linkHeader: linkHeader, expectedPath: reviewPath) {
                case .next(let next):
                    if reviewPagesFetched == 3 { reviewListIsPartial = true; break reviewLoop }
                    reviewPage = next
                case .complete:
                    reviewListIsPartial = reviews.count == 100
                    break reviewLoop
                case .invalid:
                    reviewListIsPartial = true
                    break reviewLoop
                }
            } catch {
                errors.append(error.localizedDescription)
                reviewListIsPartial = reviewPagesFetched > 0
                break
            }
        }
        latestReview = GitHubReviewSignalParser.latest(reviewSignals)
        partial = partial || reviewListIsPartial
        if includeChecks {
            do {
                checks = try await loadCheckRuns(repository: repository, pullRequestNumber: request.number, token: token, using: session)
                partial = partial || (checks?.hasMore ?? false)
            } catch GitHubReviewClientError.forbidden {
                checksUnavailableReason = "Checks: read permission is missing or this repository is not accessible to the token."
                partial = true
            } catch {
                checksUnavailableReason = "Check status unavailable: \(error.localizedDescription)"
                partial = true
            }
        }
        return GitHubAuthoredPRActivity(request: request, latestComment: signals.max { $0.updatedAt < $1.updatedAt },
                                        latestReview: latestReview,
                                        checkRuns: checks,
                                        checksUnavailableReason: checksUnavailableReason,
                                        reviewListIsPartial: reviewListIsPartial,
                                        unavailableReason: errors.isEmpty ? nil : errors.joined(separator: " · "), isPartial: partial)
    }

    private struct PullRequestHead: Decodable {
        struct Head: Decodable { let sha: String }
        let head: Head
    }

    private static func loadCheckRuns(repository: String, pullRequestNumber: Int, token: String, using session: URLSession) async throws -> GitHubCheckRunsSnapshot {
        let pullPath = "/repos/\(repository)/pulls/\(pullRequestNumber)"
        guard let pullURL = URL(string: "https://api.github.com\(pullPath)") else { throw GitHubReviewClientError.invalidResponse }
        let (pullData, _) = try await get(pullURL, token: token, using: session)
        let pullRequest = try JSONDecoder().decode(PullRequestHead.self, from: pullData)
        guard pullRequest.head.sha.range(of: #"^[A-Fa-f0-9]{40,64}$"#, options: .regularExpression) != nil else {
            throw GitHubReviewClientError.invalidResponse
        }
        let checkPath = "/repos/\(repository)/commits/\(pullRequest.head.sha)/check-runs"
        var components = URLComponents(string: "https://api.github.com\(checkPath)")
        components?.queryItems = [URLQueryItem(name: "per_page", value: "100")]
        guard let checkURL = components?.url else { throw GitHubReviewClientError.invalidResponse }
        let (checkData, response) = try await get(checkURL, token: token, using: session)
        let page = try JSONDecoder().decode(GitHubCheckRunPage.self, from: checkData)
        let linkDecision = GitHubReviewPagination.linkDecision(
            currentPage: 1,
            linkHeader: response.value(forHTTPHeaderField: "Link"),
            expectedPath: checkPath,
            requiredQueryValues: ["per_page": "100"]
        )
        let hasMore: Bool
        switch linkDecision {
        case .complete: hasMore = page.check_runs.count == 100 || page.total_count > page.check_runs.count
        case .next: hasMore = true
        case .invalid: hasMore = true
        }
        return GitHubCheckRunParser.snapshot(page.check_runs, hasMore: hasMore)
    }

    private static func get(_ url: URL, token: String, using session: URLSession) async throws -> (Data, HTTPURLResponse) {
        try NetworkAccessPolicy.requireOnline()
        guard url.scheme == "https", url.host == "api.github.com" else { throw GitHubReviewClientError.invalidResponse }
        var request = URLRequest(url: url)
        ProviderRequestPolicy.disableCaching(for: &request)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("WorkHub local-first macOS app", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        let (data, response) = try await BoundedHTTPResponseReader.read(request, using: session, maximumBytes: 2 * 1_024 * 1_024, delegate: GitHubRedirectBlocker())
        switch response.statusCode {
        case 200..<300: return (data, response)
        case 401: throw GitHubReviewClientError.unauthorized
        case 403, 429:
            let headers = response.allHeaderFields.reduce(into: [String: String]()) { result, pair in
                if let key = pair.key as? String, let value = pair.value as? String { result[key] = value }
            }
            let hasRetryHeader = headers.keys.contains { $0.caseInsensitiveCompare("Retry-After") == .orderedSame }
            if let retryAt = GitHubRateLimit.retryDate(headers: headers),
               response.statusCode == 429 || hasRetryHeader || response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" {
                throw GitHubReviewClientError.rateLimited(retryAt)
            }
            if response.statusCode == 429 { throw GitHubReviewClientError.rateLimited(nil) }
            throw GitHubReviewClientError.forbidden("The token cannot read this GitHub activity endpoint.")
        case 300..<400: throw GitHubReviewClientError.insecureRedirect
        default: throw GitHubReviewClientError.http(response.statusCode)
        }
    }
}
