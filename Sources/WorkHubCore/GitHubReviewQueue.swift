import Foundation

public struct GitHubReviewRequest: Decodable, Equatable, Sendable {
    public let number: Int
    public let title: String
    public let htmlURL: String
    public let updatedAt: String
    public let repositoryURL: String
    public let author: Author

    public struct Author: Decodable, Equatable, Sendable { public let login: String }

    enum CodingKeys: String, CodingKey {
        case number, title, author = "user"
        case htmlURL = "html_url"
        case updatedAt = "updated_at"
        case repositoryURL = "repository_url"
    }

    public var repository: String? {
        guard let url = URL(string: repositoryURL), url.scheme == "https", url.host == "api.github.com",
              url.pathComponents.count == 4, url.pathComponents[1] == "repos" else { return nil }
        return "\(url.pathComponents[2])/\(url.pathComponents[3])"
    }

    public var trustedHTMLURL: URL? {
        guard let url = URL(string: htmlURL), url.scheme == "https", url.host == "github.com", url.user == nil, url.password == nil else { return nil }
        return url
    }
}

public struct GitHubReviewSearchPage: Decodable, Sendable {
    public let totalCount: Int
    public let incompleteResults: Bool
    public let items: [GitHubReviewRequest]
    enum CodingKeys: String, CodingKey { case items; case totalCount = "total_count"; case incompleteResults = "incomplete_results" }
}

public enum GitHubReviewPagination: Equatable, Sendable {
    case complete(pages: Int)
    case partial(reason: String)

    public enum LinkDecision: Equatable, Sendable {
        case next(Int)
        case complete
        case invalid
    }

