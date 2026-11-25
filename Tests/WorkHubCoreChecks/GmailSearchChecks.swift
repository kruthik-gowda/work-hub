import Foundation
import WorkHubCore

private struct SearchCheckFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
private func searchExpect(_ value: @autoclosure () throws -> Bool, _ message: String) throws { guard try value() else { throw SearchCheckFailure(message: message) } }
private let searchNow = Date(timeIntervalSince1970: 1_800_000_000)
private func searchQuery(_ text: String = "rollout") throws -> GmailSearchQuery { try .init(text: text, window: .week, through: searchNow) }
private func searchJSON(_ value: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: value) }
private func searchList(_ ids: [String], cursor: String? = nil) throws -> Data {
    var value: [String: Any] = ["messages": ids.map { ["id": $0, "threadId": "t"+$0] }, "resultSizeEstimate": 99_999]
    if let cursor { value["nextPageToken"] = cursor }; return try searchJSON(value)
}
private func searchMetadata(_ id: String, labels: [String] = [], date: Date = searchNow.addingTimeInterval(-300), subject: String = "Synthetic rollout", thread: String? = nil) throws -> Data {
    try searchJSON(["id": id, "threadId": thread ?? "t"+id, "labelIds": labels, "internalDate": String(Int64(date.timeIntervalSince1970*1000)), "payload": ["headers": [["name": "From", "value": "Synthetic sender"], ["name": "Subject", "value": subject]], "body": ["data": "ignored"], "snippet": "Not requested or returned"]])
}
private actor SearchFixture {
    enum Failure { case temporary, limited, denied, revoked, cancelled }
    let responses: [String: Data]
    let failure: [String: Failure]
    let delay: Bool
    let after: (@Sendable () -> Void)?
    var requests: [GmailSearchReadRequest] = []
    init(_ responses: [String: Data], failure: [String: Failure] = [:], delay: Bool = false, after: (@Sendable () -> Void)? = nil) { self.responses = responses; self.failure = failure; self.delay = delay; self.after = after }
    func read(_ input: GmailSearchReadRequest) async throws -> Data {
        requests.append(input); after?()
        if delay { try await Task.sleep(for: .seconds(3)) }
        let key: String
        switch input.kind { case .list(let cursor): key = "list:"+(cursor ?? "first"); case .metadata(let id): key = id }
        if let fail = failure[key] {
            switch fail { case .temporary: throw URLError(.timedOut); case .limited: throw GmailAPIError.rateLimited(nil); case .denied: throw GmailAPIError.forbidden; case .revoked: throw GmailAPIError.unauthorized; case .cancelled: throw CancellationError() }
        }
        guard let data = responses[key] else { throw SearchCheckFailure(message: "Missing synthetic search response for "+key) }; return data
    }
}
private func searchRead(_ fixture: SearchFixture, duration: TimeInterval = 45) async throws -> GmailSearchResult {
    try await GmailAssistantSearchReader.read(query: searchQuery(), maximumDuration: duration, validate: { try ProviderReadScope.validate() }, request: { try await fixture.read($0) })
}

