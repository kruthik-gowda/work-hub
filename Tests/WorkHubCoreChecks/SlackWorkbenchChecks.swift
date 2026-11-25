import Foundation
import WorkHubCore

private struct SlackWorkbenchFailure: Error { let detail: String }
private func slackWorkbenchExpect(_ value: @autoclosure () throws -> Bool, _ detail: String) throws { guard try value() else { throw SlackWorkbenchFailure(detail:detail) } }
private func workbenchSlackResult(feed: SlackReadFeed = .publicChannels, through: Date = .now, text: String = "Synthetic rollout question", maximum: Int = 2) async throws -> SlackReadResult {
    let query = try SlackReadQuery(feed:feed,window:.last24Hours,through:through)
    let context = try await SlackConversationContextReader.read(conversations:[.init(id:feed == .privateDMs ? "D1" : "C1",label:"synthetic")],teamID:"T1",userID:"U1",aliases:[],directMessage:feed == .privateDMs,since:query.since,through:query.through,validate:{},classifyFailure:{ _ in .abort },request:{ _ in
        let rows = (0..<maximum).map { ["ts":String(Int(through.timeIntervalSince1970)-$0-1)+".000001","text":text,"user":"U2"] }
        return try JSONDecoder().decode(SlackConversationReadPage.self,from:JSONSerialization.data(withJSONObject:["ok":true,"has_more":false,"messages":rows]))
    })
    return try .init(query:query,scopeID:"fixture-scope",context:context,checkedAt:through)
}
private func discoveryEligibility(_ read: SlackReadResult) -> SlackTaskEligibility.Report {
    let issues = Dictionary(uniqueKeysWithValues: SlackTaskEligibility.referencedKeys(read.context.messages).map { ($0, JiraIssueStatus(key: $0, state: .open, assigneeID: "fixture-jira")) })
    return SlackTaskEligibility.assess(messages: read.context.messages, issues: issues, jiraAccountID: "fixture-jira")
}
private func workbenchSlackSource(_ result: SlackReadResult, selected: Bool = true, scope: String = "fixture-scope", lifetime: UUID = UUID()) throws -> SlackTaskCaptureSource {
    try .init(message:result.context.messages[0],readScope:scope,lifetimeID:lifetime,checkedAt:result.checkedAt,selected:selected,now:result.checkedAt)
}
private func workbenchSlackSnapshot(_ sources: [SlackTaskCaptureSource], tasks: [DailyTask] = [], projects: [WorkProject] = []) -> WorkbenchSnapshot {
    var organization = WorkOrganizationDocument(); organization.projects = projects
    return .init(tasks:tasks,organization:organization,workflow:.init(),items:[],slackSources:sources)
}
extension WorkHubCoreChecks {
    static func testSlackTaskDiscoveryRequests() throws {
        for text in ["Finish up remaining tasks discussed on slack", "Find tasks from Slack today", "Can you please suggest my actionable tasks from Slack in the last 7 days?"] {
            guard let query = SlackTaskDiscovery.request(text) else { throw SlackWorkbenchFailure(detail: "Discovery request was not recognized: "+text) }
            try slackWorkbenchExpect(query.feed == .publicChannels, "Discovery never chooses private DMs")
        }
        for text in ["What if I find tasks from Slack?", "Create task Review Slack rollout", "Find tasks from Slack in the last 30 days", "Find tasks from Slack DMs", "\"Find tasks from Slack\""] { try slackWorkbenchExpect(SlackTaskDiscovery.request(text) == nil, "Quoted/unsupported requests must not initiate source discovery") }
        try slackWorkbenchExpect(SlackTaskDiscovery.isVagueTask("Finish up remaining tasks discussed on slack") && !SlackTaskDiscovery.isVagueTask("Review the DEMO-12 rollout request"), "Vague prompts are not specific commitments")
        let context = TaskDraftContext(state: .init(tasks: [], sources: [], meetings: [], sourceScopeID: "fixture"), includeSources: false, includeCalendar: false)
        do { _ = try context.reviewed(.init(title: "Finish remaining tasks", detail: ""), current: .init(tasks: [], sources: [], meetings: [], sourceScopeID: "fixture")); throw SlackWorkbenchFailure(detail: "Vague request could be persisted as a reviewed task") } catch SlackTaskDiscovery.Failure.vague {}
    }
    static func testSlackTaskDiscoveryEvidence() async throws {
        let read = try await workbenchSlackResult(text: "Please review DEMO-42 rollout. Do not merge today."), context = try SlackTaskDiscovery.Context(result: read, tasks: [], savedWorkFingerprint: "work-one", focus: "Find tasks from Slack", eligibility: discoveryEligibility(read))
        let valid = #"{"tasks":[{"title":"Review DEMO-42 rollout request","detail":"Verify the request and ownership; do not merge today.","reference":"S1"}]}"#
        let drafts = try context.parse(valid)
        try slackWorkbenchExpect(try context.parse(valid.replacingOccurrences(of: "\"S1\"", with: "\"[S1]\"")) == drafts, "Brackets from Slack's citation display resolve only to the same selected host identity")
        let repeated = valid.replacingOccurrences(of: "]}", with: ","+String(valid.dropFirst(10).dropLast(2))+"]}")
        try slackWorkbenchExpect(try context.parse(repeated).count == 1, "Repeated valid proposals are deduplicated without discarding supported work")
        try slackWorkbenchExpect(drafts.count == 1 && drafts[0].sourceRefs == ["S1"] && drafts[0].priority == .normal && context.evidence.evidence[0].evidenceURL == read.context.messages[0].sourceURL, "Discovery uses host evidence, original links and neutral priority")
        for invalid in [valid.replacingOccurrences(of: "S1", with: "S99"), valid.replacingOccurrences(of: "\"reference\":", with: "\"quote\":\"Invented source text\",\"reference\":"), valid.replacingOccurrences(of: "Review DEMO-42 rollout request", with: "Finish up remaining tasks discussed on Slack"), valid.replacingOccurrences(of: "\"reference\":", with: "\"project_id\":\"invented\",\"reference\":"), #"{"tasks":[],"actions":[{"type":"post"}]}"#] {
            do { _ = try context.parse(invalid); throw SlackWorkbenchFailure(detail: "Unsupported or ungrounded discovery accepted") } catch is SlackTaskDiscovery.Failure {}
        }
        let current = try context.currentState(scopeID: read.scopeID, savedWorkFingerprint: "work-one")
        let reviewed = try context.evidence.reviewed(drafts[0], current: current)
        try slackWorkbenchExpect(reviewed.evidence[0].sourceLabel == "Slack" && reviewed.evidence[0].title.contains("Do not merge today."), "Retained reviewed evidence preserves negation in original text")
        try slackWorkbenchExpect(!context.prompt.contains(read.scopeID) && !context.prompt.contains("app.slack.com") && !context.prompt.contains("accountUserID"), "Model input excludes account scope, URLs and provider identities")
        let existing = DailyTask(title: drafts[0].title, state: .completed)
        let duplicate = try SlackTaskDiscovery.Context(result: read, tasks: [existing], savedWorkFingerprint: "work-one", focus: "Find tasks from Slack", eligibility: discoveryEligibility(read))
        try slackWorkbenchExpect(try duplicate.parse(valid).isEmpty, "Completed saved titles are not proposed again")
    }
    static func testSlackTaskDiscoveryFreshness() async throws {
        let read = try await workbenchSlackResult(), context = try SlackTaskDiscovery.Context(result: read, tasks: [], savedWorkFingerprint: "one", focus: "Find tasks from Slack", eligibility: discoveryEligibility(read))
        for (scope, work, date) in [("other", "one", read.checkedAt), (read.scopeID, "two", read.checkedAt), (read.scopeID, "one", read.checkedAt.addingTimeInterval(901))] {
            do { _ = try context.currentState(scopeID: scope, savedWorkFingerprint: work, now: date); throw SlackWorkbenchFailure(detail: "Changed/expired discovery accepted") } catch SlackTaskDiscovery.Failure.stale {}
        }
        let privateRead = try await workbenchSlackResult(feed: .privateDMs)
        do { _ = try SlackTaskDiscovery.Context(result: privateRead, tasks: [], savedWorkFingerprint: "one", focus: "Find tasks from Slack", eligibility: discoveryEligibility(read)); throw SlackWorkbenchFailure(detail: "Public discovery consumed private samples") } catch SlackTaskDiscovery.Failure.stale {}
        let assigned = try await workbenchSlackResult(text: "OPS-42 please inspect the open rollout")
        let before = discoveryEligibility(assigned)
        let checked = try SlackTaskDiscovery.Context(result: assigned, tasks: [], savedWorkFingerprint: "one", focus: "Find tasks from Slack", eligibility: before)
        let after = SlackTaskEligibility.assess(messages: assigned.context.messages, issues: ["OPS-42": .init(key: "OPS-42", state: .done, assigneeID: "fixture-jira")], jiraAccountID: "fixture-jira")
        do { _ = try checked.currentState(scopeID: assigned.scopeID, savedWorkFingerprint: "one", currentEligibility: after); throw SlackWorkbenchFailure(detail: "Done-between-preview-and-save work was accepted") } catch SlackTaskDiscovery.Failure.stale {}
        let unavailable = SlackTaskEligibility.assess(messages: assigned.context.messages, issues: [:], jiraAccountID: nil)
        let held = try SlackTaskDiscovery.Context(result: assigned, tasks: [], savedWorkFingerprint: "one", focus: "Find tasks from Slack", eligibility: unavailable)
        try slackWorkbenchExpect(held.items.isEmpty && !held.prompt.contains("OPS-42"), "Unavailable Jira evidence is withheld from the model, not converted into a verification task")
    }
    static func testSlackTaskDiscoveryChannelBalance() async throws {
        let query = try SlackReadQuery(feed: .publicChannels, window: .last24Hours)
        let sample = try await SlackConversationContextReader.read(conversations: [.init(id: "C1", label: "busy"), .init(id: "C2", label: "quiet")], teamID: "T1", userID: "U1", aliases: [], directMessage: false, since: query.since, through: query.through, validate: {}, classifyFailure: { _ in .abort }, request: { request in
            let count = request.channelID == "C1" ? 15 : 1
            let messages = (0..<count).map { ["ts": String(Int(query.through.timeIntervalSince1970)-$0-1)+".000001", "text": "<@U1> Please inspect synthetic "+request.channelID+" request "+String($0), "user": "U2"] }
            return try JSONDecoder().decode(SlackConversationReadPage.self, from: JSONSerialization.data(withJSONObject: ["ok": true, "has_more": false, "messages": messages]))
        })
        let read = try SlackReadResult(query: query, scopeID: "fixture", context: sample)
        let context = try SlackTaskDiscovery.Context(result: read, tasks: [], savedWorkFingerprint: "fixture", focus: "Find tasks from Slack", eligibility: discoveryEligibility(read))
        try slackWorkbenchExpect(context.items.count == 16 && Set(context.items.prefix(2).map { $0.message.channelID }) == ["C1", "C2"], "A busy channel cannot take every first prompt row while another retained channel is omitted")
        try slackWorkbenchExpect(context.items.allSatisfy { item in read.context.messages.contains(item.message) } && context.prompt.utf8.count < 12_000, "Balanced prompt uses only original retained evidence within the model bound")
    }
    static func testSlackWorkbenchReadRoutes() throws {
        let now = Date.now
        for (question, feed, window) in [("Read selected Slack channels today",SlackReadFeed.publicChannels,SlackAssistantWindow.today),("Please read my selected Slack DMs in the last 24 hours",.privateDMs,.last24Hours),("Read Slack public channels in the last 7 days",.publicChannels,.last7Days),("Read selected Slack private DMs",.privateDMs,.today)] {
            guard WorkbenchChatRouter.isCandidateCommand(question), case .read(.readSlack(let query)) = WorkbenchChatRouter.readRequest(question:question,now:now) else { throw SlackWorkbenchFailure(detail:"Explicit Slack read did not route") }
            try slackWorkbenchExpect(query.feed == feed && query.window == window && query.through == now && now.timeIntervalSince(query.since) <= 7*86400,"Feed/window and endpoint must be exact and frozen by the host")
        }
        for question in ["Read Slack", "Read Slack channels in the last 30 days", "Read all Slack history", "Read Slack DMs and channels today"] {
            guard case .clarification = WorkbenchChatRouter.readRequest(question:question) else { throw SlackWorkbenchFailure(detail:"Unsupported read did not clarify: "+question) }
        }
        for question in ["Can Work Hub read Slack?", "What if I read Slack channels today?", "\"Read Slack channels today\""] { try slackWorkbenchExpect(WorkbenchChatRouter.readRequest(question:question) == nil,"Hypothetical/quoted requests cannot initiate a source read") }
    }
    static func testSlackWorkbenchReadPayloads() throws {
        for raw:[String:Any] in [["type":"read_selected_slack","feed":"all","window":"today"],["type":"read_selected_slack","feed":"private_dms","window":"month"],["type":"read_selected_slack","feed":"public_channels","window":"today","url":"https://attacker.example"],["type":"read_selected_slack","feed":true,"window":"today"]] {
            do { _ = try WorkbenchReadCommand.parse(raw); throw SlackWorkbenchFailure(detail:"Unsupported read payload accepted") } catch WorkbenchCommandError.invalid {}
        }
        guard case .readSlack(let query) = try WorkbenchReadCommand.parse(["type":"read_selected_slack","feed":"private_dms","window":"last7Days"]) else { throw SlackWorkbenchFailure(detail:"Typed DM read unavailable") }
        try slackWorkbenchExpect(query.feed == .privateDMs && query.window == .last7Days,"Typed read cannot silently substitute public history for private scope")
    }
    static func testSlackWorkbenchStructuredMessages() async throws {
        for feed in SlackReadFeed.allCases {
            let result = try await workbenchSlackResult(feed:feed,text:"Synthetic quoted [S99] reference")
            let message = result.context.messages[0]
            try slackWorkbenchExpect(result.context.successfulHistoryPages == 1 && result.context.messages.count == 2 && message.reference == (feed == .privateDMs ? "[D1]" : "[S1]") && message.teamID == "T1" && message.accountUserID == "U1" && message.isValid,"Real reader must retain structured account/message identity independent of copied text labels")
            let url = URLComponents(url:message.sourceURL!,resolvingAgainstBaseURL:false)!
            try slackWorkbenchExpect(url.host == "app.slack.com" && url.path == "/client/T1/"+message.channelID && url.queryItems?.first(where:{ $0.name == "message_ts" })?.value == message.timestamp,"Original link must be generated from validated account/channel/time")
        }
    }
    static func testSlackWorkbenchUnavailableAndEmpty() async throws {
        let query = try SlackReadQuery(feed:.publicChannels,window:.last24Hours)
        let failed = try await SlackConversationContextReader.read(conversations:[.init(id:"C1",label:"synthetic")],teamID:"T1",userID:"U1",aliases:[],directMessage:false,since:query.since,through:query.through,validate:{},classifyFailure:{ _ in .skip },request:{ _ in throw URLError(.cannotConnectToHost) })
        do { _ = try SlackReadResult(query:query,scopeID:"fixture",context:failed); throw SlackWorkbenchFailure(detail:"Failed history was called checked-empty") } catch WorkbenchReadError.noCompletedSlackRead {}
        let empty = try await workbenchSlackResult(maximum:0), reply = WorkbenchReadReply.slackRead(empty)
        try slackWorkbenchExpect(empty.context.successfulHistoryPages == 1 && reply.reply.category == .uncertain && reply.links.isEmpty && !reply.reply.answer.contains("name message S1"),"Successful bounded empty sample must remain distinct from no source read and show no nonexistent capture CTA")
    }
    static func testSlackWorkbenchFrameGuards() async throws {
        let result = try await workbenchSlackResult(), context = result.context
        let bad = SlackAssistantContext(text:context.text,references:context.references,categoryByReference:context.categoryByReference,links:["[S1]":URL(string:"https://attacker.example")!],isPartial:true,coverage:context.coverage,records:context.records,messages:context.messages,successfulHistoryPages:1)
        do { _ = try SlackReadResult(query:result.query,scopeID:"fixture",context:bad); throw SlackWorkbenchFailure(detail:"Mismatched source links accepted") } catch WorkbenchCommandError.targetChanged {}
        let privateQuery = try SlackReadQuery(feed:.privateDMs,window:.last24Hours,through:result.query.through)
        do { _ = try SlackReadResult(query:privateQuery,scopeID:"fixture",context:context); throw SlackWorkbenchFailure(detail:"Public sample accepted as private read") } catch WorkbenchCommandError.targetChanged {}
        try slackWorkbenchExpect(!SlackReadSession(result:result).isCurrent(scopeID:"other",window:.last24Hours) && !result.isFresh(now:result.checkedAt.addingTimeInterval(901)),"Scope replacement and expiry must invalidate temporary sample")
        let source = try workbenchSlackSource(result)
        try slackWorkbenchExpect(!source.isUsable(now:source.checkedAt.addingTimeInterval(901)) && !source.isUsable(now:source.checkedAt.addingTimeInterval(-61)),"Capture cannot outlive the bounded read or accept future metadata")
    }
    static func testSlackWorkbenchCaptureRoutes() async throws {
        let result = try await workbenchSlackResult(), source = try workbenchSlackSource(result), project = WorkProject(name:"Fixture project"), snapshot = workbenchSlackSnapshot([source],projects:[project])
        for text in ["Create task from selected Slack message","Add message S1 from latest Slack read to Today"] {
            guard case .command(let command) = WorkbenchChatRouter.route(question:text,snapshot:snapshot), command.kind == .captureSlackTask, command.targetID == source.id else { throw SlackWorkbenchFailure(detail:"Message capture lost source linkage") }
        }
        guard case .command(let detailed) = WorkbenchChatRouter.route(question:"Create task from message S1 from latest Slack read called Verify rollout in project Fixture project for tomorrow with priority high",snapshot:snapshot), detailed.kind == .captureSlackTask else { throw SlackWorkbenchFailure(detail:"Detailed Slack capture did not route") }
        try slackWorkbenchExpect(detailed.title == "Verify rollout" && detailed.projectID == project.id && detailed.priority == .high,"Explicit task values must stay typed rather than inferred from mention text")
        for text in ["Create task from message S1","Create task from message D1 from latest Slack read","Create task from message S99 from latest Slack read"] { guard case .clarification = WorkbenchChatRouter.route(question:text,snapshot:snapshot) else { throw SlackWorkbenchFailure(detail:"Old/wrong-feed reference selected a message") } }
    }
    static func testSlackWorkbenchCaptureBounds() async throws {
        let result = try await workbenchSlackResult(), source = try workbenchSlackSource(result), snapshot = workbenchSlackSnapshot([source])
        for fields:[String:Any] in [["url":"https://attacker.example"],["category":"security"],["source_key":"other"],["date":true],["title":""]] {
            var raw:[String:Any] = ["type":"capture_slack_task","target_id":source.id,"date":Date.now.timeIntervalSince1970]; for (key,value) in fields { raw[key] = value }
            do { _ = try WorkbenchCommand.parse(raw,snapshot:snapshot); throw SlackWorkbenchFailure(detail:"Unsupported capture fields accepted") } catch is WorkbenchCommandError {}
        }
        let suggestion = source.suggestion(title:nil,detail:nil,priority:nil)
        try slackWorkbenchExpect(suggestion.priority == .normal && suggestion.taskCategory == .task && suggestion.sourceKey == "slack:T1:U1:C1:"+source.message.timestamp && suggestion.evidenceURL == source.message.sourceURL,"Review defaults must be neutral, match scoped Inbox identity and retain original message link")
        do { _ = try LocalWorkAssistantActionParser.parse(#"{"actions":[{"type":"capture_slack_task","target_id":"anything"}]}"#,existingTodayTaskIDs:[]); throw SlackWorkbenchFailure(detail:"Model JSON gained source capture authority") } catch is LocalWorkAssistantActionError {}
    }
    static func testSlackWorkbenchCaptureFingerprint() async throws {
        let result = try await workbenchSlackResult(), source = try workbenchSlackSource(result), snapshot = workbenchSlackSnapshot([source])
        let command = try WorkbenchCommand.parse(["type":"capture_slack_task","target_id":source.id,"date":Date.now.timeIntervalSince1970],snapshot:snapshot), before = try snapshot.fingerprint(for:command)
        let changed = try workbenchSlackSource(result,scope:"new-scope")
        try slackWorkbenchExpect(try before != workbenchSlackSnapshot([changed]).fingerprint(for:command),"Changed source lifetime/scope must expire capture")
        let existing = DailyTask(title:"Existing completed work",sourceKey:source.taskSourceKey)
        try slackWorkbenchExpect(try before != workbenchSlackSnapshot([source],tasks:[existing]).fingerprint(for:command),"New saved work must expire the old capture preview")
        try slackWorkbenchExpect(source.existingTask(in:[existing])?.id == existing.id,"Exact scoped message work must be reused")
    }
    static func testSlackWorkbenchKnowledgeAndHistory() async throws {
        let result = try await workbenchSlackResult(), source = try workbenchSlackSource(result), local = AssistantLocalWorkSelection(workbenchSlackSnapshot([source]))
        try slackWorkbenchExpect(local.snapshot.slackSources.isEmpty && !WorkbenchKnowledge.preview(snapshot:local.snapshot,question:"work?").text.contains("Synthetic rollout question"),"Temporary message choices cannot enter implicit local knowledge")
        let response = WorkbenchReadReply.slackRead(result)
        var history = LocalWorkAssistantChat.ConversationLog(); try history.append(.init(question:"Read selected Slack channels today",answer:response.reply.answer,category:response.reply.category,citations:response.reply.citations,citationLinks:response.links,allowsModelHistory:false))
        try slackWorkbenchExpect(history.count == 1 && history.last?.citationLinks.count == 2 && history.modelTurns.isEmpty && response.reply.actions.isEmpty,"Displayed message links must not bypass model-source selection or create task writes")
    }
    static func testSlackWorkbenchReplyBudget() async throws {
        let result = try await workbenchSlackResult(text:String(repeating:"🙂",count:400),maximum:15), reply = WorkbenchReadReply.slackRead(result)
        try slackWorkbenchExpect(reply.reply.answer.utf8.count <= 8000 && reply.reply.citations.count <= 5 && reply.links.count == reply.reply.citations.count && result.context.isPartial,"Host result must fit actual chat display bounds without claiming complete history")
        var log = LocalWorkAssistantChat.ConversationLog(); try log.append(.init(question:"Read Slack channels",answer:reply.reply.answer,category:reply.reply.category,allowsModelHistory:false))
        try slackWorkbenchExpect(log.count == 1,"Actual display log must accept bounded large excerpts")
    }
}
