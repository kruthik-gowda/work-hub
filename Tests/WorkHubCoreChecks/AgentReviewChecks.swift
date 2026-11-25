import Foundation
import WorkHubCore

private actor DiffFixture {
    var reads = 0
    var changed = false
    var forbidden = false
    let url = URL(string:"https://gitlab.example/team/repo/-/merge_requests/3")!
    let head = String(repeating:"a",count:40)
    func request(_ input: GitLabCodeRequest) throws -> GitLabConversationResponse {
        reads += 1
        if forbidden { throw URLError(.userAuthenticationRequired) }
        if input.page == nil {
            let sha = changed && reads > 1 ? String(repeating:"c",count:40) : head
            return .init(data:try JSONSerialization.data(withJSONObject:["id":7,"project_id":9,"iid":3,"web_url":url.absoluteString,"sha":sha,"diff_refs":["head_sha":sha,"base_sha":String(repeating:"b",count:40)]]))
        }
        return .init(data:try JSONSerialization.data(withJSONObject:[["old_path":"file.swift","new_path":"file.swift","deleted_file":false,"diff":"@@ -1 +1 @@\n-old\n+const value = input.trim();\n"]]),nextPage:"")
    }
    func retag() { changed = true }
}
enum AgentReviewChecks {
    struct Failure: Error { let detail: String }
    static func expect(_ value: Bool, _ detail: String) throws { if !value { throw Failure(detail:detail) } }
    static func rejects(_ body: () throws -> Void) throws { do { try body() } catch { return }; throw Failure(detail:"Invalid agent/review input accepted") }
    static func target() -> GitLabConversationTarget { .init(id:7,projectID:9,iid:3,url:URL(string:"https://gitlab.example/team/repo/-/merge_requests/3")!,expectedHead:String(repeating:"a",count:40)) }
    static func file() throws -> ReviewCodeFile { try GitLabCodeReader.file(path:"file.swift",diff:"@@ -1 +1 @@\n-old\n+const value = input.trim();\n",deleted:false,unavailable:false) }
    static func diffLines() throws {
        let file = try file(); try expect(file.lines.count == 1 && file.lines[0].number == 1 && file.lines[0].side == "new", "New line projection failed")
        let deletion = try GitLabCodeReader.file(path:"old.swift",diff:"@@ -10,2 +10,0 @@\n-first\n-second\n",deleted:true,unavailable:false)
        try expect(deletion.lines.map(\.number) == [10,11] && deletion.lines.allSatisfy { $0.side == "old" },"Deleted-side numbering failed")
        for patch in ["@@ bad @@\n+x","@@ -1 +1 @@\n+x","@@ -1 +1 @@\n-x\n+y\n+z","payload without a hunk"] { try rejects { _ = try GitLabCodeReader.file(path:"a",diff:patch,deleted:false,unavailable:false) } }
        for path in ["../secret","/abs","a\\b","a//b","a:token"] { try rejects { _ = try GitLabCodeReader.file(path:path,diff:"",deleted:false,unavailable:false) } }
        let binary = try GitLabCodeReader.file(path:"image.png",diff:"Binary files differ",deleted:false,unavailable:false)
        try expect(binary.lines.isEmpty && binary.partial,"Binary diff became reviewed-empty code")
        let lines = (0..<500).map { "+line \($0)" }.joined(separator:"\n")
        let clipped = try GitLabCodeReader.file(path:"a",diff:"@@ -0,0 +1,500 @@\n"+lines,deleted:false,unavailable:false)
        try expect(clipped.partial && clipped.lines.count <= 160 && clipped.prompt.utf8.count < 6000,"Large diff escaped prefix limits")
    }
    static func diffRead() async throws {
        let fixture = DiffFixture()
        let result = try await GitLabCodeReader.read(target:target(),root:URL(string:"https://gitlab.example")!,validate:{},request:{ try await fixture.request($0) })
        try expect(await fixture.reads == 3 && result.files.count == 1 && result.usable(),"Reader did not check identity around one bounded diff page")
        let link = result.link(file:result.files[0],line:result.files[0].lines[0])!
        try expect(link.absoluteString.contains("/-/blob/"+String(repeating:"a",count:40)+"/file.swift#L1") && result.coverage.contains("Tests") == false,"Host blob link lost commit/line identity")
        let changed = DiffFixture(); await changed.retag()
        do { _ = try await GitLabCodeReader.read(target:target(),root:URL(string:"https://gitlab.example")!,validate:{},request:{ try await changed.request($0) }); throw Failure(detail:"Changed commit published code") } catch GitLabConversationError.changed { }
        let stopped = ConnectionRevision(); let lease = stopped.readLease(); _ = stopped.beginReplacement()
        do { _ = try await ProviderReadScope.$leases.withValue([lease]) { try await GitLabCodeReader.read(target:target(),root:URL(string:"https://gitlab.example")!,validate:{ try ProviderReadScope.validate() },request:{ _ in throw Failure(detail:"Stopped read reached transport") }) }; throw Failure(detail:"Stopped scope read code") } catch ProviderReadScopeError.changed { }
    }
    static func findings() throws {
        let f = try file()
        let good = try LocalCodeReview.parse(#"{"summary":"Nullability context is missing.","findings":[{"kind":"question","line":1,"quote":"input.trim()","detail":"Check whether input can be null before calling trim."}]}"#,file:f)
        try expect(good.findings.count == 1 && good.findings[0].line.number == 1 && good.findings[0].draft.contains("Tests were not run"),"Line 1 or exact evidence was rejected")
        for row in [#"{"kind":"bug","line":99,"quote":"input.trim()","detail":"Invented line"}"#,#"{"kind":"bug","line":1,"quote":"fetch(secret)","detail":"Invented quote"}"#,#"{"kind":"bug","line":true,"quote":"input.trim()","detail":"Boolean line"}"#] {
            let result = try LocalCodeReview.parse("{\"summary\":\"Sample\",\"findings\":["+row+"]}",file:f)
            try expect(result.findings.isEmpty && result.rejected == 1,"Unsupported finding escaped evidence checks")
        }
        try rejects { _ = try LocalCodeReview.parse(#"{"summary":"Safe","findings":[],"approve":true}"#,file:f) }
        do { _ = try LocalCodeReview.parse("```json\n{}\n```",file:f); throw Failure(detail:"Malformed model response accepted") } catch LocalModelError.invalid { }
    }
    static func snapshot() throws -> (WorkbenchSnapshot,DailyTask) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("agent-snapshot-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = DailyTaskStore(fileURL:root.appendingPathComponent("tasks.json")); let task = try store.add(title:"Verify deployment",detail:"User's local task")
        let item = WorkbenchItem(id:"task:"+task.id.uuidString,title:task.title,kind:.task,active:true,version:nil)
        let review = WorkbenchItem(id:"source:review",title:"Private MR title",kind:.review,active:true,version:String(repeating:"a",count:40))
        return (.init(tasks:[task],organization:.init(),workflow:.init(),items:[item,review]),task)
    }
    static func agentScope() throws {
        let (snapshot,_) = try snapshot(), question = "Help break down my deployment task"
        let context = try LocalAgentPlan.context(question:question,snapshot:snapshot)
        try expect(!context.prompt.contains("Private MR title") && !context.itemIDs.contains("source:review"),"Local planner included provider metadata without opt-in")
        let included = try LocalAgentPlan.context(question:question,snapshot:snapshot,includeReviewMetadata:true)
        try expect(included.prompt.contains("Private MR title"),"Explicit review metadata opt-in failed")
        for payload in [#"{"explanation":"Send","commands":[{"type":"send_slack","text":"hi"}]}"#,#"{"explanation":"Guess","commands":[{"type":"focus_item","target_id":"source:review"}]}"#] {
            try rejects { _ = try LocalAgentPlan.parse(payload,question:question,context:context,snapshot:snapshot) }
        }
        var large = snapshot.organization
        large.projects = (0..<8).map { WorkProject(name:String($0)+String(repeating:"本",count:90),outcome:String(repeating:"詳",count:200)) }
        let bounded = try LocalAgentPlan.context(question:String(repeating:"न",count:600),snapshot:.init(tasks:snapshot.tasks,organization:large,workflow:snapshot.workflow,items:snapshot.items))
        try expect(bounded.prompt.utf8.count <= 12_000,"A multilingual catalogue did not fit the exact local prompt budget")
    }
    static func agentActions() throws {
        let (base,task) = try snapshot(), id = "task:"+task.id.uuidString
        var organization = base.organization
        var context = WorkContext(); let oldStep = WorkPlanStep(title:"Completed verification",completedAt:Date(timeIntervalSinceReferenceDate:0.123456789)); context.plan = .init(steps:[oldStep]); organization.contexts[id] = context
        let snapshot = WorkbenchSnapshot(tasks:base.tasks,organization:organization,workflow:base.workflow,items:base.items)
        let question = "Break down Verify deployment into steps", input = try LocalAgentPlan.context(question:question,snapshot:snapshot)
        let raw = try JSONSerialization.data(withJSONObject:["explanation":"Append a reviewed plan","commands":[["type":"set_work_plan","target_id":id,"plan":["steps":["Inspect logs"],"depends_on":[]]]]])
        let plan = try LocalAgentPlan.parse(String(decoding:raw,as:UTF8.self),question:question,context:input,snapshot:snapshot)
        try expect(plan.commands[0].plan?.steps.first == oldStep && plan.commands[0].plan?.steps.last?.title == "Inspect logs", "Agent erased existing/completed work")
        let complete = "{\"explanation\":\"Complete\",\"commands\":[{\"type\":\"complete_task\",\"target_id\":\""+id+"\"}]}"
        try rejects { _ = try LocalAgentPlan.parse(complete,question:"What happens if I complete it?",context:LocalAgentPlan.context(question:"What happens if I complete it?",snapshot:snapshot),snapshot:snapshot) }
        let accepted = try LocalAgentPlan.parse(complete,question:"Please complete Verify deployment",context:LocalAgentPlan.context(question:"Please complete Verify deployment",snapshot:snapshot),snapshot:snapshot)
        try expect(accepted.commands.count == 1,"Explicit local completion was blocked")
        let edited = WorkbenchSnapshot(tasks:base.tasks,organization:.init(),workflow:base.workflow,items:base.items)
        try rejects { _ = try LocalAgentPlan.parse(complete,question:question,context:input,snapshot:edited) }
        let projectQuestion = "Create project Release readiness"
        let project = try LocalAgentPlan.parse(#"{"explanation":"Create the requested local project","commands":[{"type":"create_project","title":"Release readiness","text":"Check release quality","keywords":["release"],"color":"teal"}]}"#,question:projectQuestion,context:LocalAgentPlan.context(question:projectQuestion,snapshot:snapshot),snapshot:snapshot)
        try expect(project.commands.first?.kind == .createProject,"Advertised project color/fields did not match the native command contract")
        var completed = task; completed.state = .completed
        let resolved = WorkbenchSnapshot(tasks:[completed],organization:.init(),workflow:.init(),items:[.init(id:id,title:task.title,kind:.task,active:false,version:nil)])
        let reopenQuestion = "Reopen Verify deployment", reopenContext = try LocalAgentPlan.context(question:reopenQuestion,snapshot:resolved)
        let reopened = try LocalAgentPlan.parse("{\"explanation\":\"Reopen requested work\",\"commands\":[{\"type\":\"reopen_task\",\"target_id\":\""+id+"\"}]}",question:reopenQuestion,context:reopenContext,snapshot:resolved)
        try expect(reopened.commands.first?.kind == .reopenTask && reopenContext.prompt.contains("completed"),"Explicit reopening could not see a bounded resolved-task sample")
        let datedQuestion = "Add Check release tomorrow"
        let dated = try LocalAgentPlan.parse(#"{"explanation":"Create requested task","commands":[{"type":"create_task","title":"Check release","text":"Check before release","date":"tomorrow","priority":"normal","category":"task"}]}"#,question:datedQuestion,context:LocalAgentPlan.context(question:datedQuestion,snapshot:snapshot),snapshot:snapshot)
        try expect(dated.commands.first?.date != nil,"Literal requested task day did not normalize through native date guards")
        for text in ["", "Check before release"] {
            let row: [String:Any] = ["explanation":"Create requested task","commands":[["type":"create_task","title":"Check release","text":text,"date":"tomorrow","priority":"normal","category":"task"]]]
            let result = try LocalAgentPlan.parse(String(decoding:JSONSerialization.data(withJSONObject:row),as:UTF8.self),question:datedQuestion,context:LocalAgentPlan.context(question:datedQuestion,snapshot:snapshot),snapshot:snapshot,modelIdentity:"fixture@digest")
            try expect(result.commands.first?.text?.contains("fixture@digest") == true && result.commands.first?.text?.hasSuffix("\n") == false,"Empty description made host provenance invalidate a valid task")
        }
        let inventedDay = #"{"explanation":"Create task","commands":[{"type":"create_task","title":"Check release","text":"","date":"2024-05-21","priority":"normal","category":"task"}]}"#
        let dayResolved = try LocalAgentPlan.parse(inventedDay,question:datedQuestion,context:LocalAgentPlan.context(question:datedQuestion,snapshot:snapshot),snapshot:snapshot)
        try expect(dayResolved.commands.first?.date == Calendar.current.date(byAdding:.day,value:1,to:Calendar.current.startOfDay(for:.now)),"Model's invented training date overrode the user's literal tomorrow")
        for ambiguous in ["Create Check release", "Create Check release today or tomorrow", "Create Check release not today"] {
            try rejects { _ = try LocalAgentPlan.parse(inventedDay,question:ambiguous,context:LocalAgentPlan.context(question:ambiguous,snapshot:snapshot),snapshot:snapshot) }
        }
    }
}

private actor GitHubDiffFixture {
    var reads = 0
    var changed = false
    var badLink = false
    let target = try! GitHubCodeTarget(url:URL(string:"https://github.com/team/repo/pull/3")!,expectedUpdatedAt:"fixture-stamp")
    func change() { changed = true }
    func poisonLink() { badLink = true }
    func request(_ input: GitHubCodeRequest) throws -> GitLabConversationResponse {
        reads += 1
        let value: Any
        if input.page == nil { value = ["number":3,"html_url":target.url.absoluteString,"updated_at":"fixture-stamp","changed_files":1,"head":["sha":String(repeating:changed && reads > 1 ? "c" : "a",count:40),"repo":["full_name":"author/fork"]],"base":["sha":String(repeating:"b",count:40),"repo":["full_name":"team/repo"]]] }
        else { value = [["filename":"file.swift","status":"modified","patch":"@@ -1 +1 @@\n-old\n+const value = input.trim();\n"]] }
        return .init(data:try JSONSerialization.data(withJSONObject:value),link:badLink && input.page != nil ? "<https://evil.example/files?page=2&per_page=20>; rel=\"next\"" : nil)
    }
}
extension AgentReviewChecks {
    static func github() async throws {
        let fixture = GitHubDiffFixture(), target = await fixture.target
        let result = try await GitHubCodeReader.read(target:target,validate:{},request:{ try await fixture.request($0) })
        try expect(await fixture.reads == 3 && result.head == String(repeating:"a",count:40),"GitHub files skipped before/after head checks")
        let link = result.link(file:result.files[0],line:result.files[0].lines[0])!
        try expect(link.absoluteString == "https://github.com/author/fork/blob/"+String(repeating:"a",count:40)+"/file.swift#L1","Fork finding link pointed at the base repository")
        let deleted = try GitLabCodeReader.file(path:"gone.swift",diff:"@@ -1 +0,0 @@\n-old\n",deleted:true,unavailable:false)
        try expect(result.link(file:deleted,line:deleted.lines[0]) == nil,"GitHub old-side link guessed that the target tip was the patch merge-base")
        let changed = GitHubDiffFixture(); await changed.change()
        do { _ = try await GitHubCodeReader.read(target:target,validate:{},request:{ try await changed.request($0) }); throw Failure(detail:"Changed GitHub head accepted") } catch GitLabConversationError.changed { }
        let bad = GitHubDiffFixture(); await bad.poisonLink()
        do { _ = try await GitHubCodeReader.read(target:target,validate:{},request:{ try await bad.request($0) }); throw Failure(detail:"Cross-origin file pagination accepted") } catch GitLabConversationError.invalidResponse { }
        for url in ["https://evil.example/team/repo/pull/3","https://github.com/team/repo/issues/3","https://user@github.com/team/repo/pull/3","https://github.com/team/repo/pull/3?token=x"] { try rejects { _ = try GitHubCodeTarget(url:URL(string:url)!,expectedUpdatedAt:"stamp") } }
    }
}
