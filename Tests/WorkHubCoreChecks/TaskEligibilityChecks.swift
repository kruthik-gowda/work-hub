import Foundation
import WorkHubCore

private struct EligibilityFailure: Error { let detail: String }
private func eligibleExpect(_ condition: @autoclosure () throws -> Bool, _ detail: String) throws { guard try condition() else { throw EligibilityFailure(detail: detail) } }
private func source(_ text: String, bot: Bool? = false, author: String? = "U2", ref: String = "[S1]") -> SlackContextMessage {
    .init(teamID: "T1", accountUserID: "U1", channelID: "C1", label: "synthetic", timestamp: String(Int(Date().timeIntervalSince1970)-1)+".000001", root: nil, excerpt: text, directMessage: false, reference: ref, authorID: author, isBot: bot)
}
extension WorkHubCoreChecks {
    static func testSlackChatTaskGate() throws {
        let raw = #"{"answer":"Consider this action [S1]","category":"task","citations":["[S1]"],"actions":[{"type":"add_today_task","title":"Inspect source request","detail":"Read the original source","priority":"normal","category":"task"}]}"#
        let reply = try LocalWorkAssistantChat.parseReply(raw, existingTodayTaskIDs: [], allowedSourceReferences: ["[S1]"])
        try eligibleExpect(reply.actions.count == 1, "Fixture creates a model task proposal before the host gate")
        for refs: Set<String> in [["[S1]"], ["[D2]"]] {
            let held = LocalWorkAssistantChat.holdingUnverifiedSlackTasks(reply, selectedReferences: refs)
            try eligibleExpect(held.actions.isEmpty && held.sourceNotice?.contains("current Jira status") == true && held.answer != reply.answer, "Conversational Slack cannot bypass checked discovery via task wording or a model task action")
        }
        try eligibleExpect(LocalWorkAssistantChat.holdingUnverifiedSlackTasks(reply, selectedReferences: ["[G1]"]).actions.count == 1, "Non-Slack conversation behavior is unchanged")
        let prose = try LocalWorkAssistantChat.parseReply(raw.replacingOccurrences(of: #""actions":[{"type":"add_today_task","title":"Inspect source request","detail":"Read the original source","priority":"normal","category":"task"}]"#, with: #""actions":[]"#), existingTodayTaskIDs: [], allowedSourceReferences: ["[S1]"])
        try eligibleExpect(LocalWorkAssistantChat.holdingUnverifiedSlackTasks(prose, selectedReferences: ["[S1]"]).answer != prose.answer, "Slack-cited task recommendations cannot bypass the gate as prose")
    }
    static func testJiraStatusBatch() async throws {
        let site = try JiraReadSite(origin: "https://example.atlassian.net", cloudID: "00000000-0000-0000-0000-000000000001")
        let identity = Data(#"{"accountId":"me","active":true}"#.utf8)
        var calls: [String] = []
        let values = try await JiraStatusBatch.read(site: site, accountID: "me", keys: (1...12).map { "OPS-"+String($0) }, validate: {}, request: { input in
            calls.append(input.url!.lastPathComponent)
            if input.url!.lastPathComponent == "myself" { return identity }
            if input.url!.lastPathComponent == "OPS-1" { throw JiraReadError.http(403) }
            if input.url!.lastPathComponent == "OPS-10" { throw JiraReadError.http(429) }
            return try JSONSerialization.data(withJSONObject: ["key": input.url!.lastPathComponent, "fields": ["status": ["statusCategory": ["key": "done"]], "assignee": NSNull()]])
        })
        try eligibleExpect(calls.count == 9 && values.count == 6 && values["OPS-1"] == nil && values["OPS-10"] == nil && values.values.allSatisfy { $0.state == .done }, "Eight-key bound and failed issue reads cannot manufacture Open status")
        do { _ = try await JiraStatusBatch.read(site: site, accountID: "other", keys: ["OPS-1"], validate: {}, request: { _ in identity }); throw EligibilityFailure(detail: "Wrong Jira identity accepted") } catch JiraReadError.changed {}
        var revoked = false, reads = 0
        do { _ = try await JiraStatusBatch.read(site: site, accountID: "me", keys: ["OPS-1"], validate: { if revoked { throw JiraReadError.changed } }, request: { _ in reads += 1; revoked = true; return identity }); throw EligibilityFailure(detail: "Revoked read accepted") } catch JiraReadError.changed {}
        try eligibleExpect(reads == 1, "Revocation after identity read stops before issue transport")
        var clock = Date(), budgetReads = 0
        let budget = try await JiraStatusBatch.read(site: site, accountID: "me", keys: ["OPS-1"], now: { clock }, validate: {}, request: { _ in budgetReads += 1; clock = clock.addingTimeInterval(26); return identity })
        try eligibleExpect(budget.isEmpty && budgetReads == 1, "Expired batch budget holds unread issues unavailable")
        do { _ = try await JiraStatusBatch.read(site: site, accountID: "me", keys: ["OPS-1"], validate: {}, request: { input in if input.url!.lastPathComponent == "myself" { return identity }; throw CancellationError() }); throw EligibilityFailure(detail: "Canceled issue read accepted") } catch is CancellationError {}
    }
    static func testJiraReadTargets() throws {
        let cloud = "00000000-0000-0000-0000-000000000001", site = try JiraReadSite(origin: "https://example.atlassian.net/", cloudID: cloud)
        let request = try site.request(key: "DEMO-42")
        try eligibleExpect(request.httpMethod == "GET" && request.url?.host == "api.atlassian.com" && request.url?.path == "/ex/jira/"+cloud+"/rest/api/3/issue/DEMO-42" && request.value(forHTTPHeaderField: "Authorization") == nil, "Core builds only a fixed read target; credentials are added by the explicit connector")
        try eligibleExpect(site.browse("DEMO-42")?.host == "example.atlassian.net" && site.browse("../../other") == nil, "Source links cannot select an arbitrary target")
        for origin in ["http://example.atlassian.net", "https://example.atlassian.net.evil.test", "https://evil.test", "https://user:pass@example.atlassian.net", "https://example.atlassian.net:443", "https://example.atlassian.net/path", "https://example.atlassian.net?x=y"] {
            do { _ = try JiraReadSite(origin: origin, cloudID: cloud); throw EligibilityFailure(detail: "Unsafe Jira origin accepted") } catch JiraReadError.invalid {}
        }
        for key in ["a-1", "A-1", "OPS-0", "OPS-1/other", "OPS-1?token=value", "OPS-1\n"] { do { _ = try site.request(key: key); throw EligibilityFailure(detail: "Unsafe key accepted") } catch JiraReadError.invalid {} }
        do { _ = try JSONDecoder().decode(JiraReadSite.self, from: Data(#"{"origin":"https://evil.test","cloudID":"../../other"}"#.utf8)); throw EligibilityFailure(detail: "Decoded site bypassed origin validation") } catch is EligibilityFailure { throw EligibilityFailure(detail: "Decoded site bypassed origin validation") } catch {}
    }
    static func testJiraStatusFacts() throws {
        let now = Date(), done = Data(#"{"key":"OPS-123","fields":{"status":{"statusCategory":{"key":"done"}},"assignee":null}}"#.utf8)
        let closed = try JiraIssueStatus.parse(done, key: "OPS-123", checkedAt: now)
        try eligibleExpect(closed.state == .done && closed.assigneeID == nil && closed.fresh(now: now), "Done is a current provider status, not inferred from the notification title")
        let open = try JiraIssueStatus.parse(Data(#"{"key":"OPS-1","fields":{"status":{"statusCategory":{"key":"indeterminate"}},"assignee":{"accountId":"jira-me"}}}"#.utf8), key: "OPS-1")
        try eligibleExpect(open.state == .open && open.assigneeID == "jira-me" && !open.fresh(now: now.addingTimeInterval(301)), "Assignment and the five-minute status limit stay explicit")
        for data in [done, Data(#"{"key":"OPS-1","fields":{"status":{"statusCategory":{"key":"unknown"}},"assignee":null}}"#.utf8), Data(#"{"key":"OPS-1","fields":{}}"#.utf8)] {
            do { _ = try JiraIssueStatus.parse(data, key: "OPS-1"); throw EligibilityFailure(detail: "Mismatched or unavailable status became current") } catch is EligibilityFailure { throw EligibilityFailure(detail: "Invalid Jira status accepted") } catch {}
        }
    }
    static func testReviewedSlackFalsePositives() throws {
        let messages = [source("<@U1> created a Task OPS-123 Example audit", bot: true), source("<!subteam^SPLATFORM> URGENT please assist with backend audit. CC <@U3> <@U4>", ref: "[S2]"), source("<!subteam^SDEVOPS> do we have the certificate?", ref: "[S3]")]
        let issues = ["OPS-123": JiraIssueStatus(key: "OPS-123", state: .done, assigneeID: nil)]
        let report = SlackTaskEligibility.assess(messages: messages, issues: issues, jiraAccountID: "jira-me", duty: .init(groupID: "SFE", endsAt: .now.addingTimeInterval(3600), checkedAt: .now))
        try eligibleExpect(report.eligibleMessages.isEmpty && report.rows[0].reason == .closed && report.rows[1].reason == .otherRecipient && !report.rows[2].reason.eligible, "The three representative regression shapes must not create personal work")
        let disconnected = SlackTaskEligibility.assess(messages: messages, issues: [:], jiraAccountID: nil)
        try eligibleExpect(disconnected.eligibleMessages.isEmpty && disconnected.rows[0].reason == .jiraUnknown && disconnected.needsJira, "Disconnected Jira is unknown, never a proposed status-verification task")
    }
    static func testPersonalActionEvidence() throws {
        let direct = source("<@U1> can you please review the rollout?"), alias = source("Alex, can you review the rollout?"), own = source("<@U1> please check", author: "U1"), bot = source("<@U1> please check", bot: true)
        for message in [alias, own, bot, source("<@U1> thanks, this is informational"), source("<@U1> please review", bot: nil, author: nil), source("<@U3> please review. CC <@U1>"), source("FYI <@U1> please see this update"), source("<!subteam^SOTHER> please inspect, CC <@U1>")] {
            try eligibleExpect(SlackTaskEligibility.assess(messages: [message], issues: [:], jiraAccountID: nil).eligibleMessages.isEmpty, "Alias, own text, bots and unknown authors cannot manufacture personal assignment")
        }
        try eligibleExpect(SlackTaskEligibility.assess(messages: [direct], issues: [:], jiraAccountID: nil).rows[0].reason == .eligibleDirect, "Exact direct request from a known human is eligible")
        let notification = source("<@U1> created a Task OPS-1", bot: true)
        let open = JiraIssueStatus(key: "OPS-1", state: .open, assigneeID: "jira-me")
        try eligibleExpect(SlackTaskEligibility.assess(messages: [notification], issues: ["OPS-1": open], jiraAccountID: "jira-me").rows[0].reason == .eligibleIssue, "Current assignment, not creator identity, can establish personal work")
        try eligibleExpect(SlackTaskEligibility.assess(messages: [notification], issues: ["OPS-1": open], jiraAccountID: "other").eligibleMessages.isEmpty, "Another account's issue does not become personal work")
    }
    static func testEligibilityFreshnessAndTenants() throws {
        let now = Date(), group = source("<!subteam^SFE> please check the current incident"), duty = SlackTaskEligibility.Duty(groupID: "SFE", endsAt: now.addingTimeInterval(10), checkedAt: now)
        let report = SlackTaskEligibility.assess(messages: [group], issues: [:], jiraAccountID: nil, duty: duty, now: now)
        try eligibleExpect(report.rows[0].reason == .eligibleDuty && !report.fresh(now: now.addingTimeInterval(11)), "Duty expiry invalidates a proposal even while the message sample is fresh")
        try eligibleExpect(SlackTaskEligibility.assess(messages: [group], issues: [:], jiraAccountID: nil, duty: .init(groupID: "SFE", endsAt: now.addingTimeInterval(3600), checkedAt: now.addingTimeInterval(-301)), now: now).eligibleMessages.isEmpty, "Stale duty is not ownership")
        let wrongSite = source("<@U1> please review https://other.atlassian.net/browse/OPS-1")
        let issues = ["OPS-1": JiraIssueStatus(key: "OPS-1", state: .open, assigneeID: "jira-me")]
        try eligibleExpect(SlackTaskEligibility.referencedKeys([wrongSite], siteOrigin: "https://example.atlassian.net").isEmpty && SlackTaskEligibility.assess(messages: [wrongSite], issues: issues, jiraAccountID: "jira-me", siteOrigin: "https://example.atlassian.net").rows[0].reason == .jiraUnknown, "A link to another tenant is not looked up or reinterpreted on the connected site")
        let stale = JiraIssueStatus(key: "OPS-1", state: .done, assigneeID: nil, checkedAt: now.addingTimeInterval(-301))
        try eligibleExpect(SlackTaskEligibility.assess(messages: [source("OPS-1")], issues: ["OPS-1": stale], jiraAccountID: "jira-me", now: now).rows[0].reason == .jiraUnknown, "Stale Done is unavailable, not a current closed fact")
    }
}
