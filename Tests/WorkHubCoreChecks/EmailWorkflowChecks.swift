import Foundation
import WorkHubCore

private struct EmailWorkflowFailure: LocalizedError {
    let detail: String
    var errorDescription: String? { detail }
}
private func emailExpect(_ value: @autoclosure () throws -> Bool, _ detail: String) throws { guard try value() else { throw EmailWorkflowFailure(detail: detail) } }
private func emailSource(now: Date = .now, account: String = "fixture-account", readScope: String = "read-one", lifetime: String = "search-one", reference: String? = "GE1", selected: Bool = true, message: String = "fixture-message", subject: String = "Synthetic compatibility review") throws -> GmailTaskCaptureSource {
    try .init(item: .init(id: message, sender: "Synthetic sender", subject: subject, receivedAt: now.addingTimeInterval(-300), sourceURL: URL(string: "https://attacker.example/ignored")!, threadID: "fixture-thread"), accountScope: account, readScope: readScope, lifetimeID: lifetime, checkedAt: now, searchReference: reference, selected: selected, now: now)
}
private func emailSnapshot(_ sources: [GmailTaskCaptureSource], tasks: [DailyTask] = [], projects: [WorkProject] = []) -> WorkbenchSnapshot {
    var organization = WorkOrganizationDocument(); organization.projects = projects
    return .init(tasks: tasks, organization: organization, workflow: .init(), items: [], emailSources: sources)
}
private func captureCommand(source: GmailTaskCaptureSource, snapshot: WorkbenchSnapshot, now: Date = .now, additions: [String: Any] = [:]) throws -> WorkbenchCommand {
    var raw: [String: Any] = ["type": "capture_email_task", "target_id": source.id, "date": Calendar.current.startOfDay(for: now).timeIntervalSince1970]
    for (key, value) in additions { raw[key] = value }
    return try WorkbenchCommand.parse(raw, snapshot: snapshot, now: now)
}

