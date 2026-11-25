import Foundation
import WorkHubCore

@MainActor
enum EmailWorkflowExecutionChecks {
    static func run(root: URL, defaults: UserDefaults) async throws -> Int {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let model = NativeWorkflowModel(taskStore: .init(fileURL: root.appendingPathComponent("daily-tasks.json")), workflowStore: .init(fileURL: root.appendingPathComponent("daily-workflows.json")), organizationStore: .init(fileURL: root.appendingPathComponent("work-organization.json")), notesStore: .init(fileURL: root.appendingPathComponent("reviewed-meeting-notes.json")), meetingStore: .init(fileURL: root.appendingPathComponent("meeting-actions.json")), defaults: defaults)
        var checks = 0
        func expect(_ value: @autoclosure () throws -> Bool, _ detail: String) throws { guard try value() else { throw WorkbenchExecutionChecks.Failure(detail: detail) }; checks += 1 }
        func source(account: String = "fixture-mailbox", read: String = "read-1", lifetime: String = "choice-1", message: String = "m1", thread: String = "t1", checked: Date = .now) throws -> GmailTaskCaptureSource {
            try .init(item: .init(id: message, sender: "Synthetic sender", subject: "Synthetic email task "+message, receivedAt: checked.addingTimeInterval(-60), sourceURL: URL(string: "https://mail.google.com/mail/u/0/#all/"+message)!, threadID: thread), accountScope: account, readScope: read, lifetimeID: lifetime, checkedAt: checked, searchReference: "GE1", selected: true, now: checked)
        }
        var current = try source()
        model.emailTaskSources = { [current] in [current] }
        let firstProject = WorkProject(name: "Email fixture project"), otherProject = WorkProject(name: "Other fixture project")
        _ = try model.organizationStore.change { $0.projects = [firstProject, otherProject] }
        model.reloadLocal()
        func proposal(fields: [String: Any] = [:]) throws -> LocalWorkAssistantProposal {
            let snapshot = try model.workbenchSnapshot()
            var raw: [String: Any] = ["type":"capture_email_task", "target_id":current.id, "date":Calendar.current.startOfDay(for: .now).timeIntervalSince1970]
            for (key, value) in fields { raw[key] = value }
            return try LocalWorkAssistantActionParser.workbenchProposal(WorkbenchCommand.parse(raw, snapshot: snapshot), snapshot: snapshot)
        }
        let prepared = try proposal(fields: ["project_id":firstProject.id.uuidString])
        guard case .workbench(let preparedCommand) = prepared.action else { throw WorkbenchExecutionChecks.Failure(detail: "source capture did not prepare a typed command") }
        try expect(try model.taskStore.load().isEmpty && model.workbenchPreview(preparedCommand).contains("Metadata does not establish responsibility"), "source capture preview must not write or infer responsibility")
        try model.executeWorkbench(prepared, approval: prepared.approve())
        let captured = try model.taskStore.load()[0]
        try expect(captured.sourceKey == current.taskSourceKey && captured.evidenceURL == current.sourceURL && captured.origin == .localSignal && captured.priority == .normal && captured.category == .importantEmail && model.context(NativeWorkflowModel.taskKey(captured.id)).projectID == firstProject.id && model.lastEmailCaptureTaskID == captured.id, "actual source capture must retain scoped provenance and explicit project")
        do { try model.executeWorkbench(prepared, approval: prepared.approve()); throw WorkbenchExecutionChecks.Failure(detail: "email capture replay executed") } catch WorkbenchCommandError.targetChanged { checks += 1 }
        let beforeTask = try Data(contentsOf: model.taskStore.fileURL), beforeOrganization = try Data(contentsOf: model.organizationStore.fileURL)
        let duplicate = try proposal(fields: ["title":"Do not overwrite", "priority":"urgent", "project_id":otherProject.id.uuidString, "date":Date.now.addingTimeInterval(86400).timeIntervalSince1970])
        try model.executeWorkbench(duplicate, approval: duplicate.approve())
        try expect(try Data(contentsOf: model.taskStore.fileURL) == beforeTask && Data(contentsOf: model.organizationStore.fileURL) == beforeOrganization && model.notice?.contains("Already tracked") == true && model.lastEmailCaptureTaskID == captured.id, "dedup must preserve exact existing task/project bytes")
        let changedTask = try proposal()
        try model.taskStore.complete(captured.id)
        do { try model.executeWorkbench(changedTask, approval: changedTask.approve()); throw WorkbenchExecutionChecks.Failure(detail: "changed captured task accepted old preview") } catch WorkbenchCommandError.targetChanged { checks += 1 }
        let completedBytes = try Data(contentsOf: model.taskStore.fileURL)
        let completedDuplicate = try proposal(); try model.executeWorkbench(completedDuplicate, approval: completedDuplicate.approve())
        try expect(try Data(contentsOf: model.taskStore.fileURL) == completedBytes && model.tasks.first?.state == .completed, "completed conversation tasks must not reopen")
        let changedSource = try proposal()
        current = try source(read: "read-2", lifetime: "choice-2"); model.emailTaskSources = { [current] in [current] }
        do { try model.executeWorkbench(changedSource, approval: changedSource.approve()); throw WorkbenchExecutionChecks.Failure(detail: "replaced email scope accepted old capture") } catch WorkbenchCommandError.targetChanged { checks += 1 }
        let expired = try proposal()
        current = try source(read: "read-2", lifetime: "choice-3", checked: .now.addingTimeInterval(-901)); model.emailTaskSources = { [current] in [current] }
        do { try model.executeWorkbench(expired, approval: expired.approve()); throw WorkbenchExecutionChecks.Failure(detail: "expired email metadata accepted capture") } catch WorkbenchCommandError.targetChanged { checks += 1 }
        current = try source(account: "another-mailbox"); model.emailTaskSources = { [current] in [current] }
        let another = try proposal(); try model.executeWorkbench(another, approval: another.approve())
        try expect(try model.taskStore.load().count == 2 && model.tasks.first(where: { $0.id == captured.id })?.state == .completed, "same provider IDs in another mailbox cannot reuse or modify old work")
        current = try source(message: "fallback", thread: "known-thread"); model.emailTaskSources = { [current] in [current] }
        let fallback = try model.taskStore.addSuggestion(.init(title: "Old scoped message", detail: "Keep this", sourceLabel: "Gmail", sourceKey: "gmail:fixture-mailbox:fallback", evidenceURL: current.sourceURL))
        let fallbackBytes = try Data(contentsOf: model.taskStore.fileURL)
        let fallbackProposal = try proposal(); try model.executeWorkbench(fallbackProposal, approval: fallbackProposal.approve())
        try expect(try Data(contentsOf: model.taskStore.fileURL) == fallbackBytes && model.lastEmailCaptureTaskID == fallback.task.id, "new thread metadata must keep its existing scoped message task")
        current = try source(message: "native", thread: "native-thread"); model.emailTaskSources = { [current] in [current] }
        let nativeBefore = try model.taskStore.load().count
        model.openEmailTaskCapture(current)
        try expect(model.capturePresented && model.emailCaptureSource == current && (try model.taskStore.load().count) == nativeBefore, "opening native source review must not save")
        let oldGeneration = model.localWorkGeneration; model.localWorkGeneration = UUID()
        model.saveEmailTaskCapture(source: current, generation: oldGeneration, title: "Stale form", detail: "No write", date: .now, priority: .high, projectID: nil)
        try expect(try model.taskStore.load().count == nativeBefore && model.capturePresented && model.error != nil, "replaced capture generation must retain work without writing")
        model.saveEmailTaskCapture(source: current, generation: model.localWorkGeneration, title: "Reviewed native email task", detail: "Explicit reviewed details", date: .now, priority: .high, projectID: otherProject.id)
        try expect(try model.taskStore.load().count == nativeBefore+1 && !model.capturePresented && model.emailCaptureSource == nil && model.error == nil && model.tasks.contains { $0.title == "Reviewed native email task" && $0.detail == "Explicit reviewed details" && $0.priority == .high }, "native review must apply the same guarded capture and clear prior form errors")
        current = try source(message: "rollback", thread: "rollback-thread"); model.emailTaskSources = { [current] in [current] }
        let rollback = try proposal(fields: ["project_id":firstProject.id.uuidString]), taskBytes = try Data(contentsOf: model.taskStore.fileURL), organizationBytes = try Data(contentsOf: model.organizationStore.fileURL)
        var sourceReads = 0
        model.emailTaskSources = {
            sourceReads += 1
            if sourceReads == 2 {
                try? FileManager.default.removeItem(at: model.organizationStore.fileURL)
                try? FileManager.default.createDirectory(at: model.organizationStore.fileURL, withIntermediateDirectories: false, attributes: [.posixPermissions:0o700])
            }
            return [current]
        }
        do { try model.executeWorkbench(rollback, approval: rollback.approve()); throw WorkbenchExecutionChecks.Failure(detail: "failed email project save reported success") } catch WorkbenchCommandError.targetChanged { checks += 1 }
        try expect(try Data(contentsOf: model.taskStore.fileURL) == taskBytes, "failed project linking must roll back the inserted email task exactly")
        try FileManager.default.removeItem(at: model.organizationStore.fileURL)
        try PrivateLocalStorage.writeData(organizationBytes, to: model.organizationStore.fileURL)
        model.emailTaskSources = { [current] in [current] }; model.reloadLocal()
        let query = try GmailSearchQuery(text: "synthetic", window: .week)
        func result(_ value: GmailSearchQuery) async throws -> GmailSearchResult {
            try await GmailAssistantSearchReader.read(query: value, validate: { try ProviderReadScope.validate() }, request: { input in
                let object: [String: Any]
                switch input.kind {
                case .list: object = ["messages":[["id":"read-result","threadId":"read-thread"]]]
                case .metadata: object = ["id":"read-result","threadId":"read-thread","labelIds":[],"internalDate":String(Int64(value.through.addingTimeInterval(-60).timeIntervalSince1970*1000)),"payload":["headers":[["name":"From","value":"Synthetic sender"],["name":"Subject","value":"Synthetic read result"]]]]
                }
                return try JSONSerialization.data(withJSONObject: object)
            })
        }
        let readResult = try await result(query)
        var reads = 0
        model.readGmailSearch = { request, scope in reads += 1; guard request == query, scope == "fixture-read-scope" else { throw WorkbenchReadError.unavailable }; return readResult }
        // The read dispatcher deliberately does not decode local work files.
        try PrivateLocalStorage.writeData(Data("invalid local fixture file".utf8), to: model.taskStore.fileURL)
        guard case .gmailSearch(let obtained) = try await model.executeWorkbenchRead(.searchGmail(query), expectedScope: "fixture-read-scope") else { throw WorkbenchExecutionChecks.Failure(detail:"wrong read result type") }
        try expect(obtained == readResult && reads == 1, "actual read dispatcher must work independently of corrupt local tasks")
        try PrivateLocalStorage.writeData(taskBytes, to: model.taskStore.fileURL)
        let revision = ConnectionRevision(), lease = revision.readLease(); _ = revision.beginReplacement()
        do { _ = try await ProviderReadScope.$leases.withValue([lease]) { try await model.executeWorkbenchRead(.searchGmail(query), expectedScope: "fixture-read-scope") }; throw WorkbenchExecutionChecks.Failure(detail: "stopped read reached callback") } catch ProviderReadScopeError.changed { checks += 1 }
        try expect(reads == 1, "stopped source reads must be rejected before callback")
        let wrongQuery = try GmailSearchQuery(text: "different", window: .week, through: query.through), wrongResult = try await result(wrongQuery)
        model.readGmailSearch = { _, _ in wrongResult }
        do { _ = try await model.executeWorkbenchRead(.searchGmail(query), expectedScope: "fixture-read-scope"); throw WorkbenchExecutionChecks.Failure(detail: "mismatched source result accepted") } catch WorkbenchCommandError.targetChanged { checks += 1 }
        let liveRevision = ConnectionRevision(), liveLease = liveRevision.readLease()
        model.readGmailSearch = { _, _ in _ = liveRevision.beginReplacement(); return readResult }
        do { _ = try await ProviderReadScope.$leases.withValue([liveLease]) { try await model.executeWorkbenchRead(.searchGmail(query), expectedScope: "fixture-read-scope") }; throw WorkbenchExecutionChecks.Failure(detail: "revoked source result published") } catch ProviderReadScopeError.changed { checks += 1 }
        return checks
    }
}
