import Foundation

public struct GitHubCheckRunCandidate: Decodable, Sendable {
    public let status: String?
    public let conclusion: String?
    public let created_at: String?
    public let started_at: String?
}

public struct GitHubCheckRunPage: Decodable, Sendable {
    public let total_count: Int
    public let check_runs: [GitHubCheckRunCandidate]
}

public struct GitHubCheckRunsSnapshot: Equatable, Sendable {
    public let checkCount: Int
    public let failedCount: Int
    public let queuedCount: Int
    public let runningCount: Int
    public let longestQueuedSeconds: Int?
    public let longestRunningSeconds: Int?
    public let hasMore: Bool

    public func statusLine(now: Date = .now) -> String {
        var parts = ["\(checkCount) checks"]
        if failedCount > 0 { parts.append("\(failedCount) failed") }
        if let longestQueuedSeconds { parts.append("queued \(Self.duration(longestQueuedSeconds))") }
        if let longestRunningSeconds { parts.append("running \(Self.duration(longestRunningSeconds))") }
        if queuedCount > 0 && longestQueuedSeconds == nil { parts.append("\(queuedCount) queued") }
        if runningCount > 0 && longestRunningSeconds == nil { parts.append("\(runningCount) running") }
        if hasMore { parts.append("first 100 only · partial") }
        return parts.joined(separator: " · ")
    }

    private static func duration(_ seconds: Int) -> String {
        let value = max(0, seconds)
        let minutes = value / 60
        return minutes > 0 ? "\(minutes)m" : "\(value)s"
    }
}

public enum GitHubCheckRunParser {
    public static func snapshot(_ runs: [GitHubCheckRunCandidate], hasMore: Bool, now: Date = .now) -> GitHubCheckRunsSnapshot {
        var failed = 0
        var queued = 0
        var running = 0
        var longestQueued: Int?
        var longestRunning: Int?
        for run in runs {
            let status = run.status?.lowercased()
            let conclusion = run.conclusion?.lowercased()
            if status == "completed", ["failure", "timed_out", "action_required", "startup_failure"].contains(conclusion ?? "") {
                failed += 1
            } else if status == "queued" || status == "waiting" || status == "requested" {
                queued += 1
                longestQueued = max(longestQueued ?? 0, elapsed(run.created_at, now: now) ?? 0)
            } else if status == "in_progress" {
                running += 1
                longestRunning = max(longestRunning ?? 0, elapsed(run.started_at ?? run.created_at, now: now) ?? 0)
            }
        }
        return GitHubCheckRunsSnapshot(
            checkCount: runs.count,
            failedCount: failed,
            queuedCount: queued,
            runningCount: running,
            longestQueuedSeconds: longestQueued,
            longestRunningSeconds: longestRunning,
            hasMore: hasMore
        )
    }

    private static func elapsed(_ raw: String?, now: Date) -> Int? {
        guard let raw, let date = ISO8601DateFormatter().date(from: raw) else { return nil }
        return max(0, Int(now.timeIntervalSince(date)))
    }
}

public enum GitHubChecksTaskSuggester {
    public static func suggestions(
        repository: String,
        pullRequestNumber: Int,
        snapshot: GitHubCheckRunsSnapshot,
        evidenceURL: URL?,
        queuedAttentionAfter: Int = 300,
        runningAttentionAfter: Int = 900
    ) -> [LocalTaskSuggestion] {
        guard let evidenceURL,
              ProviderURLPolicy.isSameOriginHTTPS(evidenceURL, as: URL(string: "https://github.com")!),
              pullRequestNumber > 0 else { return [] }
        let repo = repository.lowercased()
        var result: [LocalTaskSuggestion] = []
        if snapshot.failedCount > 0 {
            result.append(LocalTaskSuggestion(
                title: "Inspect failed checks on \(repository)#\(pullRequestNumber)",
                detail: "\(snapshot.failedCount) GitHub check(s) failed. Open the PR to inspect workflow results; check output is not copied into Today.",
                sourceLabel: "GitHub",
                sourceKey: "github|\(repo)|pr:\(pullRequestNumber)|checks:failed",
                evidenceURL: evidenceURL,
                priority: .urgent
            ))
        }
        if let queued = snapshot.longestQueuedSeconds, queued >= queuedAttentionAfter {
            result.append(LocalTaskSuggestion(
                title: "Check queued GitHub workflow on \(repository)#\(pullRequestNumber)",
                detail: "A GitHub check has been queued for at least \(queuedAttentionAfter / 60) minute(s). Check its current state on the PR. Check output is not copied into Today.",
                sourceLabel: "GitHub",
                sourceKey: "github|\(repo)|pr:\(pullRequestNumber)|checks:queued",
                evidenceURL: evidenceURL,
                priority: .high
            ))
        }
        if let running = snapshot.longestRunningSeconds, running >= runningAttentionAfter {
            result.append(LocalTaskSuggestion(
                title: "Check long-running GitHub workflow on \(repository)#\(pullRequestNumber)",
                detail: "A GitHub check has been running for at least \(runningAttentionAfter / 60) minute(s). Check its current state on the PR. Check output is not copied into Today.",
                sourceLabel: "GitHub",
                sourceKey: "github|\(repo)|pr:\(pullRequestNumber)|checks:running",
                evidenceURL: evidenceURL,
                priority: .high
            ))
        }
        return result
    }
}