extension WorkHubCoreChecks {
    static func testEmailWorkflowReadRouting() throws {
        let now = Date.now
        for (text, days) in [("Search Gmail for rollout", 7), ("Hey, could you please search Gmail for from:person@example.com rollout in the last 24 hours", 1), ("Find my Gmail matching is:unread over the past 30 days", 30), ("Find emails in Gmail for in:sent compatibility from the last 7 days", 7)] {
            guard WorkbenchChatRouter.isCandidateCommand(text), case .read(.searchGmail(let query)) = WorkbenchChatRouter.route(question: text, snapshot: emailSnapshot([]), now: now) else { throw EmailWorkflowFailure(detail: "Explicit search did not resolve to a typed read") }
            try emailExpect(query.window.rawValue == days && query.through == now && !query.text.contains("last 24 hours") && !query.text.contains("past 30 days"), "Search range/endpoint must be host-resolved and exact")
        }
        guard case .read(.searchGmail(let quoted)) = WorkbenchChatRouter.route(question: "Search Gmail for subject:\"plan in the last 30 days\"", snapshot: emailSnapshot([]), now: now) else { throw EmailWorkflowFailure(detail: "Quoted search did not route") }
        try emailExpect(quoted.text == "subject:\"plan in the last 30 days\"" && quoted.window == .week, "Literal query text must not become a range")
    }
    static func testEmailWorkflowReadRejection() throws {
        for text in ["Search Gmail", "Search Gmail for rollout in the last 14 days", "Search Gmail for (unclosed", "Search Gmail for "+String(repeating: "x", count: 1001)] {
            guard case .clarification = WorkbenchChatRouter.readRequest(question: text) else { throw EmailWorkflowFailure(detail: "Invalid search request did not clarify before source access") }
        }
        for text in ["Can Work Hub search Gmail?", "What happens if I search Gmail for rollout?", "Summarize: Search Gmail for private", "\"Search Gmail for private\"", "Find a task named rollout"] {
            try emailExpect(WorkbenchChatRouter.readRequest(question: text) == nil, "Questions/quoted text cannot become provider reads")
        }
        for raw: [String: Any] in [["type":"search_gmail","query":"fixture","days":true], ["type":"search_gmail","query":"fixture","days":7.5], ["type":"search_gmail","query":"fixture","days":14], ["type":"search_gmail","query":"fixture","days":7,"url":"https://attacker.example"], ["type":"send_mail","query":"fixture","days":7]] {
            do { _ = try WorkbenchReadCommand.parse(raw); throw EmailWorkflowFailure(detail: "Unsupported read payload accepted") } catch WorkbenchCommandError.invalid {}
        }
    }
    static func testEmailWorkflowSourceValidation() throws {
        let now = Date.now, source = try emailSource(now: now)
        try emailExpect(source.sourceURL.host == "mail.google.com" && source.sourceURL.fragment == "all/fixture-message" && source.taskSourceKey == "gmail:fixture-account:fixture-thread", "Capture must derive its provider link and scoped conversation key, never reuse an arbitrary input URL")
        try emailExpect(!source.isUsable(now: now.addingTimeInterval(901)) && !source.isUsable(now: now.addingTimeInterval(-61)), "Expired/future metadata cannot authorize capture")
        for item in [GmailAttentionItem(id: "../bad", sender: "sender", subject: "subject", receivedAt: now, sourceURL: URL(string: "https://mail.google.com")!), .init(id: "good", sender: "bad\nsender", subject: "subject", receivedAt: now, sourceURL: URL(string: "https://mail.google.com")!)] {
            do { _ = try GmailTaskCaptureSource(item: item, accountScope: "a", readScope: "r", lifetimeID: "l", checkedAt: now); throw EmailWorkflowFailure(detail: "Invalid source metadata accepted") } catch WorkbenchCommandError.targetChanged {}
        }
        do { _ = try emailSource(reference: "[T1]"); throw EmailWorkflowFailure(detail: "Untrusted capture reference accepted") } catch WorkbenchCommandError.targetChanged {}
    }
    static func testEmailWorkflowCaptureRouting() throws {
        let now = Date.now, source = try emailSource(now: now), project = WorkProject(name: "Fixture project")
        let snapshot = emailSnapshot([source], projects: [project])
        for text in ["Add selected email to Today", "Track email 1 from latest search to Today", "Create task from email GE1 from latest search", "Create task from email titled Synthetic compatibility review"] {
            guard case .command(let command) = WorkbenchChatRouter.route(question: text, snapshot: snapshot, now: now), command.kind == .captureEmailTask else { throw EmailWorkflowFailure(detail: "Explicit source capture became an unlinked/manual task") }
            try emailExpect(command.targetID == source.id && command.date == Calendar.current.startOfDay(for: now) && command.priority == nil, "Capture must bind the actual source and explicit day, without inferred urgency")
        }
        guard case .command(let detailed) = WorkbenchChatRouter.route(question: "Create task from selected email called Verify compatibility in project Fixture project for tomorrow with priority high", snapshot: snapshot, now: now) else { throw EmailWorkflowFailure(detail: "Detailed source capture did not route") }
        try emailExpect(detailed.kind == .captureEmailTask && detailed.title == "Verify compatibility" && detailed.projectID == project.id && detailed.priority == .high && detailed.date == Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)), "Explicit capture fields must reach the same typed command")
    }
    static func testEmailWorkflowCaptureAmbiguity() throws {
        let now = Date.now, first = try emailSource(now: now, selected: false), second = try emailSource(now: now, reference: "GE2", selected: false, message: "other")
        for (text, sources) in [("Create task from selected email", [first]), ("Create task from email GE1", [first]), ("Create task from email 3 from latest search", [first]), ("Create task from email titled Synthetic compatibility review", [first, second])] {
            guard case .clarification = WorkbenchChatRouter.route(question: text, snapshot: emailSnapshot(sources), now: now) else { throw EmailWorkflowFailure(detail: "Ambiguous/unselected/old reference became a capture") }
        }
        guard case .command(let ordinary) = WorkbenchChatRouter.route(question: "Create task from scratch", snapshot: emailSnapshot([]), now: now), ordinary.kind == .createTask, ordinary.title == "from scratch" else { throw EmailWorkflowFailure(detail: "Email capture hijacked an ordinary task title") }
    }
    static func testEmailWorkflowCaptureFieldBounds() throws {
        let source = try emailSource(), snapshot = emailSnapshot([source])
        for fields: [String: Any] in [["url":"https://attacker.example"], ["source_key":"other-account"], ["category":"security"], ["title":""], ["date": NSNull()], ["project_id":UUID().uuidString]] {
            do { _ = try captureCommand(source: source, snapshot: snapshot, additions: fields); throw EmailWorkflowFailure(detail: "Capture accepted unsupported/spoofed fields") } catch is WorkbenchCommandError {}
        }
        do { _ = try captureCommand(source: source, snapshot: emailSnapshot([])); throw EmailWorkflowFailure(detail: "Missing source authorized capture") } catch WorkbenchCommandError.targetChanged {}
        let suggestion = source.suggestion(title: nil, detail: nil, priority: nil)
        try emailExpect(suggestion.priority == .normal && suggestion.taskCategory == .importantEmail && DailyTaskCategory.importantEmail.displayName == "Email" && suggestion.evidenceURL == source.sourceURL, "Email category must not claim importance or urgency")
    }
    static func testEmailWorkflowFingerprint() throws {
        let now = Date.now, source = try emailSource(now: now), snapshot = emailSnapshot([source]), command = try captureCommand(source: source, snapshot: snapshot, now: now)
        let fingerprint = try snapshot.fingerprint(for: command)
        for changed in [try emailSource(now: now, readScope: "read-two"), try emailSource(now: now, lifetime: "selection-two"), try emailSource(now: now, selected: false), try emailSource(now: now, subject: "Newer subject")] {
            try emailExpect(try emailSnapshot([changed]).fingerprint(for: command) != fingerprint, "Source scope/selection/metadata changes must expire capture")
        }
        let existing = DailyTask(title: "Already captured", sourceKey: source.taskSourceKey)
        try emailExpect(try emailSnapshot([source], tasks: [existing]).fingerprint(for: command) != fingerprint, "A newly existing conversation task must change the preview target")
        try emailExpect(try emailSource(now: now, account: "another-account").taskSourceKey != source.taskSourceKey, "Message/thread identifiers cannot deduplicate across accounts")
    }
    static func testEmailWorkflowKnowledgeBoundary() throws {
        let source = try emailSource(subject: "Private search-only phrase"), snapshot = emailSnapshot([source])
        let local = AssistantLocalWorkSelection(snapshot)
        try emailExpect(local.snapshot.emailSources.isEmpty && !WorkbenchKnowledge.preview(snapshot: local.snapshot, question: "What is my work?").text.contains("Private search-only phrase"), "Local work selection must not silently include email choices")
        do { _ = try LocalWorkAssistantActionParser.parse(#"{"actions":[{"type":"capture_email_task","target_id":"anything"}]}"#, existingTodayTaskIDs: []); throw EmailWorkflowFailure(detail: "Model JSON authorized host source capture") } catch is LocalWorkAssistantActionError {}
        do { _ = try LocalWorkAssistantActionParser.parse(#"{"actions":[{"type":"search_gmail","query":"anything","days":7}]}"#, existingTodayTaskIDs: []); throw EmailWorkflowFailure(detail: "Model JSON authorized a provider read") } catch is LocalWorkAssistantActionError {}
    }
    static func testEmailWorkflowReadReply() async throws {
        let now = Date.now, query = try GmailSearchQuery(text: "synthetic", window: .week, through: now)
        let result = try await GmailAssistantSearchReader.read(query: query, validate: {}, request: { request in
            let value: [String: Any]
            switch request.kind {
            case .list: value = ["messages": (1...7).map { ["id":"m\($0)","threadId":"t\($0)"] }]
            case .metadata(let id): value = ["id":id,"threadId":"t"+id.dropFirst(),"labelIds":[],"internalDate":String(Int64(now.addingTimeInterval(-60).timeIntervalSince1970*1000)),"payload":["headers":[["name":"From","value":"Synthetic sender"],["name":"Subject","value":"Synthetic "+id]]]]
            }
            return try JSONSerialization.data(withJSONObject: value)
        })
        let response = WorkbenchReadReply.gmailSearch(result)
        try emailExpect(response.reply.answer.contains("7 bounded headers retained; showing 5") && response.reply.answer.utf8.count < 8000 && response.reply.citations.count == 5 && response.links.count == 5 && response.reply.actions.isEmpty && response.coverage.hasPrefix("PARTIAL"), "Actual read result must disclose its displayed/retained bounds with no writes")
        var conversation = LocalWorkAssistantChat.ConversationLog()
        _ = try conversation.append(.init(question: "Search Gmail for synthetic", answer: response.reply.answer, category: response.reply.category, citations: response.reply.citations, citationLinks: response.links, coverageNotice: response.coverage))
        try emailExpect(conversation.last?.citationLinks.count == 5 && conversation.last?.coverageNotice != nil, "Read result source links/coverage must survive real transcript rebuilding")
        let empty = try await GmailAssistantSearchReader.read(query: query, validate: {}, request: { _ in Data("{}".utf8) })
        let none = WorkbenchReadReply.gmailSearch(empty)
        try emailExpect(none.reply.category == .uncertain && none.links.isEmpty && !none.reply.answer.contains("Refer to GE1"), "Unavailable result choices must not produce a misleading next action")
    }
    static func testEmailWorkflowReadHistoryBoundary() throws {
        let privateTurn = LocalWorkAssistantChat.ConversationTurn(question: "Search Gmail for private-search-phrase", answer: "Private display-only subject [GE1]", category: .importantEmail, citations: ["[GE1]"], citationLinks: ["[GE1]":URL(string: "https://mail.google.com/mail/u/0/#all/m1")!], allowsModelHistory: false)
        let ordinary = LocalWorkAssistantChat.ConversationTurn(question: "What is two plus two?", answer: "Four.", category: .general)
        var log = LocalWorkAssistantChat.ConversationLog()
        let retained = try log.append(privateTurn); try log.append(ordinary)
        try emailExpect(!retained && log.count == 2 && log.first?.answer == privateTurn.answer && log.first?.citationLinks.count == 1 && log.modelTurns == [ordinary], "Source read should stay visible and linked without implicit model permission")
        let directlyBuilt = try LocalWorkAssistantChat.conversationTranscript([privateTurn, ordinary])
        let prompt = try LocalWorkAssistantChat.prompt(question: "What should I do?", context: "", priorTurns: [privateTurn, ordinary])
        let compact = try LocalWorkAssistantChat.compactPrompt(question: "What should I do?", context: "", priorTurns: [privateTurn, ordinary])
        try emailExpect(!directlyBuilt.contains("private-search-phrase") && !prompt.contains("Private display-only subject") && !compact.contains("Private display-only subject") && directlyBuilt.contains("Four."), "Every prompt builder must omit the source read even when supplied directly")
        let appendResult = LocalWorkAssistantChat.appending(privateTurn, to: [ordinary])
        try emailExpect(!appendResult.retained && appendResult.turns == [ordinary], "Appending a display-only read cannot evict or expose ordinary history")
    }
}
