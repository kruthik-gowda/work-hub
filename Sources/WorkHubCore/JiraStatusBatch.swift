import Foundation

/// Bounded identity-checked reads. A failed issue remains absent, never Open.
/// The caller owns credentials/transport; this code never accepts source URLs.
public enum JiraStatusBatch {
    public static func read(site: JiraReadSite, accountID: String, keys: [String],
                            now: () -> Date = { .now }, validate: () throws -> Void,
                            request: (URLRequest) async throws -> Data) async throws -> [String: JiraIssueStatus] {
        func check() throws { try Task.checkCancellation(); try validate() }
        try check()
        let deadline = now().addingTimeInterval(25)
        let identity = try await request(site.request())
        try check()
        guard try JiraIssueStatus.accountID(identity) == accountID else { throw JiraReadError.changed }
        var issues: [String: JiraIssueStatus] = [:]
        for key in Array(Set(keys)).sorted().prefix(8) {
            try check()
            let remaining = deadline.timeIntervalSince(now())
            guard remaining > 0 else { break }
            do {
                var input = try site.request(key: key)
                input.timeoutInterval = min(8, remaining)
                let data = try await request(input)
                try check()
                issues[key] = try JiraIssueStatus.parse(data, key: key, checkedAt: now())
            } catch {
                try check()
                if error is CancellationError { throw error }
            }
        }
        return issues
    }
}
