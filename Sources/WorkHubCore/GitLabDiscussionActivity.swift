import Foundation

public struct GitLabDiscussionNoteSignal: Sendable {
    public let authorID: Int
    public let username: String?
    public let isBot: Bool
    public let createdAt: String
    public let isSystem: Bool
    public let resolvable: Bool
    public let resolved: Bool

    public init(authorID: Int, username: String?, isBot: Bool, createdAt: String, isSystem: Bool, resolvable: Bool, resolved: Bool) {
        self.authorID = authorID
        self.username = username
        self.isBot = isBot
        self.createdAt = createdAt
        self.isSystem = isSystem
        self.resolvable = resolvable
        self.resolved = resolved
    }
}

public enum GitLabDiscussionActivitySignal: Equatable, Sendable {
    case authorReplied(needsYourReply: Bool)
    case newComment(username: String?, isBot: Bool)
    case quiet
}

public enum GitLabDiscussionActivityParser {
    /// Returns the newest non-system comment in a thread where the signed-in reviewer has commented.
    /// Comment bodies are deliberately absent from this model.
    public static func latestSignal(
        threads: [[GitLabDiscussionNoteSignal]],
        signedInUserID: Int,
        mergeRequestAuthorID: Int
    ) -> GitLabDiscussionActivitySignal {
        let candidates = threads.compactMap { thread -> (GitLabDiscussionNoteSignal, Date)? in
            let notes = thread.filter { !$0.isSystem }.compactMap { note -> (GitLabDiscussionNoteSignal, Date)? in
                guard let date = parse(note.createdAt) else { return nil }
                return (note, date)
            }.sorted { $0.1 < $1.1 }
            guard let latest = notes.last,
                  notes.dropLast().contains(where: { $0.0.authorID == signedInUserID }) else { return nil }
            return latest
        }
        guard let latest = candidates.max(by: { $0.1 < $1.1 })?.0 else { return .quiet }
        guard latest.authorID != signedInUserID else { return .quiet }
        if latest.authorID == mergeRequestAuthorID {
            return .authorReplied(needsYourReply: latest.resolvable && !latest.resolved)
        }
        return .newComment(username: latest.username, isBot: latest.isBot)
    }

    private static func parse(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let regular = ISO8601DateFormatter()
        return regular.date(from: value)
    }
}
