import Foundation

public struct GitLabCommentCandidate: Sendable {
    public let authorID: Int
    public let username: String?
    public let isBot: Bool
    public let createdAt: String
    public let isSystem: Bool

    public init(authorID: Int, username: String?, isBot: Bool, createdAt: String, isSystem: Bool) {
        self.authorID = authorID
        self.username = username
        self.isBot = isBot
        self.createdAt = createdAt
        self.isSystem = isSystem
    }
}

public struct GitLabRecentComment: Equatable, Sendable {
    public let username: String?
    public let isBot: Bool
    public let isFromSignedInUser: Bool
    public let createdAt: Date
}

public enum GitLabAuthoredMRActivityParser {
    /// Extracts only the newest non-system comment's author and timestamp. Comment text is never returned.
    public static func latestComment(_ candidates: [GitLabCommentCandidate], signedInUserID: Int) -> GitLabRecentComment? {
        candidates.compactMap { candidate -> (GitLabCommentCandidate, Date)? in
            guard !candidate.isSystem, let date = parse(candidate.createdAt) else { return nil }
            return (candidate, date)
        }
        .max { $0.1 < $1.1 }
        .map { candidate, date in
            GitLabRecentComment(
                username: candidate.username,
                isBot: candidate.isBot,
                isFromSignedInUser: candidate.authorID == signedInUserID,
                createdAt: date
            )
        }
    }

    private static func parse(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let regular = ISO8601DateFormatter()
        return regular.date(from: value)
    }
}

public enum GitLabAuthoredMRTaskSuggester {
    /// Creates a metadata-only follow-up for a new external comment. The
    /// comment body is never accepted by this API or copied into the task.
    public static func commentSuggestion(
        baseURL: URL,
        mergeRequestID: Int,
        reference: String,
        comment: GitLabRecentComment,
        mergeRequestURL: URL?
    ) -> LocalTaskSuggestion? {
        guard !comment.isFromSignedInUser,
              let mergeRequestURL,
              ProviderURLPolicy.isSameOriginHTTPS(mergeRequestURL, as: baseURL) else { return nil }
        let commenter = comment.username.map { "@\($0)" } ?? (comment.isBot ? "a bot" : "another user")
        return LocalTaskSuggestion(
            title: "Review latest comment on \(reference)",
            detail: "The latest comment is from \(commenter) at \(comment.createdAt.formatted(date: .abbreviated, time: .shortened)). Open the MR to decide whether action is needed; comment text is not copied into Today.",
            sourceLabel: "GitLab",
            sourceKey: "gitlab|\(baseURL.host ?? "gitlab")|authored-mr:\(mergeRequestID)|comment:\(comment.createdAt.timeIntervalSince1970)",
            evidenceURL: mergeRequestURL,
            priority: .high,
            signalAt: comment.createdAt
        )
    }
}