    public static func linkDecision(
        currentPage: Int,
        linkHeader: String?,
        expectedPath: String = "/search/issues",
        requiredQueryValues: [String: String] = ["per_page": "100"]
    ) -> LinkDecision {
        guard let linkHeader else { return .complete }
        guard let links = splitLinks(linkHeader), links.allSatisfy(validLinkEntry) else { return .invalid }
        let nextLinks = links.filter { relation(in: $0)?.split(whereSeparator: \.isWhitespace).contains("next") == true }
        guard nextLinks.count <= 1 else { return .invalid }
        guard let nextLink = nextLinks.first else { return .complete }
        guard let open = nextLink.firstIndex(of: "<"), let close = nextLink[open...].firstIndex(of: ">"),
              let url = URL(string: String(nextLink[nextLink.index(after: open)..<close])),
              url.scheme == "https", url.host == "api.github.com", url.user == nil, url.password == nil,
              url.port == nil, url.fragment == nil, url.path == expectedPath,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return .invalid }
        let queryItems = components.queryItems ?? []
        let expectedNames = Set(requiredQueryValues.keys).union(["page"])
        guard Set(queryItems.map(\.name)) == expectedNames,
              queryItems.count == expectedNames.count,
              let pageItem = queryItems.first(where: { $0.name == "page" }),
              let page = pageItem.value.flatMap(Int.init), page == currentPage + 1,
              requiredQueryValues.allSatisfy({ name, value in
                  queryItems.first(where: { $0.name == name })?.value == value
              }) else { return .invalid }
        return .next(page)
    }

    public static func nextPage(
        currentPage: Int,
        linkHeader: String?,
        expectedPath: String = "/search/issues",
        requiredQueryValues: [String: String] = ["per_page": "100"]
    ) -> Int? {
        guard case .next(let page) = linkDecision(currentPage: currentPage, linkHeader: linkHeader, expectedPath: expectedPath, requiredQueryValues: requiredQueryValues) else { return nil }
        return page
    }

    private static func splitLinks(_ header: String) -> [String]? {
        if header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        var parts: [String] = []
        var current = ""
        var insideURI = false
        var insideQuotes = false
        var escaped = false
        for character in header {
            if escaped { current.append(character); escaped = false; continue }
            if character == "\\", insideQuotes { current.append(character); escaped = true; continue }
            if character == "\"", !insideURI { insideQuotes.toggle() }
            if character == "<", !insideQuotes { if insideURI { return nil }; insideURI = true }
            if character == ">", !insideQuotes { if !insideURI { return nil }; insideURI = false }
            if character == ",", !insideURI, !insideQuotes {
                let part = current.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !part.isEmpty else { return nil }
                parts.append(part)
                current = ""
            } else { current.append(character) }
        }
        guard !insideURI, !insideQuotes, !escaped else { return nil }
        let last = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !last.isEmpty else { return nil }
        parts.append(last)
        return parts
    }

    private static func validLinkEntry(_ raw: String) -> Bool {
        guard let open = raw.firstIndex(of: "<"), raw[..<open].allSatisfy(\.isWhitespace),
              let close = raw[open...].firstIndex(of: ">"), close > raw.index(after: open) else { return false }
        let suffix = raw[raw.index(after: close)...].trimmingCharacters(in: .whitespacesAndNewlines)
        if suffix.isEmpty { return true }
        guard suffix.hasPrefix(";"), !suffix.contains("<"), !suffix.contains(">"),
              let parameters = linkParameters(in: suffix) else { return false }
        return parameters.allSatisfy(validLinkParameter) &&
            parameters.filter { parameterName($0) == "rel" }.count <= 1
    }

    private static func relation(in link: String) -> String? {
        guard let close = link.firstIndex(of: ">") else { return nil }
        let suffix = String(link[link.index(after: close)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let attributes = linkParameters(in: suffix) else { return nil }
        for attribute in attributes {
            let pair = attribute.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2, parameterName(attribute) == "rel" else { continue }
            return pair[1].trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                .lowercased()
        }
        return nil
    }

    private static func linkParameters(in suffix: String) -> [String]? {
        guard suffix.isEmpty || suffix.hasPrefix(";") else { return nil }
        if suffix.isEmpty { return [] }
        var parameters: [String] = []
        var current = ""
        var insideQuotes = false
        var escaped = false
        for character in suffix.dropFirst() {
            if escaped {
                current.append(character)
                escaped = false
                continue
            }
            if character == "\\", insideQuotes {
                current.append(character)
                escaped = true
                continue
            }
            if character == "\"" { insideQuotes.toggle() }
            if character == ";", !insideQuotes {
                guard !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                parameters.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        guard !insideQuotes, !escaped,
              !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        parameters.append(current)
        return parameters
    }

    private static func parameterName(_ parameter: String) -> String? {
        guard parameter.split(separator: "=", maxSplits: 1).count == 2 else { return nil }
        return parameter.split(separator: "=", maxSplits: 1).first?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func validLinkParameter(_ parameter: String) -> Bool {
        let pair = parameter.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard pair.count == 2,
              !pair[0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !pair[1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return true
    }
}

public enum GitHubReviewClientError: LocalizedError {
    case invalidToken
    case invalidResponse
    case unauthorized
    case forbidden(String?)
    case rateLimited(Date?)
    case http(Int)
    case insecureRedirect

    public var errorDescription: String? {
        switch self {
        case .invalidToken: "Enter a GitHub token."
        case .invalidResponse: "GitHub returned a response Work Hub could not read."
        case .unauthorized: "GitHub rejected this token. Check that it is active."
        case .forbidden(let detail): detail.map { "GitHub denied access: \($0)" } ?? "GitHub denied access. Confirm the token has Pull requests read permission for the repositories you expect."
        case .rateLimited(let reset): reset.map { "GitHub rate limited this request. Try again after \($0.formatted(date: .omitted, time: .shortened))." } ?? "GitHub rate limited this request. Wait before refreshing."
        case .http(let status): "GitHub returned HTTP \(status)."
        case .insecureRedirect: "GitHub redirected the request. Work Hub blocked it to protect the token."
        }
    }
}

public enum GitHubRateLimit {
    public static func retryDate(headers: [String: String], now: Date = .now) -> Date? {
        if let retryAfter = HTTPRetryAfter.retryDate(headers: headers, now: now) { return retryAfter }
        guard let raw = headers.first(where: { $0.key.caseInsensitiveCompare("X-RateLimit-Reset") == .orderedSame })?.value,
              let timestamp = TimeInterval(raw), timestamp.isFinite, timestamp >= 0 else { return nil }
        return Date(timeIntervalSince1970: timestamp)
    }
}

public struct GitHubReviewQueue: Sendable {
    public var connectionRevision: UInt64? = nil
    public let items: [GitHubReviewRequest]
    public let pagination: GitHubReviewPagination
    public let hasIncompleteSearch: Bool
    public let authoredPRActivity: GitHubAuthoredPRActivityResult
}

public enum GitHubReviewClient {
    /// GitHub's `review-requested:[USERNAME]` qualifier includes direct
    /// requests and requests made to teams the user belongs to. Keep this
    /// exact query shared with pagination validation so later pages cannot
    /// silently switch coverage. See GitHub's search qualifier documentation.
    public static let reviewRequestQuery = "is:open is:pr review-requested:@me"

    public static func load(token: String, using session: URLSession = .shared, maxPages: Int = 5, includeChecks: Bool = false) async throws -> GitHubReviewQueue {
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw GitHubReviewClientError.invalidToken }
        let pageLimit = min(max(maxPages, 1), 5)
        var page = 1
        var pages = 0
        var items: [GitHubReviewRequest] = []
        var seen = Set<String>()
        var incomplete = false
        var status: GitHubReviewPagination = .complete(pages: 0)

        paginationLoop: while pages < pageLimit {
            let result: GitHubReviewSearchPage
            let response: HTTPURLResponse
            do {
                (result, response) = try await fetchPage(page: page, token: token, using: session)
            } catch {
                if pages == 0 { throw error }
                status = .partial(reason: "GitHub page \(page) could not be loaded: \(error.localizedDescription)")
                break
            }
            incomplete = incomplete || result.incompleteResults
            for item in result.items {
                let key = "\(item.repositoryURL)#\(item.number)"
                if seen.insert(key).inserted { items.append(item) }
            }
            pages += 1
            switch GitHubReviewPagination.linkDecision(
                currentPage: page,
                linkHeader: response.value(forHTTPHeaderField: "Link"),
                requiredQueryValues: ["q": reviewRequestQuery, "per_page": "100"]
            ) {
            case .complete:
                if result.totalCount > pages * 100 {
                    status = .partial(reason: "GitHub search pagination metadata is missing; additional results may exist.")
                } else {
                    status = .complete(pages: pages)
                }
                break paginationLoop
            case .invalid:
                status = .partial(reason: "GitHub returned invalid or ambiguous pagination metadata; additional results may exist.")
                break paginationLoop
            case .next(let next):
                if pages == pageLimit {
                    status = .partial(reason: "Showing a partial queue: stopped at the \(pageLimit)-page safety limit.")
                    break paginationLoop
                }
                page = next
            }
        }
        if incomplete, case .complete = status {
            status = .partial(reason: "GitHub marked the search results incomplete; the queue may omit review requests.")
        }
        let authoredActivity = await GitHubAuthoredPRActivityClient.load(token: token, using: session, maxPullRequests: 10, includeChecks: includeChecks)
        return GitHubReviewQueue(items: items, pagination: status, hasIncompleteSearch: incomplete, authoredPRActivity: authoredActivity)
    }

    private static func fetchPage(page: Int, token: String, using session: URLSession) async throws -> (GitHubReviewSearchPage, HTTPURLResponse) {
        try NetworkAccessPolicy.requireOnline()
        var components = URLComponents(string: "https://api.github.com/search/issues")!
        components.queryItems = [
            URLQueryItem(name: "q", value: reviewRequestQuery),
            URLQueryItem(name: "per_page", value: "100"),
            URLQueryItem(name: "page", value: String(page))
        ]
        guard let url = components.url else { throw GitHubReviewClientError.invalidResponse }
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
        case 200..<300: break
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
            throw GitHubReviewClientError.forbidden(nil)
        case 300..<400: throw GitHubReviewClientError.insecureRedirect
        case 404: throw GitHubReviewClientError.forbidden("The endpoint was not found or the token cannot access the requested resource. Check repository access.")
        default: throw GitHubReviewClientError.http(response.statusCode)
        }
        return (try JSONDecoder().decode(GitHubReviewSearchPage.self, from: data), response)
    }
}

final class GitHubRedirectBlocker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
