import Foundation
import WorkHubCore

struct EmailDraftEditorSession: Identifiable {
    let id = UUID()
    let source: GmailTaskCaptureSource?
    let contextID: String
    let expectedContext: WorkContext?
    let generation: UUID
    var existing: EmailReplyDraft? { expectedContext?.emailReplyDraft }
    var subject: String { source?.subject ?? existing?.subject ?? "Unavailable email" }
    var sender: String { source?.sender ?? existing?.sender ?? "Unavailable sender" }
    var sourceURL: URL? { source?.sourceURL ?? existing?.sourceURL }
    var checkedAt: Date? { source?.checkedAt ?? existing?.metadataCheckedAt }
}

extension NativeWorkflowModel {
    var emailDrafts: [(id: String, draft: EmailReplyDraft)] {
        organization.contexts.compactMap { id, context in context.emailReplyDraft.map { (id, $0) } }.sorted { $0.draft.updatedAt > $1.draft.updatedAt }
    }
    func openEmailDraft(source: GmailTaskCaptureSource) {
        guard canOpenSettingsWindow else { notice = "Finish the open editor first."; return }
        do {
            let snapshot = try workbenchSnapshot()
            guard source.isUsable(), snapshot.emailSources.contains(source) else { throw WorkbenchCommandError.targetChanged }
            let id = "source:"+source.taskSourceKey
            emailDraftEditor = .init(source: source, contextID: id, expectedContext: snapshot.organization.contexts[id], generation: localWorkGeneration)
            showDashboardWindow()
        } catch { self.error = error.localizedDescription }
    }
    func openSavedEmailDraft(_ id: String) {
        guard canOpenSettingsWindow else { notice = "Finish the open editor first."; return }
        do {
            let snapshot = try workbenchSnapshot()
            guard snapshot.organization.contexts[id]?.emailReplyDraft != nil else { throw WorkbenchCommandError.targetChanged }
            emailDraftEditor = .init(source: nil, contextID: id, expectedContext: snapshot.organization.contexts[id], generation: localWorkGeneration)
            showDashboardWindow()
        } catch { self.error = error.localizedDescription }
    }
    @discardableResult
    func saveEmailDraft(_ session: EmailDraftEditorSession, text: String, deleting: Bool = false) -> Bool {
        do {
            guard emailDraftEditor?.id == session.id, session.generation == localWorkGeneration else { throw WorkbenchCommandError.targetChanged }
            let snapshot = try workbenchSnapshot()
            guard snapshot.organization.contexts[session.contextID] == session.expectedContext else { throw WorkbenchCommandError.targetChanged }
            var raw: [String: Any]
            if deleting { raw = ["type":"delete_email_draft", "target_id":session.contextID] }
            else if let source = session.source {
                guard snapshot.emailSources.contains(source) else { throw WorkbenchCommandError.targetChanged }
                raw = ["type":"save_email_draft", "target_id":source.id, "text":text.trimmingCharacters(in: .whitespacesAndNewlines)]
            } else { raw = ["type":"update_email_draft", "target_id":session.contextID, "text":text.trimmingCharacters(in: .whitespacesAndNewlines)] }
            let command = try WorkbenchCommand.parse(raw, snapshot: snapshot), proposal = try LocalWorkAssistantActionParser.workbenchProposal(command, snapshot: snapshot)
            try executeWorkbench(proposal, approval: proposal.approve())
            emailDraftEditor = nil; error = nil; return true
        } catch { self.error = error.localizedDescription; return false }
    }
}
