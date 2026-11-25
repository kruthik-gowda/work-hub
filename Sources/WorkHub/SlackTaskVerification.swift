import Foundation
import WorkHubCore

@MainActor
final class SlackTaskVerification {
    let result: SlackReadResult
    let lease: ConnectionReadLease
    let jiraScope: String
    let duty: () -> SlackTaskEligibility.Duty?
    private(set) var report: SlackTaskEligibility.Report?
    private(set) var note = ""
    init(result: SlackReadResult, lease: ConnectionReadLease, duty: @escaping () -> SlackTaskEligibility.Duty?) {
        self.result = result; self.lease = lease; self.duty = duty; jiraScope = JiraConnection.scope
    }
    func refresh() async throws -> SlackTaskEligibility.Report {
        try validateScope()
        let keys = SlackTaskEligibility.referencedKeys(result.context.messages, siteOrigin: JiraConnection.account?.site.origin)
        let checks = try await ProviderReadScope.$leases.withValue(ProviderReadScope.leases+[lease]) {
            try await JiraConnection.checks(keys: keys, expectedScope: jiraScope)
        }
        try validateScope()
        let checked = SlackTaskEligibility.assess(messages: result.context.messages, issues: checks.issues, jiraAccountID: checks.accountID, duty: duty(), siteOrigin: JiraConnection.account?.site.origin)
        report = checked; note = checks.note; return checked
    }
    func validateScope() throws {
        try Task.checkCancellation()
        guard lease.isCurrent, JiraConnection.scope == jiraScope, SlackConnector.workbenchReadScope(result.query.feed) == result.scopeID,
              SlackReadSession(result: result).isCurrent(scopeID: result.scopeID, window: result.query.window) else { throw SlackTaskDiscovery.Failure.stale }
    }
}
