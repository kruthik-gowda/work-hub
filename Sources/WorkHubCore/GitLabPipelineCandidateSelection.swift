import Foundation

public struct GitLabPipelineCandidate: Equatable, Sendable {
    public let mergeRequestID: Int
    public let pipelineID: Int
    public let updatedAt: Date

    public init(mergeRequestID: Int, pipelineID: Int, updatedAt: Date) {
        self.mergeRequestID = mergeRequestID
        self.pipelineID = pipelineID
        self.updatedAt = updatedAt
    }
}

public struct GitLabPipelineCandidateSelection: Equatable, Sendable {
    public let candidates: [GitLabPipelineCandidate]
    public let hasMore: Bool
}

public enum GitLabPipelineCandidateSelector {
    /// Selects the newest unique pipelines from assigned and authored MRs.
    /// An incomplete authored-MR list keeps the result explicitly partial,
    /// even when the returned candidate count is below the safety cap.
    public static func select(
        assigned: [GitLabPipelineCandidate],
        authored: [GitLabPipelineCandidate],
        authoredListIsIncomplete: Bool,
        limit: Int = 8
    ) -> GitLabPipelineCandidateSelection {
        let merged = (assigned + authored).sorted {
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.mergeRequestID < $1.mergeRequestID
        }
        var seenMRs = Set<Int>()
        var seenPipelines = Set<Int>()
        let unique = merged.filter {
            seenMRs.insert($0.mergeRequestID).inserted && seenPipelines.insert($0.pipelineID).inserted
        }
        let maximum = max(0, limit)
        return GitLabPipelineCandidateSelection(
            candidates: Array(unique.prefix(maximum)),
            hasMore: unique.count > maximum || authoredListIsIncomplete
        )
    }
}
