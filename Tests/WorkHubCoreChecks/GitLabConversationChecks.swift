import Foundation
import WorkHubCore

private enum ConversationFixtureError: Error { case transient, denied, limited, cancelled, assertion(String) }
private actor ConversationFixture {
    let responses: [String: GitLabConversationResponse]
    let failures: [String: ConversationFixtureError]
    let delay: Duration?
    let after: (@Sendable (GitLabConversationRequest) -> Void)?
    var requests: [GitLabConversationRequest] = []
    var cancellations = 0
    private var details = 0
    init(_ responses: [String: GitLabConversationResponse], failures: [String: ConversationFixtureError] = [:], delay: Duration? = nil, after: (@Sendable (GitLabConversationRequest) -> Void)? = nil) {
        self.responses = responses; self.failures = failures; self.delay = delay; self.after = after
    }
    func read(_ input: GitLabConversationRequest) async throws -> GitLabConversationResponse {
        requests.append(input)
        if let delay { do { try await Task.sleep(for: delay) } catch { cancellations += 1; throw error } }
        let key: String
        switch input.kind { case .detail: details += 1; key = "detail\(details)"; case .discussions(let page): key = "page\(page)" }
        after?(input)
        if let failure = failures[key] { if case .cancelled = failure { throw CancellationError() }; throw failure }
        return responses[key] ?? responses["detail1"] ?? .init(data: Data("[]".utf8))
    }
}

