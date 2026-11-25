import Foundation
import WorkHubCore

@MainActor
enum SlackWorkbenchExecutionChecks {
    static func run(root: URL, defaults: UserDefaults) async throws -> Int {
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let model = NativeWorkflowModel(taskStore:.init(fileURL:root.appendingPathComponent("daily-tasks.json")),workflowStore:.init(fileURL:root.appendingPathComponent("daily-workflows.json")),organizationStore:.init(fileURL:root.appendingPathComponent("work-organization.json")),notesStore:.init(fileURL:root.appendingPathComponent("reviewed-meeting-notes.json")),meetingStore:.init(fileURL:root.appendingPathComponent("meeting-actions.json")),defaults:defaults)
        var checks = 0
        func expect(_ condition: @autoclosure () throws -> Bool,_ detail:String) throws { guard try condition() else { throw WorkbenchExecutionChecks.Failure(detail:detail) }; checks += 1 }
        let query = try SlackReadQuery(feed:.publicChannels,window:.last24Hours), timestamp = String(Int(query.through.timeIntervalSince1970)-60)+".000001"
        let context = try await SlackConversationContextReader.read(conversations:[.init(id:"C1",label:"synthetic")],teamID:"T1",userID:"U1",aliases:[],directMessage:false,since:query.since,through:query.through,validate:{},classifyFailure:{ _ in .abort },request:{ _ in
            try JSONDecoder().decode(SlackConversationReadPage.self,from:JSONSerialization.data(withJSONObject:["ok":true,"has_more":false,"messages":[["ts":timestamp,"text":"<@U1> please inspect Synthetic selected message","user":"U2"]]]))
        })
        let read = try SlackReadResult(query:query,scopeID:"fixture-scope",context:context)
        var source = try SlackTaskCaptureSource(message:read.context.messages[0],readScope:read.scopeID,lifetimeID:UUID(),checkedAt:read.checkedAt,selected:true)
        model.slackTaskSources = { [source] in [source] }
        let project = WorkProject(name:"Synthetic Slack project"); _ = try model.organizationStore.change { $0.projects = [project] }; model.reloadLocal()
        func proposal() throws -> LocalWorkAssistantProposal {
            let snapshot = try model.workbenchSnapshot(), command = try WorkbenchCommand.parse(["type":"capture_slack_task","target_id":source.id,"date":Date.now.timeIntervalSince1970,"project_id":project.id.uuidString],snapshot:snapshot)
            return try LocalWorkAssistantActionParser.workbenchProposal(command,snapshot:snapshot)
        }
        let prepared = try proposal()
        guard case .workbench(let command) = prepared.action else { throw WorkbenchExecutionChecks.Failure(detail:"Slack capture not typed") }
        try expect(try model.taskStore.load().isEmpty && model.workbenchPreview(command).contains("Ownership/urgency are unverified"),"Slack preview must not write or infer responsibility")
        try model.executeWorkbench(prepared,approval:prepared.approve())
        let task = try model.taskStore.load()[0]
        try expect(task.sourceKey == source.taskSourceKey && task.evidenceURL == source.message.sourceURL && task.priority == .normal && task.category == .task && model.context(NativeWorkflowModel.taskKey(task.id)).projectID == project.id && model.lastSlackCaptureTaskID == task.id,"actual capture must keep exact scoped source/project and neutral defaults")
        do { try model.executeWorkbench(prepared,approval:prepared.approve()); throw WorkbenchExecutionChecks.Failure(detail:"Slack capture replay executed") } catch WorkbenchCommandError.targetChanged { checks += 1 }
        try model.taskStore.complete(task.id); model.reloadLocal()
        let taskBytes = try Data(contentsOf:model.taskStore.fileURL), organizationBytes = try Data(contentsOf:model.organizationStore.fileURL), again = try proposal()
        try model.executeWorkbench(again,approval:again.approve())
        try expect(try Data(contentsOf:model.taskStore.fileURL) == taskBytes && Data(contentsOf:model.organizationStore.fileURL) == organizationBytes && model.lastSlackCaptureTaskID == task.id,"duplicate completed message capture must keep task and project byte-for-byte")
        let stale = try proposal()
        source = try .init(message:source.message,readScope:"new-scope",lifetimeID:UUID(),checkedAt:source.checkedAt,selected:true); model.slackTaskSources = { [source] in [source] }
        do { try model.executeWorkbench(stale,approval:stale.approve()); throw WorkbenchExecutionChecks.Failure(detail:"replaced Slack source accepted stale capture") } catch WorkbenchCommandError.targetChanged { checks += 1 }
        model.openSlackTaskCapture(source)
        try expect(model.capturePresented && model.slackCaptureSource == source && (try model.taskStore.load().count) == 1,"opening native Slack review must not insert work")
        let oldGeneration = model.localWorkGeneration; model.localWorkGeneration = UUID()
        model.saveSlackTaskCapture(source:source,generation:oldGeneration,title:"Not saved",detail:"Old form",date:.now,priority:.high,projectID:nil)
        try expect(model.error != nil && model.capturePresented && (try Data(contentsOf:model.taskStore.fileURL)) == taskBytes,"replaced native capture must preserve work and editor")
        model.saveSlackTaskCapture(source:source,generation:model.localWorkGeneration,title:"Do not overwrite completed",detail:"Reviewed",date:.now,priority:.high,projectID:nil)
        try expect(model.error == nil && !model.capturePresented && model.slackCaptureSource == nil && (try Data(contentsOf:model.taskStore.fileURL)) == taskBytes,"native save must share scoped dedup and clear errors without reopening completed work")
        let rollbackMessage = SlackContextMessage(teamID:source.message.teamID,accountUserID:source.message.accountUserID,channelID:"C2",label:"synthetic rollback",timestamp:source.message.timestamp,root:nil,excerpt:"Synthetic new message",directMessage:false,reference:"[S1]")
        source = try .init(message:rollbackMessage,readScope:source.readScope,lifetimeID:UUID(),checkedAt:source.checkedAt,selected:true)
        model.slackTaskSources = { [source] in [source] }
        let rollback = try proposal(), rollbackOrganization = try Data(contentsOf:model.organizationStore.fileURL)
        var sourceReads = 0
        model.slackTaskSources = {
            sourceReads += 1
            if sourceReads == 2 {
                try? FileManager.default.removeItem(at:model.organizationStore.fileURL)
                try? FileManager.default.createDirectory(at:model.organizationStore.fileURL,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            }
            return [source]
        }
        do { try model.executeWorkbench(rollback,approval:rollback.approve()); throw WorkbenchExecutionChecks.Failure(detail:"failed Slack project link reported success") } catch WorkbenchCommandError.targetChanged { checks += 1 }
        try expect(try Data(contentsOf:model.taskStore.fileURL) == taskBytes,"failed project link must roll back inserted Slack task exactly")
        try FileManager.default.removeItem(at:model.organizationStore.fileURL)
        try PrivateLocalStorage.writeData(rollbackOrganization,to:model.organizationStore.fileURL)
        model.slackTaskSources = { [source] in [source] }; model.reloadLocal()
        var reads = 0
        model.readSlackMessages = { value,scope in reads += 1; guard value == query, scope == "fixture-scope" else { throw WorkbenchReadError.unavailable }; return read }
        try PrivateLocalStorage.writeData(Data("invalid local fixture".utf8),to:model.taskStore.fileURL)
        guard case .slackRead(let returned) = try await model.executeWorkbenchRead(.readSlack(query),expectedScope:"fixture-scope") else { throw WorkbenchExecutionChecks.Failure(detail:"Wrong typed read result") }
        try expect(returned.context.messages.count == 1 && reads == 1,"explicit Slack read must not depend on decoding local task files")
        try PrivateLocalStorage.writeData(taskBytes,to:model.taskStore.fileURL)
        let revision = ConnectionRevision(), lease = revision.readLease(); _ = revision.beginReplacement()
        do { _ = try await ProviderReadScope.$leases.withValue([lease]) { try await model.executeWorkbenchRead(.readSlack(query),expectedScope:"fixture-scope") }; throw WorkbenchExecutionChecks.Failure(detail:"stopped Slack read reached callback") } catch ProviderReadScopeError.changed { checks += 1 }
        try expect(reads == 1,"revoked question must stop before Slack callback")
        model.readSlackMessages = { _,_ in read }
        do { _ = try await model.executeWorkbenchRead(.readSlack(query),expectedScope:"different-scope"); throw WorkbenchExecutionChecks.Failure(detail:"changed returned read scope accepted") } catch WorkbenchCommandError.targetChanged { checks += 1 }
        let liveRevision = ConnectionRevision(), liveLease = liveRevision.readLease()
        model.readSlackMessages = { _,_ in _ = liveRevision.beginReplacement(); return read }
        do { _ = try await ProviderReadScope.$leases.withValue([liveLease]) { try await model.executeWorkbenchRead(.readSlack(query),expectedScope:"fixture-scope") }; throw WorkbenchExecutionChecks.Failure(detail:"late revoked Slack result accepted") } catch ProviderReadScopeError.changed { checks += 1 }
        do { _ = try await SlackConnector.readWorkbench(query,expectedScope:"invalid-fixture-scope"); throw WorkbenchExecutionChecks.Failure(detail:"invalid production scope reached credentials") } catch ProviderReadScopeError.changed { checks += 1 }
        // The real review/save path, with no provider or model access.
        let fingerprint = try SlackTaskDiscovery.savedWorkFingerprint(tasks: model.taskStore.load(), organization: model.organizationStore.load())
        let discovery = try SlackTaskDiscovery.Context(result: read, tasks: model.taskStore.load(), savedWorkFingerprint: fingerprint, focus: "Find tasks from Slack", eligibility: SlackTaskEligibility.assess(messages: read.context.messages, issues: [:], jiraAccountID: nil))
        let draft = DailyTaskDraft(title: "Verify synthetic Slack request", detail: "Check responsibility first.", sourceRefs: ["S1"])
        let beforeDiscoveryTasks = try Data(contentsOf: model.taskStore.fileURL), beforeDiscoveryProjects = try Data(contentsOf: model.organizationStore.fileURL)
        model.presentAITaskReview([draft], context: discovery.evidence, runner: "Synthetic local discovery", model: "fixture", currentState: { try discovery.currentState(scopeID: read.scopeID, savedWorkFingerprint: SlackTaskDiscovery.savedWorkFingerprint(tasks: model.taskStore.load(), organization: model.organizationStore.load())) }, coverage: discovery.coverage)
        guard let review = model.aiDraftReview else { throw WorkbenchExecutionChecks.Failure(detail: "Discovery did not open task review") }
        try expect(!review.rows[0].selected && review.rows[0].projectID == nil && review.rows[0].projectReason?.contains("No clear project") == true, "discovery starts with no selected commitment or invented project")
        try expect(try Data(contentsOf: model.taskStore.fileURL) == beforeDiscoveryTasks && Data(contentsOf: model.organizationStore.fileURL) == beforeDiscoveryProjects, "opening discovery review preserves all work bytes")
        review.rows[0].selected = true; review.rows[0].projectID = project.id
        model.commitAITaskReview(review)
        let accepted = try model.taskStore.load().first(where: { $0.title == draft.title })
        try expect(accepted?.aiProvenance?.evidence.first?.evidenceURL == read.context.messages[0].sourceURL && accepted?.priority == .normal && accepted.map { model.context(NativeWorkflowModel.taskKey($0.id)).projectID } == project.id, "reviewed discovery saves original evidence and chosen project without source writes")
        let committedBytes = try Data(contentsOf: model.taskStore.fileURL)
        model.commitAITaskReview(review)
        try expect(try Data(contentsOf: model.taskStore.fileURL) == committedBytes, "accepted discovery cannot replay")
        let updatedFingerprint = try SlackTaskDiscovery.savedWorkFingerprint(tasks: model.taskStore.load(), organization: model.organizationStore.load())
        let staleDiscovery = try SlackTaskDiscovery.Context(result: read, tasks: model.taskStore.load(), savedWorkFingerprint: updatedFingerprint, focus: "Find tasks from Slack", eligibility: SlackTaskEligibility.assess(messages: read.context.messages, issues: [:], jiraAccountID: nil))
        model.presentAITaskReview([.init(title: "Inspect another synthetic request", detail: "Review the source", sourceRefs: ["S1"])], context: staleDiscovery.evidence, runner: "fixture", model: "fixture", currentState: { try staleDiscovery.currentState(scopeID: read.scopeID, savedWorkFingerprint: SlackTaskDiscovery.savedWorkFingerprint(tasks: model.taskStore.load(), organization: model.organizationStore.load())) }, coverage: staleDiscovery.coverage)
        guard let staleReview = model.aiDraftReview else { throw WorkbenchExecutionChecks.Failure(detail: "Stale review missing") }
        staleReview.rows[0].selected = true
        _ = try model.organizationStore.change { $0.projects[0].name = "Changed project" }; model.reloadLocal()
        model.commitAITaskReview(staleReview)
        try expect(staleReview.error != nil && (try Data(contentsOf: model.taskStore.fileURL)) == committedBytes, "changed project/work rejects the entire old discovery before insertion")
        model.aiDraftReview = nil
        _ = try model.organizationStore.change { $0.projects[0].keywords = ["Synthetic selected message"] }; model.reloadLocal()
        model.presentAITaskReview([.init(title: "Check synthetic evidence again", detail: "", sourceRefs: ["S1"])], context: discovery.evidence, runner: "fixture", model: "fixture", coverage: discovery.coverage)
        try expect(model.aiDraftReview?.rows[0].projectID == project.id && model.aiDraftReview?.rows[0].projectReason?.contains("Synthetic selected message") == true, "unique project suggestion explains the saved rule matched in original Slack text")
        model.aiDraftReview = nil
        _ = try model.organizationStore.change { $0.projects.append(WorkProject(name: "Another project", keywords: ["Synthetic selected message"])) }; model.reloadLocal()
        model.presentAITaskReview([.init(title: "Check ambiguous evidence", detail: "", sourceRefs: ["S1"])], context: discovery.evidence, runner: "fixture", model: "fixture", coverage: discovery.coverage)
        try expect(model.aiDraftReview?.rows[0].projectID == nil && model.aiDraftReview?.rows[0].projectReason?.contains("Multiple projects") == true, "ambiguous project evidence stays unassigned for review")
        model.aiDraftReview = nil
        // Async status rechecks use the actual save path with isolated stores.
        func checkedReview(_ title: String) throws -> AITaskReviewSession {
            let current = try SlackTaskDiscovery.Context(result: read, tasks: model.taskStore.load(), savedWorkFingerprint: SlackTaskDiscovery.savedWorkFingerprint(tasks: model.taskStore.load(), organization: model.organizationStore.load()), focus: "Find tasks from Slack", eligibility: SlackTaskEligibility.assess(messages: read.context.messages, issues: [:], jiraAccountID: nil))
            model.presentAITaskReview([.init(title: title, detail: "Reviewed actual next action", sourceRefs: ["S1"])], context: current.evidence, runner: "fixture", model: "fixture", currentState: { try current.currentState(scopeID: read.scopeID, savedWorkFingerprint: SlackTaskDiscovery.savedWorkFingerprint(tasks: model.taskStore.load(), organization: model.organizationStore.load())) }, coverage: current.coverage)
            guard let session = model.aiDraftReview else { throw WorkbenchExecutionChecks.Failure(detail: "Async review missing") }
            session.rows[0].selected = true; session.rows[0].projectID = project.id
            return session
        }
        let guardedTasks = try Data(contentsOf: model.taskStore.fileURL), guardedProjects = try Data(contentsOf: model.organizationStore.fileURL)
        let unavailable = try checkedReview("Do not save changed Jira work")
        unavailable.verification = { throw SlackTaskDiscovery.Failure.stale }
        model.commitAITaskReview(unavailable); await unavailable.saveOperation?.value
        try expect(unavailable.error != nil && (try Data(contentsOf: model.taskStore.fileURL)) == guardedTasks && (try Data(contentsOf: model.organizationStore.fileURL)) == guardedProjects, "failed status/ownership recheck preserves every task and project byte")
        let canceled = try checkedReview("Do not save canceled recheck")
        canceled.verification = { await Task.yield() }
        model.commitAITaskReview(canceled); let canceledOperation = canceled.saveOperation; canceled.cancelSave(); await canceledOperation?.value
        try expect(try Data(contentsOf: model.taskStore.fileURL) == guardedTasks, "cancel during status recheck cannot commit")
        let changed = try checkedReview("Do not save edited recheck")
        changed.verification = { [weak changed] in changed?.rows[0].title = "Changed during recheck" }
        model.commitAITaskReview(changed); await changed.saveOperation?.value
        try expect(changed.error != nil && (try Data(contentsOf: model.taskStore.fileURL)) == guardedTasks, "changed review rows invalidate the in-flight recheck")
        let linkFailure = try checkedReview("Do not leave an unlinked task")
        let linkState = linkFailure.currentState!
        linkFailure.currentState = {
            let state = try linkState()
            try FileManager.default.removeItem(at: model.organizationStore.fileURL)
            try FileManager.default.createDirectory(at: model.organizationStore.fileURL, withIntermediateDirectories: false)
            return state
        }
        linkFailure.verification = {}
        model.commitAITaskReview(linkFailure); await linkFailure.saveOperation?.value
        try expect(linkFailure.error != nil && (try Data(contentsOf: model.taskStore.fileURL)) == guardedTasks, "failed project persistence rolls back only the new AI tasks instead of reporting an unlinked success")
        try FileManager.default.removeItem(at: model.organizationStore.fileURL)
        try PrivateLocalStorage.writeData(guardedProjects, to: model.organizationStore.fileURL); model.reloadLocal()
        let acceptedReview = try checkedReview("Save verified synthetic request")
        var verificationReads = 0
        acceptedReview.verification = { verificationReads += 1 }
        model.commitAITaskReview(acceptedReview); model.commitAITaskReview(acceptedReview); await acceptedReview.saveOperation?.value
        let verifiedTask = try model.taskStore.load().first { $0.title == "Save verified synthetic request" }
        try expect(verificationReads == 1 && verifiedTask != nil && verifiedTask.map { model.context(NativeWorkflowModel.taskKey($0.id)).projectID } == project.id, "one successful fresh recheck saves the selected task and chosen project exactly once")
        try expect(verifiedTask?.aiProvenance?.evidence.first?.evidenceURL == read.context.messages[0].sourceURL, "verified task keeps original Slack evidence")
        return checks
    }
}
