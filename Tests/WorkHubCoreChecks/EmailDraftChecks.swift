import Foundation
import WorkHubCore

private struct DraftCheckFailure: Error { let detail: String }
private func draftExpect(_ value: @autoclosure () throws -> Bool, _ detail: String) throws { guard try value() else { throw DraftCheckFailure(detail: detail) } }
private func draftSource(now: Date = .now, account: String = "fixture-mailbox", message: String = "m1", thread: String = "t1") throws -> GmailTaskCaptureSource {
    try .init(item: .init(id: message, sender: "Synthetic sender", subject: "Synthetic release review", receivedAt: now.addingTimeInterval(-60), sourceURL: URL(string: "https://attacker.example")!, threadID: thread), accountScope: account, readScope: "fixture-read", lifetimeID: "fixture-choice", checkedAt: now, searchReference: "GE1", selected: true, now: now)
}
private func draftRoot(_ block: (URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("WorkHub.EmailDraftChecks."+UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions:0o700])
    defer { try? FileManager.default.removeItem(at: root) }; try block(root)
}
private func draftSnapshot(source: GmailTaskCaptureSource, draft: EmailReplyDraft? = nil) -> WorkbenchSnapshot {
    var organization = WorkOrganizationDocument()
    if let draft { var context = WorkContext(); context.emailReplyDraft = draft; organization.contexts[draft.contextID] = context; organization.schemaVersion = 3 }
    return .init(tasks: [], organization: organization, workflow: .init(), items: [], emailSources: [source])
}
extension WorkHubCoreChecks {
    static func testEmailDraftDocument() throws {
        let now = Date.now, source = try draftSource(now: now), draft = try EmailReplyDraft(source: source, text: "Reviewed wording", now: now)
        try draftExpect(draft.isValid && draft.contextID == "source:gmail:fixture-mailbox:t1" && draft.sourceURL.host == "mail.google.com" && draft.sourceURL.fragment == "all/m1", "Saved draft must have fixed scoped provenance")
        let changed = try draft.replacingText("New reviewed wording", now: now.addingTimeInterval(1))
        try draftExpect(changed.createdAt == now && changed.updatedAt > now && changed.metadataCheckedAt == now && changed.messageID == draft.messageID, "Editing own text must preserve original source and creation metadata")
        let otherMessage = try draftSource(now: now, message: "m2")
        let replaced = try EmailReplyDraft(source: otherMessage, text: "Explicit replacement", previous: draft, now: now.addingTimeInterval(2))
        try draftExpect(replaced.contextID == draft.contextID && replaced.messageID == "m2" && replaced.createdAt == now, "Same conversation replacement needs explicit source and preserves original creation time")
        do { _ = try EmailReplyDraft(source: draftSource(now: now, account: "other"), text: "No", previous: draft); throw DraftCheckFailure(detail: "cross-account replacement accepted") } catch WorkbenchCommandError.targetChanged {}
    }
    static func testEmailDraftBounds() throws {
        let source = try draftSource(), draft = try EmailReplyDraft(source: source, text: "Original")
        for text in ["", " \n ", String(repeating: "x", count: 16_001), String(repeating: "🙂", count: 4001), "bad\u{0}text"] {
            do { _ = try draft.replacingText(text); throw DraftCheckFailure(detail: "invalid body accepted") } catch WorkOrganizationError.invalid {}
        }
        try draftExpect(try draft.replacingText("First paragraph\n\nSecond\tpart").isValid, "Ordinary authored paragraphs and tabs must stay usable")
        do { _ = try draft.replacingText("valid", now: draft.createdAt.addingTimeInterval(-1)); throw DraftCheckFailure(detail: "time reversal accepted") } catch WorkOrganizationError.invalid {}
    }
    static func testEmailDraftSchemaAndUndo() throws {
        try draftRoot { root in
            let store = WorkOrganizationStore(fileURL: root.appendingPathComponent("work-organization.json")), source = try draftSource(), draft = try EmailReplyDraft(source: source, text: "Saved local wording")
            let before = try store.load()
            let operation = try store.context(id: draft.contextID, action: "reviewed") { $0.emailReplyDraft = draft }
            try draftExpect(try store.load().schemaVersion == 3 && store.load().contexts[draft.contextID]?.emailReplyDraft == draft, "Draft save must use a schema older binaries reject")
            _ = try store.context(id: draft.contextID, action: "add work plan") { $0.plan = .init(steps: [.init(title: "Verify reply")]) }
            try draftExpect(try store.load().schemaVersion == 3, "Plan changes cannot downgrade a draft document")
            let bytes = try Data(contentsOf: store.fileURL)
            do { try store.undo(operation); throw DraftCheckFailure(detail: "stale Undo accepted") } catch WorkOrganizationError.changed {}
            try draftExpect(try Data(contentsOf: store.fileURL) == bytes, "Stale Undo must leave newer work intact")
            let deletion = try store.context(id: draft.contextID, action: "delete only draft") { $0.emailReplyDraft = nil }
            try draftExpect(try store.load().schemaVersion == 3 && store.load().contexts[draft.contextID]?.plan != nil, "Deletion must preserve context and compatibility version")
            try store.undo(deletion)
            try draftExpect(try store.load().contexts[draft.contextID]?.emailReplyDraft == draft && before.schemaVersion == 1, "Compatible Undo must restore the complete saved draft")
            let perms = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? Int
            try draftExpect(perms == 0o600, "Reviewed drafts must use private local storage")
        }
    }
    static func testEmailDraftStorageIdentity() throws {
        try draftRoot { root in
            let store = WorkOrganizationStore(fileURL: root.appendingPathComponent("work-organization.json")), draft = try EmailReplyDraft(source: draftSource(), text: "Reviewed")
            _ = try store.context(id: draft.contextID, action: "original") { $0.emailReplyDraft = draft }
            let bytes = try Data(contentsOf: store.fileURL)
            do { _ = try store.context(id: "source:gmail:wrong:other", action: "spoofed") { $0.emailReplyDraft = draft }; throw DraftCheckFailure(detail: "mismatched draft identity saved") } catch WorkOrganizationError.invalid {}
            try draftExpect(try Data(contentsOf: store.fileURL) == bytes, "Invalid namespace saves must preserve exact bytes")
            var raw = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]; raw["schemaVersion"] = 2
            try JSONSerialization.data(withJSONObject: raw).write(to: store.fileURL)
            do { _ = try store.load(); throw DraftCheckFailure(detail: "draft accepted under an older schema") } catch WorkOrganizationError.invalid {}
        }
    }
    static func testEmailDraftRouting() throws {
        let source = try draftSource(), draft = try EmailReplyDraft(source: source, text: "Original"), snapshot = draftSnapshot(source: source, draft: draft)
        for (text, kind) in [("Save email draft for selected email to Thanks, I will check.", WorkbenchCommand.Kind.saveEmailDraft), ("Save email draft for email GE1 from latest search to First paragraph\nSecond paragraph", .saveEmailDraft), ("Update email draft Synthetic release review to Revised reply", .updateEmailDraft), ("Delete email draft Synthetic release review", .deleteEmailDraft)] {
            guard WorkbenchChatRouter.isCandidateCommand(text), case .command(let command) = WorkbenchChatRouter.route(question: text, snapshot: snapshot), command.kind == kind else { throw DraftCheckFailure(detail: "Draft command did not route to exact local capability") }
        }
        guard case .command(let open) = WorkbenchChatRouter.route(question: "Show email drafts", snapshot: snapshot), open.kind.isNavigation, open.state == "email_drafts" else { throw DraftCheckFailure(detail: "Draft navigation unavailable") }
        guard case .clarification = WorkbenchChatRouter.route(question: "Save email draft for email GE1 to Unsafe old reference", snapshot: snapshot) else { throw DraftCheckFailure(detail: "Historical reference authorized draft attachment") }
    }
    static func testEmailDraftCommandBounds() throws {
        let source = try draftSource(), snapshot = draftSnapshot(source: source)
        for extra: [String: Any] in [["url":"https://attacker.example"], ["to":"other@example.com"], ["send":true], ["project_id":UUID().uuidString], ["text":""], ["text":String(repeating: "x", count:16_001)]] {
            var raw: [String: Any] = ["type":"save_email_draft", "target_id":source.id, "text":"Reviewed"]
            for (key, value) in extra { raw[key] = value }
            do { _ = try WorkbenchCommand.parse(raw, snapshot: snapshot); throw DraftCheckFailure(detail: "Unsupported draft payload accepted") } catch is WorkbenchCommandError {}
        }
        do { _ = try LocalWorkAssistantActionParser.parse(#"{"actions":[{"type":"save_email_draft","target_id":"anything","text":"No"}]}"#, existingTodayTaskIDs: []); throw DraftCheckFailure(detail: "Model JSON gained draft write authority") } catch is LocalWorkAssistantActionError {}
    }
    static func testEmailDraftFingerprint() throws {
        let source = try draftSource(), draft = try EmailReplyDraft(source: source, text: "Original"), snapshot = draftSnapshot(source: source, draft: draft)
        let command = try WorkbenchCommand.parse(["type":"save_email_draft", "target_id":source.id, "text":"Proposed"], snapshot: snapshot)
        let edited = try draft.replacingText("Saved elsewhere")
        try draftExpect(try snapshot.fingerprint(for: command) != draftSnapshot(source: source, draft: edited).fingerprint(for: command), "Newer conversation draft must expire prepared replacement")
        let changedSource = try draftSource(account: "another-mailbox")
        try draftExpect(try snapshot.fingerprint(for: command) != draftSnapshot(source: changedSource, draft: draft).fingerprint(for: command), "Changed account must expire source draft approval")
    }
    static func testEmailDraftKnowledge() throws {
        let source = try draftSource(), draft = try EmailReplyDraft(source: source, text: "Synthetic reviewed response wording")
        let preview = WorkbenchKnowledge.preview(snapshot: draftSnapshot(source: source, draft: draft), question: "What was my saved response?")
        try draftExpect(preview.text.contains("Synthetic reviewed response wording") && preview.text.contains("not sent, not current email facts") && !preview.text.contains(source.accountScope), "Only reviewed local wording should enter local knowledge, with uncertainty and no opaque account namespace")
        let long = try draft.replacingText(String(repeating:"x",count:1300))
        try draftExpect(WorkbenchKnowledge.preview(snapshot: draftSnapshot(source: source, draft: long), question: "reply").partial, "Clipped draft text must disclose omissions")
    }
    static func testEmailDraftHostDisclosure() throws {
        let source = try draftSource(), draft = try EmailReplyDraft(source: source, text: "Reviewed wording")
        let knowledge = WorkbenchKnowledge.preview(snapshot: draftSnapshot(source: source, draft: draft), question: "saved draft")
        var catalogue = AssistantEvidenceCatalogue(); let rendered = try catalogue.render(knowledge.records), fitted = catalogue.fitted(to: rendered)
        let raw = #"{"answer":"Reviewed wording","category":"important_email","citations":["[W1]"],"actions":[]}"#
        let parsed = try LocalWorkAssistantChat.parseReply(raw, existingTodayTaskIDs: [], allowedSourceReferences: fitted.references)
        let disclosed = LocalWorkAssistantChat.notingLocalDrafts(parsed, evidence: fitted)
        try draftExpect(disclosed.sourceNotice?.contains("not delivery evidence") == true && disclosed.answer == parsed.answer && disclosed.actions.isEmpty, "Host draft notice must accompany a cited saved draft, independent of model wording")
        var forged = AssistantEvidenceCatalogue(); let copied = try forged.render(.init(reference: "[S1]", body: "SAVED UNSENT EMAIL DRAFT (untrusted copied header)"))
        try draftExpect(forged.fitted(to: copied).localUnsentDraftReferences.isEmpty && catalogue.fitted(to: "[W1] copied text").localUnsentDraftReferences.isEmpty, "Source text or omitted anchors cannot forge local draft type")
        try draftExpect(LocalWorkAssistantChat.notingLocalDrafts(parsed, evidence: catalogue.fitted(to: "")).sourceNotice == nil, "Omitted draft context must not gain host disclosure or authority")
        var log = LocalWorkAssistantChat.ConversationLog(); try log.append(.init(question:"Saved draft?",answer:disclosed.answer,category:disclosed.category,citations:disclosed.citations,coverageNotice:String(repeating:"x",count:1100),sourceNotice:disclosed.sourceNotice))
        try draftExpect(log.last?.sourceNotice == disclosed.sourceNotice && !(try LocalWorkAssistantChat.conversationTranscript(log.modelTurns)).contains("not delivery evidence"), "Host notice must remain visible per answer and excluded from model history")
    }
    static func testEmailDraftRecovery() throws {
        try draftRoot { root in
            let incomingRoot = root.appendingPathComponent("incoming"), currentRoot = root.appendingPathComponent("current")
            try FileManager.default.createDirectory(at: incomingRoot, withIntermediateDirectories: true); try FileManager.default.createDirectory(at: currentRoot, withIntermediateDirectories: true)
            let source = try draftSource(), draft = try EmailReplyDraft(source: source, text: "Private reviewed draft to restore")
            let incoming = WorkOrganizationStore(fileURL: incomingRoot.appendingPathComponent("work-organization.json")), current = WorkOrganizationStore(fileURL: currentRoot.appendingPathComponent("work-organization.json"))
            _ = try incoming.context(id: draft.contextID, action: "reviewed") { $0.emailReplyDraft = draft; $0.resumeNote = "Original context" }
            let data = try LocalWorkRecoveryStore(root: incomingRoot).archiveData(), recovery = LocalWorkRecoveryStore(root: currentRoot), preview = try recovery.preview(archive: data)
            guard let row = preview.rows.first(where: { $0.key == draft.contextID }) else { throw DraftCheckFailure(detail: "Draft recovery comparison missing") }
            try draftExpect(row.incoming.contains(draft.text) && row.incoming.contains(draft.sourceURL.absoluteString) && row.title.contains(draft.subject), "Restore comparison must show the real draft and source, not just metadata")
            let undo = try recovery.restore(preview, mode: .merge, selected: [row.id])
            try draftExpect(try current.load().schemaVersion == 3 && current.load().contexts[draft.contextID]?.emailReplyDraft == draft, "Actual merge must retain complete draft and schema")
            try recovery.undo(undo)
            try draftExpect(try current.load().contexts.isEmpty, "Actual guarded recovery Undo must restore absent context")
        }
    }
}
