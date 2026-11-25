import Foundation

public struct GitLabPaginationStep: Equatable, Sendable {
    public let nextPage: Int?
    public let hasMetadata: Bool
    public let isValid: Bool
}

/// Reads only the page number from GitLab's pagination headers. Callers should
/// construct the next request from their already-validated API path, never by
/// following a server-provided URL that could change the credential destination.
public enum GitLabPagination {
    public static func step(
        currentPage: Int,
        nextPageHeader: String?,
        linkHeader: String?
    ) -> GitLabPaginationStep {
        guard currentPage > 0, currentPage < Int.max else {
            return GitLabPaginationStep(
                nextPage: nil,
                hasMetadata: nextPageHeader != nil || linkHeader != nil,
                isValid: false
            )
        }
        var headerPage: Int?
        if let nextPageHeader {
            let value = nextPageHeader.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                guard let page = Int(value), page == currentPage + 1 else {
                    return GitLabPaginationStep(nextPage: nil, hasMetadata: true, isValid: false)
                }
                headerPage = page
            }
        }

        guard let linkHeader else {
            return GitLabPaginationStep(nextPage: headerPage, hasMetadata: nextPageHeader != nil, isValid: true)
        }
        let linkStep = linkStep(currentPage: currentPage, linkHeader: linkHeader)
        guard linkStep.isValid else { return linkStep }
        if nextPageHeader != nil {
            guard linkStep.nextPage == headerPage else {
                return GitLabPaginationStep(nextPage: nil, hasMetadata: true, isValid: false)
            }
            return GitLabPaginationStep(nextPage: headerPage, hasMetadata: true, isValid: true)
        }
        return linkStep
    }

    private static func linkStep(currentPage: Int, linkHeader: String) -> GitLabPaginationStep {
        guard let links = splitLinks(linkHeader), links.allSatisfy(validLinkEntry) else {
            return GitLabPaginationStep(nextPage: nil, hasMetadata: true, isValid: false)
        }
        let nextLinks = links.filter { link in
            relation(in: link)?.split(whereSeparator: \.isWhitespace).contains("next") == true
        }
        guard nextLinks.count <= 1 else {
            return GitLabPaginationStep(nextPage: nil, hasMetadata: true, isValid: false)
        }
        if let nextLink = nextLinks.first {
            guard let open = nextLink.firstIndex(of: "<"), let close = nextLink[open...].firstIndex(of: ">") else {
                return GitLabPaginationStep(nextPage: nil, hasMetadata: true, isValid: false)
            }
            let urlText = String(nextLink[nextLink.index(after: open)..<close])
            let components = URLComponents(string: urlText)
            let pageValues = components?.queryItems?.filter { $0.name == "page" } ?? []
            guard pageValues.count == 1,
                  let page = pageValues.first?.value.flatMap(Int.init), page == currentPage + 1 else {
                return GitLabPaginationStep(nextPage: nil, hasMetadata: true, isValid: false)
            }
            return GitLabPaginationStep(nextPage: page, hasMetadata: true, isValid: true)
        }
        return GitLabPaginationStep(nextPage: nil, hasMetadata: true, isValid: true)
    }

    private static func splitLinks(_ header: String) -> [String]? {
        // An absent Link header can be a normal final-page response. An
        // explicitly empty header is malformed metadata and must not be
        // interpreted as proof that the current page is complete.
        guard !header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var links: [String] = []
        var current = ""
        var insideURI = false
        var insideQuotes = false
        var escaped = false
        for character in header {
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
            if character == "\"", !insideURI { insideQuotes.toggle() }
            if character == "<", !insideQuotes { insideURI = true }
            if character == ">", !insideQuotes { insideURI = false }
            if character == ",", !insideURI, !insideQuotes {
                let link = current.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !link.isEmpty else { return nil }
                links.append(link)
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            links.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
        } else if !links.isEmpty {
            return nil
        }
        guard !insideURI, !insideQuotes, !escaped else { return nil }
        return links
    }

    private static func validLinkEntry(_ link: String) -> Bool {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let open = trimmed.firstIndex(of: "<"),
              trimmed[..<open].allSatisfy(\.isWhitespace),
              let close = trimmed[open...].firstIndex(of: ">"),
              close > trimmed.index(after: open) else { return false }
        let suffix = trimmed[trimmed.index(after: close)...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !suffix.isEmpty else { return true }
        guard let parameters = linkParameters(in: suffix) else { return false }
        return parameters.allSatisfy(validLinkParameter) &&
            parameters.filter { parameterName($0) == "rel" }.count <= 1
    }

    private static func linkParameters(in suffix: String) -> [String]? {
        guard suffix.hasPrefix(";") else { return nil }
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
        parameter.split(separator: "=", maxSplits: 1).first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private static func validLinkParameter(_ parameter: String) -> Bool {
        let pair = parameter.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard pair.count == 2,
              !pair[0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !pair[1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return true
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
}

public struct GitLabDiscussionPageDecision: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        case next(Int)
        case complete
        case unavailable(String)
    }

    public let outcome: Outcome
}

/// Applies GitLab's validated pagination headers to a bounded discussion scan.
/// A full page without headers is ambiguous and must not be reported complete.
public enum GitLabDiscussionPagination {
    public static func decision(
        currentPage: Int,
        itemCount: Int,
        perPage: Int = 100,
        maxPages: Int = 5,
        nextPageHeader: String?,
        linkHeader: String?
    ) -> GitLabDiscussionPageDecision {
        let step = GitLabPagination.step(currentPage: currentPage, nextPageHeader: nextPageHeader, linkHeader: linkHeader)
        guard step.isValid else {
            return GitLabDiscussionPageDecision(outcome: .unavailable("discussion pagination metadata was invalid"))
        }
        if let nextPage = step.nextPage {
            guard currentPage < maxPages else {
                return GitLabDiscussionPageDecision(outcome: .unavailable("discussion scan reached its \(maxPages)-page limit"))
            }
            return GitLabDiscussionPageDecision(outcome: .next(nextPage))
        }
        if step.hasMetadata || itemCount < perPage {
            return GitLabDiscussionPageDecision(outcome: .complete)
        }
        return GitLabDiscussionPageDecision(outcome: .unavailable("discussion pagination metadata was missing after a full page"))
    }
}

/// Parses the standard Retry-After response header without relying on any
/// provider-supplied URL. Values may be a delay in seconds or an HTTP date.
public enum HTTPRetryAfter {
    public static func retryDate(headers: [String: String], now: Date = .now) -> Date? {
        guard let raw = headers.first(where: { $0.key.caseInsensitiveCompare("Retry-After") == .orderedSame })?.value
            .trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let seconds = TimeInterval(raw), seconds >= 0 {
            return now.addingTimeInterval(seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        return formatter.date(from: raw)
    }
}
