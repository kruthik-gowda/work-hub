import Foundation
import WorkHubCore

extension SlackConnector {
    static func workbenchReadScope(_ feed: SlackReadFeed) -> String? {
        guard identity != nil else { return nil }
        let aliases = SlackPrivateConnector.aliases.joined(separator:",")
        if feed == .privateDMs {
            guard SlackPrivateConnector.isConfigured, !SlackPrivateConnector.selectedIDs.isEmpty, let generation = SlackPrivateConnector.scopeVersion else { return nil }
            return mentionScope+"|private:"+generation.uuidString+"|"+SlackPrivateConnector.selectedIDs.sorted().joined(separator:",")+"|"+aliases
        }
        guard !selectedChannels.isEmpty else { return nil }
        return mentionScope+"|public|"+aliases
    }
    static func readWorkbench(_ query: SlackReadQuery, expectedScope: String) async throws -> SlackReadResult {
        try ProviderReadScope.validate(); try Task.checkCancellation()
        guard workbenchReadScope(query.feed) == expectedScope else { throw ProviderReadScopeError.changed }
        let context: SlackAssistantContext
        switch query.feed {
        case .publicChannels: context = try await fetchSelectedAssistantContext(since:query.since,through:query.through)
        case .privateDMs: context = try await SlackPrivateConnector.context(since:query.since,through:query.through)
        }
        try ProviderReadScope.validate(); try Task.checkCancellation()
        guard workbenchReadScope(query.feed) == expectedScope else { throw ProviderReadScopeError.changed }
        return try .init(query:query,scopeID:expectedScope,context:context)
    }
}

extension NativeWorkflowModel {
    func openSlackTaskCapture(_ source: SlackTaskCaptureSource) {
        guard canOpenSettingsWindow, slackTaskSources().contains(source), source.isUsable() else { notice = "Finish the open editor, or read and select the Slack message again."; return }
        slackCaptureSource = source; emailCaptureSource = nil; editingTask = nil; captureProjectID = nil; error = nil
        showDashboardWindow(); capturePresented = true
    }
    func saveSlackTaskCapture(source: SlackTaskCaptureSource, generation: UUID, title: String, detail: String, date: Date, priority: DailyTaskPriority, projectID: UUID?) {
        guard capturePresented, editingTask == nil, slackCaptureSource == source, generation == localWorkGeneration else { error = "This capture was replaced. Reopen it before saving."; return }
        error = nil
        do {
            let snapshot = try workbenchSnapshot()
            guard snapshot.slackSources.contains(source) else { throw WorkbenchCommandError.targetChanged }
            var raw:[String:Any] = ["type":"capture_slack_task","target_id":source.id,"title":title.trimmingCharacters(in:.whitespacesAndNewlines),"text":detail.trimmingCharacters(in:.whitespacesAndNewlines),"date":date.timeIntervalSince1970,"priority":["routine","normal","high","urgent"][priority.rawValue]]
            if let projectID { raw["project_id"] = projectID.uuidString }
            let command = try WorkbenchCommand.parse(raw,snapshot:snapshot), proposal = try LocalWorkAssistantActionParser.workbenchProposal(command,snapshot:snapshot)
            try executeWorkbench(proposal,approval:proposal.approve())
            slackCaptureSource = nil; capturePresented = false
        } catch { self.error = error.localizedDescription }
    }
}
