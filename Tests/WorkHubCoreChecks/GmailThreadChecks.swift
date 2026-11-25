import Foundation
import WorkHubCore

private enum MailThreadFixtureError: Error { case assertion(String), temporary, limited, denied, unauthorized, mismatch, cancelled }
private actor MailThreadFixture {
    let bodies: [String: Data]
    let failures: [String: MailThreadFixtureError]
    let delay: Duration?
    let after: (@Sendable (GmailThreadReadRequest) -> Void)?
    var requests: [GmailThreadReadRequest] = []
    var cancellations = 0
    private var metadataReads = 0
    init(_ bodies: [String: Data], failures: [String: MailThreadFixtureError] = [:], delay: Duration? = nil, after: (@Sendable (GmailThreadReadRequest) -> Void)? = nil) { self.bodies = bodies; self.failures = failures; self.delay = delay; self.after = after }
    func read(_ input: GmailThreadReadRequest) async throws -> Data {
        requests.append(input)
        if let delay { do { try await Task.sleep(for: delay) } catch { cancellations += 1; throw error } }
        let key: String
        switch input.kind { case .metadata: metadataReads += 1; key = "metadata\(metadataReads)"; case .message(let id): key = id }
        after?(input)
        if let failure = failures[key] {
            switch failure {
            case .limited: throw GmailAPIError.rateLimited(nil)
            case .denied: throw GmailAPIError.forbidden
            case .unauthorized: throw GmailAPIError.unauthorized
            case .mismatch: throw GmailAPIError.accountMismatch
            case .cancelled: throw CancellationError()
            default: throw failure
            }
        }
        if let value = bodies[key] { return value }
        if case .metadata = input.kind, let initial = bodies["metadata1"] { return initial }
        throw GmailAPIError.http(404)
    }
}