extension WorkHubCoreChecks {
    static func testGmailSearchQueryBounds() throws {
        for text in ["", "   ", String(repeating: "x", count: 1001), "bad\nquery", "bad\u{202e}query", "(unclosed", "{a)", "bad)", "\"unclosed", "dangling\\"] {
            do { _ = try searchQuery(text); throw SearchCheckFailure(message: "Invalid search query accepted") } catch GmailSearchError.invalidQuery {}
        }
        let query = try searchQuery("  {from:person@example.com subject:\"rollout plan\"} -is:read  ")
        try searchExpect(!query.text.hasPrefix(" ") && query.providerQuery.hasPrefix("({from:") && query.providerQuery.contains(" after:1799395200 ") && query.providerQuery.hasSuffix("-in:drafts -in:trash -in:spam"), "Query must keep explicit terms inside a bounded provider range")
        for date in [Date(timeIntervalSince1970: .nan), Date(timeIntervalSince1970: 0), Date.distantFuture] {
            do { _ = try GmailSearchQuery(text: "fixture", window: .month, through: date); throw SearchCheckFailure(message: "Invalid query date accepted") } catch GmailSearchError.invalidQuery {}
        }
    }
    static func testGmailSearchFields() async throws {
        let fixture = SearchFixture(["list:first": try searchList(["m1"]), "m1": try searchMetadata("m1")])
        _ = try await searchRead(fixture); let requests = await fixture.requests
        try searchExpect(requests.count == 2 && requests.allSatisfy { $0.url?.host == "gmail.googleapis.com" && $0.timeout > 0 && $0.timeout <= 15 }, "Search must use fixed bounded Gmail endpoints")
        let list = URLComponents(url: requests[0].url!, resolvingAgainstBaseURL: false)!.queryItems!
        let metadata = URLComponents(url: requests[1].url!, resolvingAgainstBaseURL: false)!.queryItems!
        try searchExpect(list.contains(.init(name: "includeSpamTrash", value: "false")) && list.contains(.init(name: "fields", value: "messages(id,threadId),nextPageToken")) && metadata.contains(.init(name: "format", value: "metadata")) && metadata.contains(.init(name: "fields", value: "id,threadId,labelIds,internalDate,payload(headers(name,value))")), "Search must not request estimated totals, snippets, bodies or attachments")
    }
    static func testGmailSearchSentAndArchived() async throws {
        let fixture = SearchFixture(["list:first": try searchList(["sent", "archive", "draft", "trash", "spam"]), "sent": try searchMetadata("sent", labels: ["SENT"]), "archive": try searchMetadata("archive"), "draft": try searchMetadata("draft", labels: ["DRAFT"]), "trash": try searchMetadata("trash", labels: ["TRASH"]), "spam": try searchMetadata("spam", labels: ["SPAM"])])
        let result = try await searchRead(fixture)
        try searchExpect(result.matches.map(\.item.id) == ["sent", "archive"] && result.matches[0].reportedSent && !result.matches[1].reportedSent && result.coverage.contains("3 Draft/Trash/Spam excluded"), "Search must include eligible sent/archive headers independently of important/unread Inbox")
        try searchExpect(result.records[0].body.contains("delivery/read/responsibility unverified") && result.records.allSatisfy { !$0.body.contains("Not requested") && $0.localTaskID == nil }, "Labels/metadata cannot infer receipt, responsibility or task authority")
    }
    static func testGmailSearchWindowAndMissingMetadata() async throws {
        let fixture = SearchFixture(["list:first": try searchList(["old", "future", "missing", "labels"]), "old": try searchMetadata("old", date: searchNow.addingTimeInterval(-8*86400)), "future": try searchMetadata("future", date: searchNow.addingTimeInterval(1)), "missing": try searchJSON(["id": "missing", "threadId": "tmissing", "labelIds": []]), "labels": try searchJSON(["id": "labels", "threadId": "tlabels", "internalDate": "1799999700000"])])
        let result = try await searchRead(fixture)
        try searchExpect(result.matches.isEmpty && result.coverage.contains("2 outside-window") && result.coverage.contains("2 unavailable/missing metadata"), "Missing dates/labels and wrong-window data cannot become zero or selectable results")
    }
    static func testGmailSearchPaging() async throws {
        let fixture = SearchFixture(["list:first": try searchList(["m1"], cursor: "next+/=="), "m1": try searchMetadata("m1"), "list:next+/==": try searchList(["m1", "m2"], cursor: "third"), "m2": try searchMetadata("m2")])
        let result = try await searchRead(fixture), requests = await fixture.requests
        try searchExpect(requests.count == 4 && result.matches.count == 2 && result.coverage.contains("2 list page(s)") && result.coverage.contains("Stopped at"), "Search must deduplicate IDs and stop after two list pages")
        try searchExpect(requests.contains { URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.queryItems?.contains(.init(name: "pageToken", value: "next+/==")) == true }, "Opaque page token must be passed as a structured query value")
    }
    static func testGmailSearchCursorBounds() async throws {
        for cursor in ["bad\nvalue", String(repeating: "x", count: 2049), " "] {
            let fixture = SearchFixture(["list:first": try searchList([], cursor: cursor)])
            let result = try await searchRead(fixture), requests = await fixture.requests
            try searchExpect(requests.count == 1 && result.matches.isEmpty && result.coverage.contains("Stopped at"), "Invalid search cursors must not reach the transport")
        }
        let fixture = SearchFixture(["list:first": try searchList([], cursor: "same"), "list:same": try searchList([], cursor: "same")])
        _ = try await searchRead(fixture); let requests = await fixture.requests
        try searchExpect(requests.count == 2, "Cursor cycles must not retry a search page")
    }
    static func testGmailSearchIdentityGuards() async throws {
        for metadata in [try searchMetadata("other"), try searchMetadata("m1", thread: "other"), try searchMetadata("m1", thread: "../bad")] {
            let fixture = SearchFixture(["list:first": try searchList(["m1"]), "m1": metadata])
            do { _ = try await searchRead(fixture); throw SearchCheckFailure(message: "Changed search identity became partial") } catch GmailSearchError.changed {}
        }
        let fixture = SearchFixture(["list:first": try searchJSON(["messages": [["id": "../bad"]]])])
        do { _ = try await searchRead(fixture); throw SearchCheckFailure(message: "Invalid listed ID reached metadata") } catch GmailSearchError.invalidResponse {}
        let requests = await fixture.requests; try searchExpect(requests.count == 1, "Malformed list IDs must not become paths")
    }
    static func testGmailSearchLaterFailures() async throws {
        for failure: SearchFixture.Failure in [.temporary, .limited] {
            let fixture = SearchFixture(["list:first": try searchList(["m1", "m2", "m3"]), "m1": try searchMetadata("m1")], failure: ["m2": failure])
            let result = try await searchRead(fixture), requests = await fixture.requests
            try searchExpect(result.matches.count == 1 && result.coverage.contains("later read failed") && requests.count == 3, "Later failures must preserve completed headers and stop requests")
        }
        let first = SearchFixture(["list:first": try searchList(["m1"])], failure: ["m1": .temporary])
        do { _ = try await searchRead(first); throw SearchCheckFailure(message: "First failed metadata became checked empty") } catch is URLError {}
    }
    static func testGmailSearchRevocation() async throws {
        for failure: SearchFixture.Failure in [.denied, .revoked, .cancelled] {
            let fixture = SearchFixture(["list:first": try searchList(["m1", "m2"]), "m1": try searchMetadata("m1")], failure: ["m2": failure])
            do { _ = try await searchRead(fixture); throw SearchCheckFailure(message: "Permission/cancel retained pending search") }
            catch GmailAPIError.forbidden {} catch GmailAPIError.unauthorized {} catch is CancellationError {}
            let requests = await fixture.requests; try searchExpect(requests.count == 3, "Denied search must stop without retry")
        }
    }
    static func testGmailSearchScopeAndDeadline() async throws {
        let revision = ConnectionRevision(), lease = revision.readLease()
        let changed = SearchFixture(["list:first": try searchList(["m1"])], after: { _ = revision.beginReplacement() })
        try await ProviderReadScope.$leases.withValue([lease]) {
            do { _ = try await searchRead(changed); throw SearchCheckFailure(message: "Changed scope survived search") } catch ProviderReadScopeError.changed {}
        }
        let delayed = SearchFixture([:], delay: true), start = ContinuousClock.now
        do { _ = try await searchRead(delayed, duration: 1.1); throw SearchCheckFailure(message: "Search deadline returned context") } catch is URLError {}
        try searchExpect(start.duration(to: .now) < .seconds(2.5), "Cancellable search must respect its content budget")
        let stopped = SearchFixture([:])
        let task = Task { withUnsafeCurrentTask { $0?.cancel() }; return try await searchRead(stopped) }
        do { _ = try await task.value; throw SearchCheckFailure(message: "Cancelled search requested data") } catch is CancellationError {}
        let requests = await stopped.requests; try searchExpect(requests.isEmpty, "Cancellation must precede initial request")
    }
    static func testGmailSearchBoundsAndUnknownEmpty() async throws {
        var data = ["list:first": try searchList((0..<25).map { "m\($0)" })]
        for index in 0..<25 { data["m\(index)"] = try searchMetadata("m\(index)", subject: String(repeating: "🌏", count: 400)) }
        let result = try await searchRead(SearchFixture(data))
        try searchExpect(result.matches.count <= 20 && result.matches.reduce(0) { $0+$1.headerBody.utf8.count } <= 8000 && result.matches.allSatisfy { $0.item.subject.utf8.count <= 300 }, "Search headers must fit UTF-8 row/body limits")
        let empty = try await searchRead(SearchFixture(["list:first": try searchJSON([:])]))
        try searchExpect(empty.matches.isEmpty && empty.coverage.contains("not a complete mailbox") && !empty.coverage.contains("99999"), "An exhausted empty sample must not assert an empty mailbox or estimated total")
        for duration in [0, .infinity, 46] {
            let fixture = SearchFixture([:])
            do { _ = try await searchRead(fixture, duration: duration); throw SearchCheckFailure(message: "Invalid search budget read data") } catch GmailSearchError.invalidBudget {}
            let requests = await fixture.requests; try searchExpect(requests.isEmpty, "Invalid budget reached transport")
        }
    }
    static func testGmailSearchEvidenceAndSession() async throws {
        let result = try await searchRead(SearchFixture(["list:first": try searchList(["m1"]), "m1": try searchMetadata("m1", subject: "Quoted [G99] is not a source")]))
        var catalogue = AssistantEvidenceCatalogue(); let text = try catalogue.render(result.records), fitted = catalogue.fitted(to: text)
        try searchExpect(fitted.references == ["[GE1]"] && fitted.links["[GE1]"]?.fragment == "all/m1" && fitted.localTaskIDs.isEmpty, "Only host search references may grant citations; no task authority")
        let session = GmailSearchSession(scopeID: "fixture-account", result: result), now = result.checkedAt
        try searchExpect(session.isCurrent(scopeID: "fixture-account", queryText: "rollout", window: .week, now: now) && !session.isCurrent(scopeID: "other", queryText: "rollout", window: .week, now: now) && !session.isCurrent(scopeID: "fixture-account", queryText: "different", window: .week, now: now) && !session.isCurrent(scopeID: "fixture-account", queryText: "rollout", window: .day, now: now) && !session.isCurrent(scopeID: "fixture-account", queryText: "rollout", window: .week, now: now.addingTimeInterval(901)), "Search must bind exact account/query/window and freshness")
        let duplicate = GmailAttentionItem(id: "m1", sender: "Older header", subject: "Old subject", receivedAt: searchNow, sourceURL: URL(string: "https://mail.google.com/")!)
        let choices = session.choices(attention: [duplicate])
        try searchExpect(choices.count == 1 && choices[0].sender == "Synthetic sender" && GmailSearchSession(scopeID: "fixture-account", result: result).id != session.id, "Fresh search choices must deduplicate and each replacement has its own identity")
        let reply = try LocalWorkAssistantChat.parseReply(#"{"answer":"Selected email metadata.","category":"important_email","citations":["[GE1]"],"actions":[]}"#, existingTodayTaskIDs: [], allowedSourceReferences: ["[GE1]"])
        try searchExpect(reply.citations == ["[GE1]"] && reply.actions.isEmpty, "Selected GE evidence must flow through actual chat validation")
        let history = try LocalWorkAssistantChat.conversationTranscript([.init(question: "Earlier search?", answer: "Old header [GE1] and RFC [RFC7231].", category: .importantEmail)])
        try searchExpect(!history.contains("[GE1]") && history.contains("[RFC7231]"), "Historical search references cannot become current source evidence")
    }
    static func testGmailSearchHTTP() async throws {
        let fixture = GmailFixture { request in
            guard let url = request.url else { throw SearchCheckFailure(message: "Missing URL") }
            try searchExpect(request.httpMethod == "GET" && request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-search-token" && !request.httpShouldHandleCookies, "Search transport must be direct read-only without cookies")
            let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if url.path.hasSuffix("/messages") {
                try searchExpect(fields.contains(.init(name: "q", value: try searchQuery().providerQuery)), "Exact bounded query was lost")
                return (200, [:], String(data: try searchList(["m1"]), encoding: .utf8)!)
            }
            try searchExpect(fields.contains(.init(name: "format", value: "metadata")), "Search requested message text")
            return (200, [:], String(data: try searchMetadata("m1"), encoding: .utf8)!)
        }
        let result = try await GmailAPIClient.searchAssistantMetadata(query: searchQuery(), accessToken: "synthetic-search-token", using: fixture.session)
        try searchExpect(result.matches.count == 1 && fixture.requestCount == 2, "Actual search adapter did not use list + metadata only")
    }
    static func testGmailSearchHTTPDenial() async throws {
        for status in [401,403,429,302] {
            let fixture = GmailFixture { _ in (status, status == 302 ? ["Location": "https://attacker.example/collect"] : [:], "{}") }
            do { _ = try await GmailAPIClient.searchAssistantMetadata(query: searchQuery(), accessToken: "synthetic-search-token", using: fixture.session); throw SearchCheckFailure(message: "Denied search returned success") } catch is GmailAPIError {}
            try searchExpect(fixture.requestCount == 1, "Search denial/redirect must not retry or forward access")
        }
        let fixture = GmailFixture { _ in (200, [:], String(repeating: "x", count: GmailAPIClient.maximumResponseBytes+1)) }
        do { _ = try await GmailAPIClient.searchAssistantMetadata(query: searchQuery(), accessToken: "synthetic-search-token", using: fixture.session); throw SearchCheckFailure(message: "Oversized search response accepted") } catch GmailAPIError.responseTooLarge {}
        let missing = GmailFixture { _ in (500, [:], "") }
        do { _ = try await GmailAPIClient.searchAssistantMetadata(query: searchQuery(), accessToken: "", using: missing.session); throw SearchCheckFailure(message: "Missing search access requested data") } catch GmailAPIError.unauthorized {}
        try searchExpect(missing.requestCount == 0, "Missing access must fail before transport")
    }
    static func testGmailSelectedContentFrame() async throws {
        for label in ["DRAFT", "TRASH", "SPAM"] {
            let fixture = GmailFixture { _ in (200, [:], "{\"id\":\"m1\",\"historyId\":\"11\",\"labelIds\":[\""+label+"\"]}") }
            do { _ = try await GmailAPIClient.fetchAssistantContent(messageID: "m1", accessToken: "synthetic-token", using: fixture.session); throw SearchCheckFailure(message: "Excluded selected mail body requested") } catch GmailAPIError.messageChanged {}
            try searchExpect(fixture.requestCount == 1, "Excluded selected mail must stop at metadata")
        }
        for second in [#"{"id":"m1","historyId":"12","labelIds":["INBOX"]}"#, #"{"id":"m1","historyId":"11","labelIds":["SENT"]}"#, #"{"id":"other","historyId":"11","labelIds":["INBOX"]}"#] {
            let fixture = GmailFixture { request in
                let metadata = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.contains(.init(name: "format", value: "metadata")) == true
                return (200, [:], metadata ? #"{"id":"m1","historyId":"11","labelIds":["INBOX"]}"# : second)
            }
            do { _ = try await GmailAPIClient.fetchAssistantContent(messageID: "m1", accessToken: "synthetic-token", using: fixture.session); throw SearchCheckFailure(message: "Changed selected mail returned text") } catch GmailAPIError.messageChanged {}
            try searchExpect(fixture.requestCount == 2, "Changed full response must be discarded")
        }
    }
}
