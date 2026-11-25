import Foundation
import WorkHubCore

private struct PagingFailure: Error { let detail: String }
private func pExpect(_ condition: @autoclosure () throws -> Bool, _ detail: String) throws { guard try condition() else { throw PagingFailure(detail: detail) } }
private let pStart = Date(timeIntervalSince1970: 1000), pEnd = Date(timeIntervalSince1970: 2000)
private let pRoot = "1100.000001"
private func pKey(_ method: String = "conversations.history", _ channel: String = "C1", _ cursor: String? = nil) -> String { method+"|"+channel+"|"+(cursor ?? "first") }
private func pBody(_ messages: [[String: Any]] = [], cursor: String? = nil, more: Bool = false) throws -> String {
    var value: [String: Any] = ["ok": true, "messages": messages, "has_more": more]
    if let cursor { value["response_metadata"] = ["next_cursor": cursor] }
    return String(data: try JSONSerialization.data(withJSONObject: value), encoding: .utf8)!
}
private func pMessage(_ timestamp: String, _ text: String, parent: String? = nil, replies: Int? = nil) -> [String: Any] {
    var value: [String: Any] = ["ts": timestamp, "text": text, "user": "U2"]
    if let parent { value["thread_ts"] = parent }; if let replies { value["reply_count"] = replies }; return value
}
private actor Pager {
    let pages: [String: String]
    let delay: Bool
    let after: (@Sendable (SlackContextReadRequest) throws -> Void)?
    var calls: [SlackContextReadRequest] = []
    init(_ pages: [String: String] = [:], delay: Bool = false, after: (@Sendable (SlackContextReadRequest) throws -> Void)? = nil) { self.pages = pages; self.delay = delay; self.after = after }
    func read(_ request: SlackContextReadRequest) async throws -> SlackConversationReadPage {
        calls.append(request); try after?(request)
        if delay { try await Task.sleep(for: .seconds(3)) }
        let body = pages[pKey(request.method.rawValue, request.channelID, request.cursor)] ?? "{\"ok\":true,\"messages\":[],\"has_more\":false}"
        return try JSONDecoder().decode(SlackConversationReadPage.self, from: Data(body.utf8))
    }
}
private func pRead(_ pager: Pager, ids: [String] = ["C1"], duration: TimeInterval = 55) async throws -> SlackAssistantContext {
    try await SlackConversationContextReader.read(conversations: ids.map { .init(id: $0, label: "Synthetic "+$0) }, teamID: "T1", userID: "U1", aliases: [], directMessage: false, since: pStart, through: pEnd, maximumDuration: duration, validate: { try ProviderReadScope.validate() }, classifyFailure: { error in error is ProviderReadScopeError ? .abort : .skip }, request: { try await pager.read($0) })
}

