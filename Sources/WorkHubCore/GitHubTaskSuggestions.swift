import Foundation

public struct GitHubReviewTaskSignal: Sendable {
    public let repository: String
    public let number: Int
    public let title: String
    public let author: String
    public let updatedAt: String
    public let evidenceURL: URL?

    public init(repository: String, number: Int, title: String, author: String, updatedAt: String, evidenceURL: URL?) {
        self.repository = repository
        self.number = number
        self.title = title
        self.author = author
        self.updatedAt = updatedAt
        self.evidenceURL = evidenceURL
    }
}

public enum GitHubTaskSuggester {
    public static func suggestion(for signal: GitHubReviewTaskSignal) -> LocalTaskSuggestion? {
        guard signal.number > 0, !signal.repository.isEmpty,
              let evidenceURL = signal.evidenceURL,
              evidenceURL.scheme == "https", evidenceURL.host == "github.com",
              evidenceURL.user == nil, evidenceURL.password == nil else { return nil }
        return LocalTaskSuggestion(
            title: "Review \(signal.repository)#\(signal.number)",
            detail: "GitHub requested your review of “\(signal.title)” by @\(signal.author).",
            sourceLabel: "GitHub",
            sourceKey: "github|\(signal.repository.lowercased())|pr:\(signal.number)|updated:\(signal.updatedAt)",
            evidenceURL: evidenceURL,
            priority: .high
        )
    }
}
