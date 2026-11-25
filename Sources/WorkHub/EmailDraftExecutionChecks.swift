import Foundation
import WorkHubCore

@MainActor
enum EmailDraftExecutionChecks {
    static func run(root: URL, defaults: UserDefaults) throws -> Int {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions:0o700])
        let model = NativeWorkflowModel(taskStore: .init(fileURL: root.appendingPathComponent("daily-tasks.json")), workflowStore: .init(fileURL: root.appendingPathComponent("daily-workflows.json")), organizationStore: .init(fileURL: root.appendingPathComponent("work-organization.json")), notesStore: .init(fileURL: root.appendingPathComponent("reviewed-meeting-notes.json")), meetingStore: .init(fileURL: root.appendingPathComponent("meeting-actions.json")), defaults: defaults)
        var count = 0
        func expect(_ condition: @autoclosure () throws -> Bool, _ detail: String) throws { guard try condition() else { throw WorkbenchExecutionChecks.Failure(detail: detail) }; count += 1 }
        let source = try GmailTaskCaptureSource(item: .init(id:"fixture-message", sender:"Synthetic sender", subject:"Synthetic reply fixture", receivedAt:.now, sourceURL:URL(string:"https://mail.google.com/")!, threadID:"fixture-thread"), accountScope:"fixture-mailbox", readScope:"fixture-read", lifetimeID:"fixture-choice", checkedAt:.now, selected:true)
        model.emailTaskSources = { [source] }
        let id = "source:"+source.taskSourceKey, project = WorkProject(name:"Fixture draft project")
        _ = try model.organizationStore.change { $0.projects = [project] }
        _ = try model.organizationStore.context(id:id, action:"existing context") { $0.projectID = project.id; $0.resumeNote = "Preserved resume note"; $0.reply = .needsReply; $0.replyVersion = "old-version"; $0.waiting = .init(reason:"Explicit follow-up", followUpAt:.now.addingTimeInterval(3600)) }
        model.reloadLocal()
        func proposal(_ type:String, target:String, text:String? = nil) throws -> LocalWorkAssistantProposal {
            let snapshot = try model.workbenchSnapshot(); var raw:[String:Any] = ["type":type,"target_id":target]; if let text { raw["text"] = text }
            return try LocalWorkAssistantActionParser.workbenchProposal(WorkbenchCommand.parse(raw,snapshot:snapshot),snapshot:snapshot)
        }
        let prepared = try proposal("save_email_draft",target:source.id,text:"Reviewed synthetic response")
        guard case .workbench(let command) = prepared.action else { throw WorkbenchExecutionChecks.Failure(detail:"draft proposal not typed") }
        try expect(try model.organizationStore.load().contexts[id]?.emailReplyDraft == nil && model.workbenchPreview(command).contains("never creates a Gmail draft"),"draft preview must not write or claim a provider operation")
        try model.executeWorkbench(prepared,approval:prepared.approve())
        let saved = model.context(id), draft = saved.emailReplyDraft!
        try expect(draft.text == "Reviewed synthetic response" && saved.projectID == project.id && saved.reply == .needsReply && saved.replyVersion == "old-version" && saved.waiting != nil && saved.resumeNote == "Preserved resume note" && model.organization.schemaVersion == 3 && model.lastEmailDraftContextID == id,"actual save must preserve all local reply/project/follow-up context")
        try expect(model.page == .inbox && model.inboxMode == "Drafts" && model.emailDrafts.count == 1 && model.workItems.contains { $0.id == id && $0.title == source.subject },"draft must remain discoverable without a loaded provider item")
        do { try model.executeWorkbench(prepared,approval:prepared.approve()); throw WorkbenchExecutionChecks.Failure(detail:"draft replay executed") } catch WorkbenchCommandError.targetChanged { count += 1 }
        let stale = try proposal("update_email_draft",target:id,text:"Stale overwrite")
        _ = try model.organizationStore.context(id:id,action:"newer editor") { $0.emailReplyDraft = try? draft.replacingText("Newer saved text") }
        let newerBytes = try Data(contentsOf:model.organizationStore.fileURL)
        do { try model.executeWorkbench(stale,approval:stale.approve()); throw WorkbenchExecutionChecks.Failure(detail:"stale draft overwrite executed") } catch WorkbenchCommandError.targetChanged { count += 1 }
        try expect(try Data(contentsOf:model.organizationStore.fileURL) == newerBytes,"stale draft approval must preserve exact newer bytes")
        model.emailTaskSources = { [] }; model.reloadLocal()
        let offline = try proposal("update_email_draft",target:id,text:"Offline reviewed wording")
        try model.executeWorkbench(offline,approval:offline.approve())
        try expect(model.context(id).emailReplyDraft?.text == "Offline reviewed wording" && model.context(id).emailReplyDraft?.sourceURL == draft.sourceURL && model.context(id).emailReplyDraft?.metadataCheckedAt == draft.metadataCheckedAt,"editing own draft offline must preserve saved source metadata")
        model.openSavedEmailDraft(id)
        guard let editor = model.emailDraftEditor else { throw WorkbenchExecutionChecks.Failure(detail:"saved draft editor unavailable") }
        try expect(!model.canOpenSettingsWindow && editor.existing?.text == "Offline reviewed wording" && editor.sourceURL == draft.sourceURL,"native draft editor must retain exact opened state and own the sheet")
        _ = try model.organizationStore.context(id:id,action:"changed elsewhere") { $0.emailReplyDraft = try? draft.replacingText("Changed elsewhere") }
        try expect(!model.saveEmailDraft(editor,text:"Do not overwrite") && model.emailDraftEditor?.id == editor.id && model.error != nil && (try model.organizationStore.load().contexts[id]?.emailReplyDraft?.text) == "Changed elsewhere","stale native form must keep the editor open and preserve newer saved wording")
        model.emailDraftEditor = nil; model.openSavedEmailDraft(id)
        let good = model.emailDraftEditor!
        try expect(model.saveEmailDraft(good,text:"Reviewed native save") && model.emailDraftEditor == nil && model.error == nil && model.context(id).emailReplyDraft?.text == "Reviewed native save","native Save must use the same guarded dispatcher and clear old errors")
        model.openSavedEmailDraft(id); let replaced = model.emailDraftEditor!
        model.localWorkGeneration = UUID()
        try expect(!model.saveEmailDraft(replaced,text:"Old generation") && model.context(id).emailReplyDraft?.text == "Reviewed native save","old local-work generation must not write a draft")
        model.emailDraftEditor = nil
        let removal = try proposal("delete_email_draft",target:id)
        try model.executeWorkbench(removal,approval:removal.approve())
        try expect(model.context(id).emailReplyDraft == nil && model.context(id).projectID == project.id && model.context(id).reply == .needsReply && model.context(id).waiting != nil,"delete must remove only authored draft, not reply tracking/project/wait")
        model.undoOrganization()
        try expect(model.context(id).emailReplyDraft?.text == "Reviewed native save","compatible actual Undo must restore the complete local draft")
        model.emailTaskSources = { [source] }; model.error = nil; model.openEmailDraft(source:source)
        let freshEditor = model.emailDraftEditor!
        model.emailTaskSources = { [] }
        let oldBytes = try Data(contentsOf:model.organizationStore.fileURL)
        try expect(!model.saveEmailDraft(freshEditor,text:"Expired source") && (try Data(contentsOf:model.organizationStore.fileURL)) == oldBytes,"source replacement must reject a fresh-source editor without writing")
        model.emailDraftEditor = nil; model.error = nil
        model.openSavedEmailDraft(id)
        model.didChangeRecoveredWork()
        try expect(model.emailDraftEditor == nil && !model.saveEmailDraft(good,text:"Recovered stale editor"),"recovery must close old draft editors and reject their callbacks")
        return count
    }
}