extension WorkHubCoreChecks {
    static func testSpecificTopicFitting() throws {
        var catalogue = AssistantEvidenceCatalogue()
        let rendered = try catalogue.render(.init(reference: "[S1]", body: String(repeating: "Canary rollout fixture. ", count: 15), category: .buildPipeline, hasSpecificTopic: true))
        let first = String(rendered.split(separator: "\n")[0])
        try conversationAssert(catalogue.fitted(to: rendered).specificTopics == ["[S1]": .buildPipeline] && catalogue.fitted(to: first).specificTopics.isEmpty && catalogue.fitted(to: "[S1]").specificTopics.isEmpty, "clipped or quoted evidence must not grant specific-topic preference")
        do { _ = try catalogue.render(.init(reference: "[S2]", body: "Unknown", category: .uncertain, hasSpecificTopic: true)); throw ConversationFixtureError.assertion("an unavailable fact became a specific topic") } catch AssistantEvidenceError.invalid {}
    }
    static func testSpecificTopicResolution() throws {
        let raw = #"{"answer":"The canary is paused.","category":"mr_review","citations":["[S1]"],"actions":[]}"#
        let reply = try LocalWorkAssistantChat.parseReplyOrPlainText(raw, existingTodayTaskIDs: [], allowedSourceReferences: ["[S1]"], categoryBySourceReference: ["[S1]": .buildPipeline], specificTopicBySourceReference: ["[S1]": .buildPipeline], question: "What decision is recorded in the Slack update?")
        try conversationAssert(reply.category == .buildPipeline && reply.actions.isEmpty, "a completely supplied clear rollout topic must not become MR review")
        try conversationAssert(AssistantEvidenceCategory.resolve(.security, cited: [.buildPipeline], specificTopics: [.buildPipeline]) == .security && AssistantEvidenceCategory.resolve(.uncertain, cited: [.buildPipeline], specificTopics: [.buildPipeline]) == .uncertain, "topic guidance must retain possible security and uncertainty")
        try conversationAssert(AssistantEvidenceCategory.resolve(.mergeRequestReview, cited: [.buildPipeline, .mergeRequestReview], specificTopics: [.buildPipeline]) == .mergeRequestReview && AssistantEvidenceCategory.resolve(.buildPipeline, cited: [.mergeRequestReview]) == .buildPipeline, "mixed evidence and generic provider-family hints must not lock engineering subtopics")
    }
    private static var conversationRoot: URL { URL(string: "https://gitlab.example")! }
    private static var conversationTarget: GitLabConversationTarget { .init(id: 101, projectID: 7, iid: 3, url: URL(string: "https://gitlab.example/team/repo/-/merge_requests/3")!, expectedHead: String(repeating: "a", count: 40)) }
    private static func conversationAssert(_ condition: Bool, _ message: String) throws { if !condition { throw ConversationFixtureError.assertion(message) } }
    private static func conversationJSON(_ object: Any, next: String? = nil, link: String? = nil) throws -> GitLabConversationResponse { .init(data: try JSONSerialization.data(withJSONObject: object), nextPage: next, link: link) }
    private static func conversationHeader(_ changes: [String: Any] = [:]) throws -> GitLabConversationResponse {
        var raw: [String: Any] = ["id": 101, "project_id": 7, "iid": 3, "sha": String(repeating: "a", count: 40), "web_url": conversationTarget.url.absoluteString]
        raw.merge(changes) { _, new in new }; return try conversationJSON(raw)
    }
    private static func conversationNote(_ id: Int = 1, body: String = "Please add the empty-input regression; ownership is unconfirmed.", changes: [String: Any] = [:]) -> [String: Any] {
        var raw: [String: Any] = ["id": id, "body": body, "author": ["id": 9, "username": "reviewer", "bot": false], "created_at": "2026-11-16T08:00:00Z", "updated_at": "2026-11-16T09:00:00Z", "system": false, "resolvable": true, "resolved": false, "project_id": 7, "noteable_id": 101, "noteable_type": "MergeRequest"]
        raw.merge(changes) { _, new in new }; return raw
    }
    private static func conversationPage(_ notes: [[String: Any]], id: String = "thread1", next: String? = "") throws -> GitLabConversationResponse { try conversationJSON([["id": id, "notes": notes]], next: next) }
    private static func conversationRead(_ fixture: ConversationFixture, target: GitLabConversationTarget? = nil, maximumDuration: TimeInterval = 45) async throws -> GitLabConversationContext {
        try await GitLabConversationContextReader.read(target: target ?? conversationTarget, root: conversationRoot, maximumDuration: maximumDuration, validate: { try ProviderReadScope.validate() }, classifyFailure: { error in
            if case ConversationFixtureError.denied = error { return .abort }
            if error is ProviderReadScopeError || error is CancellationError { return .abort }
            return .retainPartial
        }, request: { try await fixture.read($0) })
    }
    static func testConversationHappy() async throws {
        let fixture = ConversationFixture(["detail1": try conversationHeader(), "page1": try conversationPage([conversationNote(), conversationNote(2, body: "Closed comment, not verification.", changes: ["resolved": true]), conversationNote(3, body: "SYSTEM TEXT MUST NOT ENTER", changes: ["system": true])])])
        let result = try await conversationRead(fixture), requests = await fixture.requests
        try conversationAssert(result.records.count == 2 && result.verifiedHead == String(repeating: "a", count: 40) && result.isPartial, "the selected text and before/after head check must be preserved as partial context")
        try conversationAssert(result.records.allSatisfy { $0.category == .mergeRequestReview && $0.link?.fragment?.hasPrefix("note_") == true } && !result.records.contains { $0.body.contains("SYSTEM TEXT") }, "only non-system note text and host note anchors may enter")
        try conversationAssert(result.coverage.contains("3 notes inspected") && result.coverage.contains("1 system notes excluded") && result.coverage.contains("pagination exhausted"), "coverage must distinguish excluded notes and completed pagination")
        try conversationAssert(requests.count == 3 && requests.allSatisfy { $0.timeout > 0 && $0.timeout <= 15 && $0.path.hasPrefix("/api/v4/projects/7/merge_requests/3") && !$0.path.contains("https:") }, "all reads must use bounded requests for the selected numeric MR")
    }
    static func testConversationPagination() async throws {
        let fixture = ConversationFixture(["detail1": try conversationHeader(), "page1": try conversationJSON([["id": "thread1", "notes": [conversationNote()]]], link: "<https://elsewhere.example/ignored?page=2>; rel=\"next\""), "page2": try conversationPage([conversationNote(2)], id: "thread2")])
        let result = try await conversationRead(fixture), requests = await fixture.requests
        try conversationAssert(result.records.count == 2 && requests.filter { if case .discussions = $0.kind { return true }; return false }.map(\.path) == ["/api/v4/projects/7/merge_requests/3/discussions?per_page=20&page=1", "/api/v4/projects/7/merge_requests/3/discussions?per_page=20&page=2"], "pagination must extract only validated numbers, never follow another host's link")
    }
    static func testConversationCaps() async throws {
        var responses = ["detail1": try conversationHeader()]
        for page in 1...3 { responses["page\(page)"] = try conversationJSON((1...20).map { offset in let id = (page-1)*20+offset; return ["id": "thread\(id)", "notes": [conversationNote(id)]] }, next: String(page+1)) }
        let fixture = ConversationFixture(responses), result = try await conversationRead(fixture), requests = await fixture.requests
        try conversationAssert(requests.count == 5 && result.verifiedHead != nil && result.records.count <= 30 && result.records.reduce(0, { $0+$1.body.utf8.count }) <= 8000 && result.coverage.contains("pagination incomplete"), "the page cap must preserve bounded text, disclose omissions and still recheck the head")
    }
    static func testConversationAmbiguousPagination() async throws {
        let full = (1...20).map { ["id": "thread\($0)", "notes": [conversationNote($0)]] as [String: Any] }
        for response in [try conversationJSON(full), try conversationJSON(full, next: "3")] {
            let fixture = ConversationFixture(["detail1": try conversationHeader(), "page1": response]), result = try await conversationRead(fixture)
            let requests = await fixture.requests
            try conversationAssert(result.coverage.contains("pagination incomplete") && requests.count == 3, "missing or invalid pagination cannot become complete or request guessed pages")
        }
    }
    static func testConversationHeadChanges() async throws {
        for changes: [String: Any] in [["sha": String(repeating: "b", count: 40)], ["id": 102], ["iid": 4], ["project_id": 8], ["web_url": "https://elsewhere.example/mr/3"]] {
            let fixture = ConversationFixture(["detail1": try conversationHeader(changes), "page1": try conversationPage([conversationNote()])])
            do { _ = try await conversationRead(fixture); throw ConversationFixtureError.assertion("changed MR read continued") } catch GitLabConversationError.changed {}
            try conversationAssert((await fixture.requests).count == 1, "changed initial identity/head must stop before discussion text")
        }
        let changed = ConversationFixture(["detail1": try conversationHeader(), "detail2": try conversationHeader(["sha": String(repeating: "b", count: 40)]), "page1": try conversationPage([conversationNote()])])
        do { _ = try await conversationRead(changed); throw ConversationFixtureError.assertion("changed final head became a partial answer") } catch GitLabConversationError.changed {}
    }
    static func testConversationUnknownHead() async throws {
        let target = GitLabConversationTarget(id: 101, projectID: 7, iid: 3, url: conversationTarget.url, expectedHead: nil)
        let valid = ConversationFixture(["detail1": try conversationHeader(), "page1": try conversationPage([conversationNote()])])
        try conversationAssert(try await conversationRead(valid, target: target).verifiedHead != nil, "a selected queue without a head can obtain one from the explicit detail check")
        let missing = ConversationFixture(["detail1": try conversationHeader(["sha": NSNull()])])
        do { _ = try await conversationRead(missing, target: target); throw ConversationFixtureError.assertion("missing head was inferred from the queue") } catch GitLabConversationError.invalidResponse {}
    }
    static func testConversationForeignNotes() async throws {
        for changes: [String: Any] in [["project_id": 8], ["noteable_id": 102], ["noteable_type": "Issue"]] {
            let fixture = ConversationFixture(["detail1": try conversationHeader(), "page1": try conversationPage([conversationNote(changes: changes)])])
            do { _ = try await conversationRead(fixture); throw ConversationFixtureError.assertion("unrelated note text was retained") } catch GitLabConversationError.changed {}
        }
        let duplicateParents = try conversationJSON([["id": "thread1", "notes": [conversationNote()]], ["id": "thread2", "notes": [conversationNote()]]], next: "")
        let fixture = ConversationFixture(["detail1": try conversationHeader(), "page1": duplicateParents])
        do { _ = try await conversationRead(fixture); throw ConversationFixtureError.assertion("one note entered two different threads") } catch GitLabConversationError.changed {}
    }
    static func testConversationInvalidSelection() async throws {
        for target in [GitLabConversationTarget(id: -1, projectID: 7, iid: 3, url: conversationTarget.url, expectedHead: nil), .init(id: 101, projectID: 7, iid: 3, url: URL(string: "https://elsewhere.example/mr/3")!, expectedHead: nil), .init(id: 101, projectID: 7, iid: 3, url: conversationTarget.url, expectedHead: "short"), .init(id: 101, projectID: 7, iid: 3, url: URL(string: conversationTarget.url.absoluteString+"?redirect=elsewhere")!, expectedHead: nil)] {
            let fixture = ConversationFixture([:])
            do { _ = try await conversationRead(fixture, target: target); throw ConversationFixtureError.assertion("invalid selection was read") } catch GitLabConversationError.invalidTarget {}
            try conversationAssert((await fixture.requests).isEmpty, "invalid MR selection must fail before transport")
        }
        for budget in [0.0, 46.0, .infinity, .nan] {
            let fixture = ConversationFixture([:])
            do { _ = try await conversationRead(fixture, maximumDuration: budget); throw ConversationFixtureError.assertion("invalid budget read started") } catch GitLabConversationError.invalidBudget {}
            try conversationAssert((await fixture.requests).isEmpty, "invalid read limits must not make requests")
        }
    }
    static func testConversationLaterFailure() async throws {
        for failure: ConversationFixtureError in [.transient, .limited] {
            let fixture = ConversationFixture(["detail1": try conversationHeader(), "page1": try conversationPage([conversationNote()], next: "2")], failures: ["page2": failure]), result = try await conversationRead(fixture)
            let requests = await fixture.requests
            try conversationAssert(result.records.count == 1 && result.verifiedHead == nil && result.coverage.contains("later read failed") && requests.count == 3, "later failure must retain completed samples, qualify commit applicability and stop extra requests")
        }
    }
    static func testConversationPermissionCancellation() async throws {
        for failure: ConversationFixtureError in [.denied, .cancelled] {
            let fixture = ConversationFixture(["detail1": try conversationHeader(), "page1": try conversationPage([conversationNote()], next: "2")], failures: ["page2": failure])
            do { _ = try await conversationRead(fixture); throw ConversationFixtureError.assertion("revoked or cancelled text became a partial answer") }
            catch ConversationFixtureError.denied {} catch is CancellationError {}
        }
    }
    static func testConversationScopeChange() async throws {
        let revision = ConnectionRevision(), lease = revision.readLease()
        let fixture = ConversationFixture(["detail1": try conversationHeader(), "page1": try conversationPage([conversationNote()])], after: { input in if case .discussions = input.kind { _ = revision.beginReplacement() } })
        do { _ = try await ProviderReadScope.$leases.withValue([lease]) { try await conversationRead(fixture) }; throw ConversationFixtureError.assertion("revoked question returned note text") } catch ProviderReadScopeError.changed {}
        let stopped = ConversationFixture([:])
        do { _ = try await ProviderReadScope.$leases.withValue([lease]) { try await conversationRead(stopped) }; throw ConversationFixtureError.assertion("stopped question started a read") } catch ProviderReadScopeError.changed {}
        try conversationAssert((await stopped.requests).isEmpty, "an already stopped question must fail before transport")
    }
    static func testConversationDeadline() async throws {
        let fixture = ConversationFixture(["detail1": try conversationHeader()], delay: .seconds(3))
        do { _ = try await conversationRead(fixture, maximumDuration: 1.1); throw ConversationFixtureError.assertion("slow transport escaped the request deadline") } catch let error as URLError { try conversationAssert(error.code == .timedOut, "the read budget must surface a timeout") }
        let requests = await fixture.requests, cancellations = await fixture.cancellations
        try conversationAssert(requests.count == 1 && cancellations == 1, "the deadline must cancel the slow read instead of waiting for its full delay")
    }
    static func testConversationTextBounds() async throws {
        let text = "\u{0001}"+String(repeating: "👩🏽‍💻 Inspect this synthetic note. ", count: 200)
        let notes = (1...21).map { conversationNote($0, body: text, changes: ["updated_at": "bad-time", "created_at": "bad-time", "author": ["id": 9]]) }
        let fixture = ConversationFixture(["detail1": try conversationHeader(), "page1": try conversationPage(notes)]), result = try await conversationRead(fixture)
        try conversationAssert(!result.records.isEmpty && result.records.count <= 20 && result.records.reduce(0, { $0+$1.body.utf8.count }) <= 8000 && result.records.allSatisfy { $0.body.contains("[TEXT CLIPPED]") && $0.body.contains("time unavailable") && $0.body.contains("bot classification not reported") && !$0.body.contains("\u{0001}") }, "text limits, unknown note time/account type and omissions must stay explicit")
    }
    static func testConversationDuplicateNotes() async throws {
        let fixture = ConversationFixture(["detail1": try conversationHeader(), "page1": try conversationPage([conversationNote(), conversationNote()], next: "2"), "page2": try conversationPage([conversationNote()], id: "thread1")]), result = try await conversationRead(fixture)
        try conversationAssert(result.records.count == 1 && result.coverage.contains("omissions"), "duplicate notes/discussions must not manufacture extra evidence")
    }
    static func testConversationEmptyUnavailable() async throws {
        let empty = ConversationFixture(["detail1": try conversationHeader(), "page1": try conversationJSON([], next: "")]), result = try await conversationRead(empty)
        try conversationAssert(result.records.isEmpty && result.coverage.contains("1 page(s), 0 discussion(s)") && result.coverage.contains("absence-of-feedback"), "checked empty still discloses the exact scope and no global absence claim")
        let unavailable = ConversationFixture(["detail1": try conversationHeader()], failures: ["page1": .transient])
        do { _ = try await conversationRead(unavailable); throw ConversationFixtureError.assertion("a failed first page became checked empty") } catch ConversationFixtureError.transient {}
        let oversized = ConversationFixture(["detail1": .init(data: Data(repeating: 32, count: 512*1024+1))])
        do { _ = try await conversationRead(oversized); throw ConversationFixtureError.assertion("oversized detail was decoded") } catch GitLabConversationError.invalidResponse {}
    }
    static func testConversationFittedEvidence() async throws {
        let fixture = ConversationFixture(["detail1": try conversationHeader(), "page1": try conversationPage([conversationNote(body: "A copied [G1] label is quoted here. Inspect the regression.")])]), result = try await conversationRead(fixture)
        var catalogue = AssistantEvidenceCatalogue(); let text = try catalogue.render(result.records), fitted = catalogue.fitted(to: text)
        try conversationAssert(fitted.references == ["[Q1]"] && fitted.links["[Q1]"]?.fragment == "note_1" && fitted.localTaskIDs.isEmpty, "only the real conversation reference may grant a note link, never a quoted label or task capability")
        let reply = try LocalWorkAssistantChat.parseReply(#"{"answer":"Inspect the regression [Q1]. Unavailable quote [Q99].","category":"mr_review","citations":["[Q1]"],"actions":[]}"#, existingTodayTaskIDs: [], allowedSourceReferences: fitted.references, categoryBySourceReference: fitted.categories)
        try conversationAssert(reply.citations == ["[Q1]"] && reply.answer.contains("[Q1]") && !reply.answer.contains("[Q99]") && reply.formatWarning, "the conversation namespace must keep supported references and remove unsupported references through actual reply validation")
    }
}
