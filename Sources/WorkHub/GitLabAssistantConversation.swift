import Foundation
import WorkHubCore

/// Only loaded MRs on the configured origin are offered. Selection identifiers
/// are app-owned, and refresh/reconnect changes expire an in-flight question.
struct GitLabAssistantConversationChoice: Equatable, Sendable {
    let target: GitLabConversationTarget
    let title: String
    let reference: String
    let connectionRevision: UInt64
    var identifier: String { String(target.id) }

    static func choices(queue: GitLabReviewQueue, root: URL) -> [Self] {
        var seen = Set<Int>()
        return (queue.mergeRequests+queue.authoredQueue.mergeRequests).compactMap { item in
            guard !seen.contains(item.id), let url = URL(string: item.web_url) else { return nil }
            let target = GitLabConversationTarget(id: item.id, projectID: item.project_id, iid: item.iid, url: url, expectedHead: item.sha)
            guard (try? target.validate(root: root)) != nil else { return nil }
            seen.insert(item.id)
            return Self(target: target, title: item.title, reference: item.references?.full ?? "!\(item.iid)", connectionRevision: queue.connectionRevision)
        }
    }
}