extension WorkHubCoreChecks {
    static func testSlackPagingWindows() throws {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let now = Date(timeIntervalSince1970: 1_794_168_000)
        try pExpect(SlackAssistantWindow.today.start(now: now, calendar: calendar) == calendar.startOfDay(for: now), "Today must use the selected Mac calendar")
        try pExpect(now.timeIntervalSince(SlackAssistantWindow.last24Hours.start(now: now, calendar: calendar)) == 86400 && now.timeIntervalSince(SlackAssistantWindow.last7Days.start(now: now, calendar: calendar)) == 7*86400, "Rolling windows must remain exact elapsed durations across DST")
    }
    static func testSlackPagingFields() throws {
        let request = SlackContextReadRequest(method: .replies, channelID: "D1", root: pRoot, since: pStart, through: pEnd, timeout: 15, cursor: "next+/==")
        try pExpect(request.fields.contains(.init(name: "cursor", value: "next+/==")) && request.fields.contains(.init(name: "limit", value: "15")) && request.fields.contains(.init(name: "ts", value: pRoot)) && request.fields.contains(.init(name: "latest", value: "2000.0")), "Cursor pages must retain exact root, bounds and page size")
    }
    static func testSlackPagingRoundRobin() async throws {
        let pager = Pager([
            pKey(): try pBody([pMessage("1100.000001", "First channel")], cursor: "C1next", more: true),
            pKey("conversations.history", "C2"): try pBody([pMessage("1200.000001", "Second channel")], cursor: "C2next", more: true),
            pKey("conversations.history", "C1", "C1next"): try pBody([pMessage("1300.000001", "Deeper first channel")]),
            pKey("conversations.history", "C2", "C2next"): try pBody([pMessage("1400.000001", "Deeper second channel")])
        ])
        let result = try await pRead(pager, ids: ["C1", "C2"]), calls = await pager.calls
        try pExpect(calls.map(\.channelID) == ["C1", "C2", "C1", "C2"] && calls.map(\.cursor) == [nil, nil, "C1next", "C2next"] && result.records.count == 4 && result.coverage.contains("4 history pages succeeded"), "Busy channels must not consume deeper pages before others are sampled")
    }
    static func testSlackPagingCaps() async throws {
        let pager = Pager([pKey(): try pBody([pMessage("1100.000001", "one")], cursor: "two", more: true), pKey("conversations.history", "C1", "two"): try pBody([pMessage("1200.000001", "two")], cursor: "three", more: true), pKey("conversations.history", "C1", "three"): try pBody([pMessage("1300.000001", "three")], cursor: "four", more: true)])
        let result = try await pRead(pager), calls = await pager.calls
        try pExpect(calls.count == 3 && result.records.count == 3 && result.isPartial, "Per-conversation history must stop at three pages")
        let many = Pager(), sample = try await pRead(many, ids: (0..<61).map { "C\($0)" }), manyCalls = await many.calls
        try pExpect(manyCalls.count == 60 && sample.coverage.contains("60/61 selected") && sample.coverage.contains("history request cap reached"), "Selected channels must not become an unbounded global read")
    }
    static func testSlackPagingCursorValidation() async throws {
        for cursor in ["bad\nvalue", String(repeating: "x", count: 2049), " "] {
            let pager = Pager([pKey(): try pBody([pMessage("1100.000001", "Kept source")], cursor: cursor, more: true)])
            let result = try await pRead(pager), calls = await pager.calls
            try pExpect(calls.count == 1 && result.records.count == 1 && result.isPartial, "Invalid opaque cursor must not reach the next transport request")
        }
        let pager = Pager([pKey(): try pBody(cursor: "cycle", more: true), pKey("conversations.history", "C1", "cycle"): try pBody(cursor: "cycle", more: true)])
        _ = try await pRead(pager); let calls = await pager.calls
        try pExpect(calls.count == 2, "A repeated cursor must not repeat a page")
    }
    static func testSlackPagingReplies() async throws {
        let pager = Pager([
            pKey(): try pBody([pMessage(pRoot, "History parent", replies: 3)]),
            pKey("conversations.replies"): try pBody([pMessage(pRoot, "Current parent", replies: 3), pMessage("1200.000001", "First reply", parent: pRoot)], cursor: "next", more: true),
            pKey("conversations.replies", "C1", "next"): try pBody([pMessage("1300.000001", "Continuation reply", parent: pRoot)], cursor: "last", more: true),
            pKey("conversations.replies", "C1", "last"): try pBody([pMessage("1400.000001", "Last reply", parent: pRoot)])
        ])
        let result = try await pRead(pager), calls = await pager.calls
        try pExpect(calls.count == 4 && result.records.count == 4 && result.text.contains("Continuation reply") && result.text.contains("Current parent") && !result.text.contains("History parent") && result.coverage.contains("3 thread pages succeeded"), "Thread continuation must accept verified replies without requiring the root on every page")
        try pExpect(result.links.values.allSatisfy { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.contains(.init(name: "thread_ts", value: pRoot)) == true }, "Each paged thread record needs its own exact thread link")
    }
    static func testSlackPagingWrongContinuation() async throws {
        for message in [pMessage("1300.000001", "Wrong parent", parent: "1500.000001"), pMessage(pRoot, "Wrong root parent", parent: "1500.000001")] {
            let pager = Pager([pKey(): try pBody([pMessage(pRoot, "Known parent", replies: 2)]), pKey("conversations.replies"): try pBody([pMessage(pRoot, "Known parent", replies: 2), pMessage("1200.000001", "Known reply", parent: pRoot)], cursor: "next", more: true), pKey("conversations.replies", "C1", "next"): try pBody([message])])
            let result = try await pRead(pager)
            try pExpect(result.records.count == 2 && result.text.contains("Known reply") && !result.text.contains("Wrong") && result.coverage.contains("1 thread reads unavailable"), "An invalid continuation must not contaminate completed thread pages")
        }
    }
    static func testSlackPagingReplyBounds() async throws {
        let pager = Pager([pKey(): try pBody([pMessage(pRoot, "Parent", replies: 100)]), pKey("conversations.replies"): try pBody([pMessage(pRoot, "Parent", replies: 100)], cursor: "one", more: true), pKey("conversations.replies", "C1", "one"): try pBody([pMessage(pRoot, "Repeated parent"), pMessage("1200.000001", "Reply", parent: pRoot)], cursor: "two", more: true), pKey("conversations.replies", "C1", "two"): try pBody([pMessage("1200.000001", "Reply", parent: pRoot)], cursor: "three", more: true)])
        let result = try await pRead(pager), calls = await pager.calls
        try pExpect(calls.count == 4 && result.records.count == 2 && result.isPartial && result.coverage.contains("3 thread pages succeeded"), "Reply caps and duplicate timestamps must stay bounded")
    }
    static func testSlackPagingRateAndRevocation() async throws {
        for error in ["ratelimited", "missing_scope", "token_revoked"] {
            let pager = Pager([pKey(): try pBody([pMessage(pRoot, "Completed sample")], cursor: "next", more: true), pKey("conversations.history", "C1", "next"): "{\"ok\":false,\"error\":\""+error+"\"}"])
            if error == "ratelimited" { let result = try await pRead(pager); try pExpect(result.records.count == 1 && result.coverage.contains("stopped at a service or time limit"), "Rate limits must retain completed pages without retries") }
            else { do { _ = try await pRead(pager); throw PagingFailure(detail: "Revoked paging returned context") } catch SlackContextSampleError.permission {} }
            let calls = await pager.calls; try pExpect(calls.count == 2, "No requests after denial/rate limiting")
        }
    }
    static func testSlackPagingScopeAndCancel() async throws {
        let revision = ConnectionRevision(), lease = revision.readLease()
        let pager = Pager([pKey(): try pBody(cursor: "next", more: true)], after: { input in if input.cursor != nil { _ = revision.beginReplacement() } })
        try await ProviderReadScope.$leases.withValue([lease]) {
            do { _ = try await pRead(pager); throw PagingFailure(detail: "Scope change survived paging") } catch ProviderReadScopeError.changed {}
        }
        let cancelled = Pager([pKey(): try pBody(cursor: "next", more: true)], after: { input in if input.cursor != nil { throw CancellationError() } })
        do { _ = try await pRead(cancelled); throw PagingFailure(detail: "Cancellation became partial") } catch is CancellationError {}
        let calls = await cancelled.calls; try pExpect(calls.count == 2, "Cancellation must stop pagination")
    }
    static func testSlackPagingDeadline() async throws {
        let pager = Pager(delay: true), start = ContinuousClock.now
        let result = try await pRead(pager, duration: 1.1), calls = await pager.calls
        try pExpect(start.duration(to: .now) < .seconds(2.5) && calls.count == 1 && result.records.isEmpty && result.coverage.contains("1 history reads unavailable"), "A slow cancellable read must respect the total content budget")
        for duration in [0, .infinity, 56] {
            let invalid = Pager()
            do { _ = try await pRead(invalid, duration: duration); throw PagingFailure(detail: "Invalid budget read Slack") } catch SlackContextSampleError.invalidBudget {}
            let calls = await invalid.calls; try pExpect(calls.isEmpty, "Invalid budget reached transport")
        }
    }
    static func testSlackPagingPageOverflow() async throws {
        let messages = (0..<16).map { pMessage("\(1100+$0).000001", "Message \($0)") }
        let pager = Pager([pKey(): try pBody(messages)])
        let result = try await pRead(pager)
        try pExpect(result.records.count == 15 && !result.records.contains { $0.body.contains("Message 15\n") } && result.isPartial, "Oversized pages must retain only the disclosed 15-message prefix")
    }
}