extension WorkHubCoreChecks {
    private static var mailThreadTarget: GmailThreadTarget { .init(messageID: "m1", threadID: "t1") }
    private static func mailAssert(_ condition: Bool, _ message: String) throws { if !condition { throw MailThreadFixtureError.assertion(message) } }
    private static func mailJSON(_ object: Any) throws -> Data { try JSONSerialization.data(withJSONObject: object) }
    private static func mailEncoded(_ value: String) -> String { Data(value.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    private static func mailMember(_ id: String = "m1", labels: [String] = ["INBOX"], date: String = "1000", thread: String = "t1") -> [String: Any] {
        ["id": id, "threadId": thread, "labelIds": labels, "internalDate": date, "payload": ["headers": [["name": "From", "value": "Fixture sender"], ["name": "Subject", "value": "Fixture subject"]]]]
    }
    private static func mailState(_ members: [[String: Any]], history: String = "10", thread: String = "t1") throws -> Data { try mailJSON(["id": thread, "historyId": history, "messages": members]) }
    private static func mailBody(_ id: String = "m1", text: String = "Please inspect the synthetic report; ownership is unconfirmed.", labels: [String] = ["INBOX"], thread: String = "t1", mime: String = "text/plain") throws -> Data {
        try mailJSON(["id": id, "threadId": thread, "labelIds": labels, "payload": ["mimeType": mime, "body": ["data": mailEncoded(text)]]])
    }
    private static func mailRead(_ fixture: MailThreadFixture, target: GmailThreadTarget? = nil, duration: TimeInterval = 45) async throws -> GmailThreadAssistantContext {
        try await GmailThreadContextReader.read(target: target ?? mailThreadTarget, maximumDuration: duration, validate: { try ProviderReadScope.validate() }, request: { try await fixture.read($0) })
    }
    static func testEmailThreadHappy() async throws {
        let fixture = MailThreadFixture(["metadata1": try mailState([mailMember(), mailMember("m2", labels: ["SENT"], date: "2000")]), "m1": try mailBody(), "m2": try mailBody("m2", labels: ["SENT"])])
        let result = try await mailRead(fixture), requests = await fixture.requests
        try mailAssert(result.historyVerified && result.isPartial && result.records.count == 2 && result.records[0].body.hasPrefix("Chosen email") && result.records[1].body.contains("provider SENT label"), "chosen email and sent member must remain distinct with qualified provider state")
        try mailAssert(result.records.map(\.reference) == ["[E1]", "[E2]"] && result.records[0].link?.fragment == "all/m1" && requests.count == 4, "thread reads must retain per-message references/links and check history before and after")
        try mailAssert(requests.allSatisfy { $0.url?.host == "gmail.googleapis.com" && $0.timeout > 0 && $0.timeout <= 15 && !$0.url!.path.contains("attachments") && !$0.url!.path.contains("history") }, "thread context may request only fixed Gmail read paths within a deadline")
    }
    static func testEmailThreadSelectionCaps() async throws {
        var members = (1...12).map { mailMember("m\($0)", date: String($0*1000)) }
        members += [mailMember("draft", labels: ["DRAFT"]), mailMember("trash", labels: ["TRASH"]), mailMember("spam", labels: ["SPAM"])]
        var bodies = ["metadata1": try mailState(members)]
        for i in 1...12 { bodies["m\(i)"] = try mailBody("m\(i)", text: "Short body \(i)") }
        let fixture = MailThreadFixture(bodies), result = try await mailRead(fixture), requests = await fixture.requests
        let readIDs = requests.compactMap { input -> String? in if case .message(let id) = input.kind { return id }; return nil }
        try mailAssert(readIDs.count == 10 && readIDs.first == "m1" && Set(readIDs) == Set(["m1"]+(4...12).map { "m\($0)" }) && result.coverage.contains("3 Draft/Trash/Spam members excluded"), "the explicit anchor must survive the cap while excluded mail is never requested")
    }
    static func testEmailThreadChangedFrame() async throws {
        for state in [try mailState([mailMember()], thread: "other"), try mailState([mailMember(thread: "other")]), try mailState([mailMember("m2")]), try mailState([mailMember(labels: ["DRAFT"])])] {
            let fixture = MailThreadFixture(["metadata1": state])
            do { _ = try await mailRead(fixture); throw MailThreadFixtureError.assertion("changed thread selection read bodies") } catch GmailThreadError.changed {}
            try mailAssert((await fixture.requests).count == 1, "unrelated or excluded selected email must stop at metadata")
        }
    }
    static func testEmailThreadInvalidMetadata() async throws {
        for state in [try mailJSON(["id": "t1", "messages": [mailMember()]]), try mailState([mailMember()], history: "not-a-version"), try mailState([]), try mailState([mailMember(), mailMember()])] {
            let fixture = MailThreadFixture(["metadata1": state])
            do { _ = try await mailRead(fixture); throw MailThreadFixtureError.assertion("invalid thread metadata became known empty") } catch GmailThreadError.invalidResponse {}
            try mailAssert((await fixture.requests).count == 1, "missing version, empty/missing anchor and duplicate identities must not fetch bodies")
        }
    }
    static func testEmailThreadChangedHistory() async throws {
        for final in [try mailState([mailMember()], history: "11"), try mailState([mailMember(), mailMember("new")]), try mailState([mailMember(labels: ["INBOX", "SENT"])])] {
            let fixture = MailThreadFixture(["metadata1": try mailState([mailMember()]), "m1": try mailBody(), "metadata2": final])
            do { _ = try await mailRead(fixture); throw MailThreadFixtureError.assertion("changed final version/membership/labels became a partial answer") } catch GmailThreadError.changed {}
        }
    }
    static func testEmailThreadChangedBody() async throws {
        for body in [try mailBody("other"), try mailBody(thread: "other"), try mailBody(labels: ["DRAFT"]), try mailBody(labels: ["INBOX", "SENT"])] {
            let fixture = MailThreadFixture(["metadata1": try mailState([mailMember()]), "m1": body])
            do { _ = try await mailRead(fixture); throw MailThreadFixtureError.assertion("wrong message/thread/label body was included") } catch GmailThreadError.changed {}
        }
    }
    static func testEmailThreadLaterFailure() async throws {
        for failure: MailThreadFixtureError in [.temporary, .limited] {
            let fixture = MailThreadFixture(["metadata1": try mailState([mailMember(), mailMember("m2")]), "m1": try mailBody()], failures: ["m2": failure])
            let result = try await mailRead(fixture), requests = await fixture.requests
            try mailAssert(result.records.count == 1 && !result.historyVerified && result.coverage.contains("later read failed") && requests.count == 3, "later failure must retain completed text, qualify history and stop further reads")
        }
    }
    static func testEmailThreadPermission() async throws {
        for failure: MailThreadFixtureError in [.denied, .unauthorized, .mismatch, .cancelled] {
            let fixture = MailThreadFixture(["metadata1": try mailState([mailMember(), mailMember("m2")]), "m1": try mailBody()], failures: ["m2": failure])
            do { _ = try await mailRead(fixture); throw MailThreadFixtureError.assertion("rejected/cancelled grant retained body text") }
            catch GmailAPIError.forbidden {} catch GmailAPIError.unauthorized {} catch GmailAPIError.accountMismatch {} catch is CancellationError {}
        }
    }
    static func testEmailThreadRevoked() async throws {
        let revision = ConnectionRevision(), lease = revision.readLease()
        let fixture = MailThreadFixture(["metadata1": try mailState([mailMember()]), "m1": try mailBody()], after: { input in if case .message = input.kind { _ = revision.beginReplacement() } })
        do { _ = try await ProviderReadScope.$leases.withValue([lease]) { try await mailRead(fixture) }; throw MailThreadFixtureError.assertion("replaced scope returned body text") } catch ProviderReadScopeError.changed {}
        let stopped = MailThreadFixture([:])
        do { _ = try await ProviderReadScope.$leases.withValue([lease]) { try await mailRead(stopped) }; throw MailThreadFixtureError.assertion("already stopped question read metadata") } catch ProviderReadScopeError.changed {}
        try mailAssert((await stopped.requests).isEmpty, "stopped questions must fail before transport")
    }
    static func testEmailThreadDeadline() async throws {
        let fixture = MailThreadFixture(["metadata1": try mailState([mailMember()])], delay: .seconds(3))
        do { _ = try await mailRead(fixture, duration: 1.1); throw MailThreadFixtureError.assertion("slow thread read escaped deadline") } catch let error as URLError { try mailAssert(error.code == .timedOut, "deadline must report timeout") }
        let requests = await fixture.requests, cancellations = await fixture.cancellations
        try mailAssert(requests.count == 1 && cancellations == 1, "deadline must cancel its delayed transport")
    }
    static func testEmailThreadMissingPlain() async throws {
        let fixture = MailThreadFixture(["metadata1": try mailState([mailMember(date: "bad")]), "m1": try mailBody(text: "HTML MUST NOT ENTER", mime: "text/html")]), result = try await mailRead(fixture)
        try mailAssert(result.records.count == 1 && result.records[0].body.contains("Plain text unavailable") && result.records[0].body.contains("message time unavailable") && !result.records[0].body.contains("HTML MUST NOT ENTER") && result.coverage.contains("1 had no permitted plain text"), "missing body/time must remain unavailable instead of being rendered or inferred")
    }
    static func testEmailThreadTextBounds() async throws {
        var responses = ["metadata1": try mailState((1...10).map { mailMember("m\($0)", date: String($0*1000)) })]
        for i in 1...10 { responses["m\(i)"] = try mailBody("m\(i)", text: String(repeating: "👩🏽‍💻 Synthetic paragraph. ", count: 300)) }
        let result = try await mailRead(MailThreadFixture(responses))
        try mailAssert(!result.records.isEmpty && result.records.reduce(0, { $0+$1.body.utf8.count }) <= 8000 && result.records.allSatisfy { $0.body.contains("[PARTIAL TEXT]") } && result.coverage.contains("message/text omissions"), "thread preview must bound UTF-8 text and disclose omitted bodies")
    }
    static func testEmailThreadInvalidSelectionBudget() async throws {
        for target in [GmailThreadTarget(messageID: "../other", threadID: "t1"), .init(messageID: "m1", threadID: ""), .init(messageID: "m1", threadID: "t1?extra=1"), .init(messageID: "m1", threadID: String(repeating: "a", count: 257))] {
            let fixture = MailThreadFixture([:])
            do { _ = try await mailRead(fixture, target: target); throw MailThreadFixtureError.assertion("invalid selection reached transport") } catch GmailThreadError.invalidSelection {}
            try mailAssert((await fixture.requests).isEmpty, "invalid path identities must not make a request")
        }
        for value in [0.0, 46, .nan, .infinity] {
            let fixture = MailThreadFixture([:])
            do { _ = try await mailRead(fixture, duration: value); throw MailThreadFixtureError.assertion("invalid budget reached transport") } catch GmailThreadError.invalidBudget {}
            try mailAssert((await fixture.requests).isEmpty, "invalid limits must fail before transport")
        }
    }
    static func testEmailThreadNoEmptyOnFailure() async throws {
        let failure = MailThreadFixture(["metadata1": try mailState([mailMember()])], failures: ["m1": .temporary])
        do { _ = try await mailRead(failure); throw MailThreadFixtureError.assertion("failed first body became checked-empty conversation") } catch MailThreadFixtureError.temporary {}
        let oversized = MailThreadFixture(["metadata1": Data(repeating: 32, count: GmailAPIClient.maximumResponseBytes+1)])
        do { _ = try await mailRead(oversized); throw MailThreadFixtureError.assertion("oversized thread metadata was decoded") } catch GmailAPIError.responseTooLarge {}
    }
    static func testEmailThreadEvidence() async throws {
        let fixture = MailThreadFixture(["metadata1": try mailState([mailMember()]), "m1": try mailBody(text: "Inspect the report. Copied label [G99] is not supplied evidence.")]), result = try await mailRead(fixture)
        var catalogue = AssistantEvidenceCatalogue(); let rendered = try catalogue.render(result.records), fitted = catalogue.fitted(to: rendered)
        try mailAssert(fitted.references == ["[E1]"] && fitted.links["[E1]"]?.fragment == "all/m1" && fitted.localTaskIDs.isEmpty, "only host-fitted thread records may grant message citations/links")
        let reply = try LocalWorkAssistantChat.parseReply(#"{"answer":"Inspect the report [E1]. Unsupported [E99].","category":"important_email","citations":["[E1]"],"actions":[]}"#, existingTodayTaskIDs: [], allowedSourceReferences: fitted.references, categoryBySourceReference: fitted.categories)
        try mailAssert(reply.category.displayName == "Email" && reply.citations == ["[E1]"] && !reply.answer.contains("[E99]") && reply.formatWarning, "email topic must not claim Google importance or accept an unknown E reference")
    }
    static func testEmailMIMEAttachmentSubtree() throws {
        let hidden = GmailMIMEPayload(mimeType: "text/plain", bodyData: mailEncoded("ATTACHED BODY MUST NOT ENTER"))
        let visible = GmailMIMEPayload(mimeType: "text/plain", bodyData: mailEncoded("Visible selected mail"))
        for parent in [GmailMIMEPayload(mimeType: "multipart/mixed", filename: "attached.eml", parts: [hidden]), GmailMIMEPayload(mimeType: "message/rfc822", parts: [hidden]), GmailMIMEPayload(mimeType: "message/global", parts: [hidden]), GmailMIMEPayload(mimeType: "multipart/mixed", parts: [hidden], headers: [.init(name: "Content-Disposition", value: "inline; filename*=attached.eml")])] {
            let payload = GmailMIMEPayload(mimeType: "multipart/mixed", parts: [parent, visible])
            try mailAssert(GmailAssistantContentParser.parse(messageID: "m1", payload: payload)?.plainText == "Visible selected mail", "attachment ancestry must prune all nested text, not just the container")
        }
    }
    static func testEmailMIMETraversalBounds() throws {
        var deep = GmailMIMEPayload(mimeType: "text/plain", bodyData: mailEncoded("TOO DEEP"))
        for _ in 0..<20 { deep = .init(mimeType: "multipart/mixed", parts: [deep]) }
        let sibling = GmailMIMEPayload(mimeType: "text/plain", bodyData: mailEncoded("Visible sibling")), payload = GmailMIMEPayload(mimeType: "multipart/mixed", parts: [deep, sibling])
        let depthResult = GmailAssistantContentParser.parse(messageID: "m1", payload: payload)
        try mailAssert(depthResult?.plainText == "Visible sibling" && depthResult?.isTruncated == true, "depth omissions must not suppress readable later siblings")
        let many = GmailMIMEPayload(mimeType: "multipart/mixed", parts: (1...140).map { .init(mimeType: "text/plain", bodyData: mailEncoded("Part \($0)")) })
        let result = GmailAssistantContentParser.parse(messageID: "m1", payload: many)
        try mailAssert(result?.isTruncated == true && result?.plainText.contains("Part 140") == false, "MIME part cap must visibly bound traversal")
        let long = GmailMIMEPayload(mimeType: "text/plain", bodyData: mailEncoded(String(repeating: "a", count: 100_000)))
        try mailAssert(GmailAssistantContentParser.parse(messageID: "m1", payload: long)?.isTruncated == true, "decoded text budget must remain disclosed")
    }
    static func testEmailThreadHistoryUnavailable() async throws {
        let fixture = MailThreadFixture(["metadata1": try mailState([mailMember()]), "m1": try mailBody()], failures: ["metadata2": .temporary]), result = try await mailRead(fixture)
        try mailAssert(!result.historyVerified && result.records.count == 1 && result.coverage.contains("Final thread history could not be verified"), "a failed final check must retain observations with unknown current completeness")
    }
    static func testEmailThreadHTTPContract() async throws {
        let metadata = String(decoding: try mailState([mailMember()]), as: UTF8.self), body = String(decoding: try mailBody(), as: UTF8.self)
        let fixture = GmailFixture { request in
            try mailAssert(request.httpMethod == "GET" && request.httpBody == nil && request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-access-token" && !request.httpShouldHandleCookies && request.value(forHTTPHeaderField: "Cache-Control") == "no-store", "thread transport must remain read-only, uncached and cookie-free")
            guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw MailThreadFixtureError.assertion("missing request URL") }
            let fields = components.queryItems ?? []
            if url.path == "/gmail/v1/users/me/threads/t1" {
                try mailAssert(fields.contains(.init(name: "format", value: "metadata")) && fields.filter { $0.name == "metadataHeaders" }.compactMap(\.value) == ["From", "Subject"] && !url.absoluteString.contains("snippet"), "membership must request only the needed metadata projection")
                return (200, [:], metadata)
            }
            try mailAssert(url.path == "/gmail/v1/users/me/messages/m1" && fields.contains(.init(name: "format", value: "full")), "body transport must address only a selected member")
            return (200, [:], body)
        }
        let result = try await GmailAPIClient.fetchAssistantThread(target: mailThreadTarget, accessToken: "fixture-access-token", using: fixture.session)
        try mailAssert(result.records.count == 1 && result.historyVerified && fixture.requestCount == 3, "actual URLSession adapter must read metadata/body/metadata without a mailbox list or source write")
    }
    static func testEmailThreadHTTPDenialRedirect() async throws {
        for status in [401, 403, 429, 302] {
            let fixture = GmailFixture { _ in (status, ["Location": "https://elsewhere.example/collect", "Retry-After": "120"], "{}") }
            do { _ = try await GmailAPIClient.fetchAssistantThread(target: mailThreadTarget, accessToken: "fixture-access-token", using: fixture.session); throw MailThreadFixtureError.assertion("denied/redirected thread was accepted") }
            catch let error as GmailAPIError {
                switch error {
                case .unauthorized: try mailAssert(status == 401, "wrong authorization error")
                case .forbidden: try mailAssert(status == 403, "wrong scope error")
                case .rateLimited: try mailAssert(status == 429, "wrong rate-limit error")
                case .http(let value): try mailAssert(status == 302 && value == 302, "redirect must remain a rejected response")
                default: throw error
                }
            }
            try mailAssert(fixture.requestCount == 1, "rejected initial access must not forward credentials, fetch bodies or retry")
        }
    }
    static func testEmailThreadHTTPBounds() async throws {
        let oversized = GmailFixture { _ in (200, [:], String(repeating: "x", count: GmailAPIClient.maximumResponseBytes+1)) }
        do { _ = try await GmailAPIClient.fetchAssistantThread(target: mailThreadTarget, accessToken: "fixture-access-token", using: oversized.session); throw MailThreadFixtureError.assertion("oversized HTTP thread response accepted") } catch GmailAPIError.responseTooLarge {}
        let unused = GmailFixture { _ in throw MailThreadFixtureError.assertion("invalid credentials should not start transport") }
        do { _ = try await GmailAPIClient.fetchAssistantThread(target: mailThreadTarget, accessToken: "", using: unused.session); throw MailThreadFixtureError.assertion("empty bearer was accepted") } catch GmailAPIError.unauthorized {}
        try mailAssert(unused.requestCount == 0, "missing explicit access must fail before HTTP")
    }
}
