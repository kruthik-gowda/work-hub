import Foundation
import WorkHubCore

private actor ReviewWorkflowFixture {
    let head = String(repeating:"a",count:40)
    let model = try! LocalOllamaMeetingModel(name:"fixture:4b",digest:String(repeating:"d",count:64))
    let target = GitLabConversationTarget(id:7,projectID:9,iid:3,url:URL(string:"https://gitlab.example/team/repo/-/merge_requests/3")!,expectedHead:String(repeating:"a",count:40))
    var changed = false
    var chats = 0
    var taskID = ""
    var emptyTask = false
    func setTask(_ id: String) { taskID = id }
    func proposeEmptyTask() { emptyTask = true }
    func change() { changed = true }
    func context() async throws -> GitLabCodeContext {
        try await GitLabCodeReader.read(target:target,root:URL(string:"https://gitlab.example")!,validate:{ try ProviderReadScope.validate() },request:{ input in try await self.code(input) })
    }
    func code(_ input: GitLabCodeRequest) throws -> GitLabConversationResponse {
        let payload: Any
        if input.page == nil { let sha = changed ? String(repeating:"c",count:40) : head; payload = ["id":7,"project_id":9,"iid":3,"web_url":target.url.absoluteString,"sha":sha,"diff_refs":["head_sha":sha,"base_sha":String(repeating:"b",count:40)]] }
        else { payload = [["old_path":"file.swift","new_path":"file.swift","deleted_file":false,"diff":"@@ -1 +1 @@\n-old\n+const value = input.trim();\n"]] }
        return .init(data:try JSONSerialization.data(withJSONObject:payload),nextPage:"")
    }
    func transport(_ request: URLRequest) throws -> (Data,HTTPURLResponse) {
        let value: [String:Any]
        if request.url!.lastPathComponent == "tags" { value = ["models":[["name":model.name,"digest":model.digest]]] }
        else {
            chats += 1
            let raw = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
            if emptyTask, raw["format"] != nil { return (Data(#"{"error":"structured output is unavailable"}"#.utf8),HTTPURLResponse(url:request.url!,statusCode:501,httpVersion:nil,headerFields:nil)!) }
            let messages = raw["messages"] as! [[String:String]]
            let content: String
            if messages[0]["content"] == LocalCodeReview.instructions { content = #"{"summary":"Input context unknown.","findings":[{"kind":"question","line":1,"quote":"input.trim()","detail":"Verify whether input can be null."}]}"# }
            else if emptyTask { content = #"{"explanation":"Create the requested temporary task.","commands":[{"type":"create_task","title":"Temporary agent verification","text":"","date":"2024-05-21","priority":"normal","category":"task"}]}"# }
            else { content = String(decoding:try JSONSerialization.data(withJSONObject:["explanation":"Append a reviewed verification step.","commands":[["type":"set_work_plan","target_id":taskID,"plan":["steps":["Check logs"],"depends_on":[]]]]]),as:UTF8.self) }
            value = ["model":model.name,"done":true,"done_reason":"stop","message":["role":"assistant","content":content]]
        }
        return (try JSONSerialization.data(withJSONObject:value),HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!)
    }
}
@MainActor
enum AgentReviewExecutionChecks {
    static func run(root: URL, defaults: UserDefaults) async throws -> Int {
        var count = 0
        func expect(_ condition: Bool, _ detail: String) throws { if !condition { throw WorkbenchExecutionChecks.Failure(detail:detail) }; count += 1 }
        func finish(_ busy: () -> Bool) async throws { let deadline = ContinuousClock.now.advanced(by:.seconds(5)); while busy(), ContinuousClock.now < deadline { await Task.yield() }; if busy() { throw WorkbenchExecutionChecks.Failure(detail:"Synthetic agent/review operation did not finish") } }
        let model = NativeWorkflowModel(taskStore:.init(fileURL:root.appendingPathComponent("tasks.json")),workflowStore:.init(fileURL:root.appendingPathComponent("workflow.json")),organizationStore:.init(fileURL:root.appendingPathComponent("organization.json")),notesStore:.init(fileURL:root.appendingPathComponent("notes.json")),meetingStore:.init(fileURL:root.appendingPathComponent("meetings.json")),defaults:defaults)
        let fixture = ReviewWorkflowFixture(), setup = LocalModelSetup(root:root.appendingPathComponent("models")), chosen = await fixture.model
        setup.models = [chosen]
        let entry = NativeReviewEntry(id:"fixture-review",title:"Fixture MR",reference:"team/repo!3",provider:"GitLab",authored:false,url:URL(string:"https://gitlab.example/team/repo/-/merge_requests/3")!,version:String(repeating:"a",count:40),activity:"Synthetic",pipeline:"Unknown",coverage:"Fixture only",updatedAt:.now,sourceFresh:true)
        model.reviews = [entry]
        let review = LocalReviewSession(owner:model,item:entry,setup:setup,current:{ true },read:{ try await fixture.context() })
        review.transport = { try await fixture.transport($0) }; review.modelID = chosen.id
        review.fetch(); try await finish { review.busy }
        try expect(review.valid && review.snapshot?.files.count == 1 && review.reports.isEmpty,"Actual code read/prompt gate failed")
        review.review(); try await finish { review.busy }
        guard let finding = review.reports["file.swift"]?.findings.first else { throw WorkbenchExecutionChecks.Failure(detail:"Grounded line-1 finding missing") }
        try expect(try model.taskStore.load().isEmpty && model.progress(entry).draft.isEmpty,"Code review saved work automatically")
        review.prepareDraft(finding)
        try expect(review.pendingDraft?.contains(entry.version) == true && review.pendingDraft?.contains(chosen.id) == true,"Draft preview omitted commit/model provenance")
        await review.saveDraft()
        try expect(try model.workflowStore.load().reviews[entry.id]?.draft.contains("input.trim()") == true,"Reviewed draft did not use the conflict-checked native save path")
        review.prepareDraft(finding)
        try model.workflowStore.changeReview(id:entry.id,action:"Newer user draft") { $0.draft = "Newer saved user text" }
        await review.saveDraft()
        try expect(try model.workflowStore.load().reviews[entry.id]?.draft == "Newer saved user text","Review overwrote newer saved wording")
        let project = WorkProject(name:"Fresh project")
        try model.organizationStore.change { document in
            document.projects.append(project)
            var context = WorkContext(); context.projectID = project.id; document.contexts[NativeWorkflowModel.sourceKey(entry.id)] = context
        }
        await review.capture(finding)
        let captured = try model.taskStore.load()[0]
        try expect(captured.priority == .normal && captured.detail.contains(chosen.id) && captured.sourceKey?.contains(entry.version) == true,"Finding task lost neutral priority/commit/model identity")
        try expect(try model.organizationStore.load().contexts[NativeWorkflowModel.taskKey(captured.id)]?.projectID == project.id,"Code verification used a cached project instead of the saved mapping")
        try model.taskStore.complete(captured.id); await review.capture(finding)
        try expect(try model.taskStore.load().count == 1 && model.taskStore.load()[0].state == .completed,"Repeated finding capture duplicated or reopened completed work")
        await fixture.change(); await review.capture(finding)
        try expect(try model.taskStore.load().count == 1 && review.status.contains("changed"),"Changed remote head authorized a local finding write")
        review.modelID = "different-model"
        try expect(review.reports.isEmpty && review.pendingDraft == nil,"Changed local model retained actionable old findings")
        let stale = GitLabAssistantConversationChoice(target:await fixture.target,title:entry.title,reference:entry.reference,connectionRevision:GitLabConnection.currentRevision+1)
        do { _ = try await GitLabConnection.fetchCodeContext(stale); throw WorkbenchExecutionChecks.Failure(detail:"Stale code adapter reached credentials") } catch ProviderReadScopeError.changed { count += 1 }
        let github = try GitHubCodeTarget(url:URL(string:"https://github.com/team/repo/pull/3")!,expectedUpdatedAt:"2026-11-16T00:00:00Z")
        do { _ = try await GitHubConnection.fetchCodeContext(github,expectedRevision:GitHubConnection.currentRevision+1); throw WorkbenchExecutionChecks.Failure(detail:"Stale GitHub code adapter reached credentials") } catch ProviderReadScopeError.changed { count += 1 }
        let task = try model.taskStore.add(title:"Verify deployment",detail:"Keep this detail")
        model.reloadLocal(); await fixture.setTask(NativeWorkflowModel.taskKey(task.id))
        let agent = LocalAgentSession(owner:model,question:"Break Verify deployment into steps",setup:setup); agent.transport = { try await fixture.transport($0) }; agent.modelID = chosen.id
        agent.prepare()
        try expect(!agent.preview.contains(entry.title) && !agent.preview.isEmpty,"Agent included review titles without separate opt-in")
        agent.generate(); try await finish { agent.busy }
        try expect(agent.proposals.count == 1 && model.context(NativeWorkflowModel.taskKey(task.id)).plan == nil,"Agent changed local work before approval")
        agent.review(0); try expect(agent.changePreview.contains("Check logs"),"Agent exact change preview missing")
        agent.applyReviewed()
        try expect(try model.organizationStore.load().contexts[NativeWorkflowModel.taskKey(task.id)]?.plan?.steps.count == 1,"Approved agent proposal did not execute through native workbench")
        agent.applyReviewed()
        try expect(try model.organizationStore.load().contexts[NativeWorkflowModel.taskKey(task.id)]?.plan?.steps.count == 1,"Agent approval replay duplicated work")
        agent.prepare(); agent.generate(); try await finish { agent.busy }; agent.review(0)
        try model.taskStore.edit(task.id,title:task.title,detail:"Newer task text")
        agent.applyReviewed()
        try expect(try model.taskStore.load().first { $0.id == task.id }?.detail == "Newer task text" && agent.status.contains("changed"),"Stale model plan overwrote changed local work")
        agent.question = "A new question"
        try expect(agent.preview.isEmpty && agent.proposals.isEmpty && agent.selectedIndex == nil,"Changed intent kept old agent approval")
        agent.prepare(); agent.generate(); try await finish { agent.busy }; agent.review(0)
        agent.generate()
        let cleared = agent.selectedIndex == nil && agent.changePreview.isEmpty && agent.proposals.isEmpty
        try await finish { agent.busy }
        try expect(cleared && agent.selectedIndex == nil,"Regenerating proposals retained approval for an earlier change preview")
        await fixture.proposeEmptyTask()
        agent.question = "Create Temporary agent verification today with normal priority"
        agent.prepare(); agent.generate(); try await finish { agent.busy }; agent.review(0); agent.applyReviewed()
        try expect(try model.taskStore.load().contains { $0.title == "Temporary agent verification" && $0.detail.contains(chosen.id) && !$0.detail.hasSuffix("\n") && Calendar.current.isDateInToday($0.scheduledFor) },"Agent lost the user's literal day or rejected an empty-description task after provenance")
        model.undoCapture()
        try expect(try !model.taskStore.load().contains { $0.title == "Temporary agent verification" },"Native Undo capture failed to remove only the disposable agent task")
        return count
    }
}
