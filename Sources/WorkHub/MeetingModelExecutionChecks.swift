import Foundation
import WorkHubCore

private actor MeetingModelFixture {
    var posts = 0
    var retag = false
    var delay = false
    let first = try! LocalOllamaMeetingModel(name:"fixture:4b",digest:String(repeating:"a",count:64))
    let second = try! LocalOllamaMeetingModel(name:"fixture:9b",digest:String(repeating:"b",count:64))
    func changed() { retag = true }
    func delayed() { delay = true }
    func read(_ request: URLRequest) async throws -> (Data,HTTPURLResponse) {
        let value: [String:Any]
        if request.url!.lastPathComponent == "tags" {
            value = ["models":[["name":first.name,"digest":retag ? String(repeating:"c",count:64) : first.digest],["name":second.name,"digest":retag ? String(repeating:"c",count:64) : second.digest]]]
        } else {
            posts += 1
            if delay { try await Task.sleep(for:.milliseconds(100)) }
            try Task.checkCancellation()
            let requestBody = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
            let prompt = (requestBody["messages"] as! [[String:String]])[1]["content"]!
            let content: String
            if prompt.contains("Combine these local meeting section notes") {
                content = #"{"summary":"Review proposed; ownership unconfirmed [N1] [N2].","citations":["[N1]","[N2]"]}"#
            } else {
                content = #"{"summary":"Review proposed; ownership unconfirmed.","actions":[{"title":"Review deployment","detail":"Confirm ownership before doing the review.","evidence":"I will review the deployment tomorrow.","priority":"normal"}]}"#
            }
            value = ["model":requestBody["model"]!,"done":true,"done_reason":"stop","message":["role":"assistant","content":content]]
        }
        return (try JSONSerialization.data(withJSONObject:value),HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!)
    }
}
@MainActor
enum MeetingModelExecutionChecks {
    static func run(root: URL, defaults: UserDefaults) async throws -> Int {
        var count = 0
        func expect(_ value: Bool, _ detail: String) throws { if !value { throw WorkbenchExecutionChecks.Failure(detail:detail) }; count += 1 }
        func finish(_ assistant: MeetingAssistant) async throws {
            let deadline = ContinuousClock.now.advanced(by:.seconds(5))
            while assistant.busy, ContinuousClock.now < deadline { await Task.yield() }
            if assistant.busy { assistant.cancelAnalysis(); throw WorkbenchExecutionChecks.Failure(detail:"Synthetic meeting analysis did not finish") }
        }
        let setup = LocalModelSetup(root:root), fixture = MeetingModelFixture()
        let first = await fixture.first, second = await fixture.second
        setup.models = [first,second]
        let assistant = MeetingAssistant(defaults:defaults,modelSetup:setup,projectLoader:{ [] })
        try expect(Set(HubPage.navigationOrder) == Set(HubPage.allCases) && HubPage.navigationOrder.count == 9 && HubPage.navigationOrder.prefix(3) == [.overview,.inbox,.projects],"View menu shortcuts and sidebar order diverged")
        try expect(!CapturePresentation(state:"Preparing").canPause && CapturePresentation(state:"Preparing").canStop && CapturePresentation(state:"Preparing").label.contains("not listening"),"Preparing was mislabeled listening or could not be canceled")
        for state in ["Idle","Paused","Stopped","Stopping"] {
            try expect(!CapturePresentation(state:state).canPause && !CapturePresentation(state:state).canStop,"Inactive/finalizing capture exposed active Pause or Stop")
        }
        try expect(CapturePresentation(state:"Listening").canPause && CapturePresentation(state:"Listening").canStop,"Live capture lost menu controls")
        assistant.modelTransport = { try await fixture.read($0) }
        try expect(assistant.summaryBackend == .ollama && assistant.summaryModel == nil,"Meeting default silently chose an unselected model")
        assistant.text = "I will review the deployment tomorrow. "+String(repeating:"Synthetic status only; no accepted assignment. ",count:180)
        assistant.prepareReview(); assistant.analyze()
        try expect(!assistant.busy && assistant.status.contains("Choose an installed Ollama model"),"Missing selected model fell back or started inference")
        assistant.chooseSummaryModel(first.id)
        let restored = MeetingAssistant(defaults:defaults,modelSetup:setup,projectLoader:{ [] })
        try expect(restored.summaryModel == first && restored.summaryBackend == .ollama,"Explicit summary model selection was not preserved")
        assistant.summaryLanguage = .asSpoken; assistant.romanizedTranscript = true
        let preferences = MeetingAssistant(defaults:defaults,modelSetup:setup,projectLoader:{ [] })
        try expect(preferences.summaryLanguage == .asSpoken && preferences.romanizedTranscript && preferences.text.isEmpty,"Personal output/display preferences were not preserved separately from temporary text")
        assistant.summaryLanguage = .english
        assistant.prepareReview()
        try expect(assistant.preview.contains(OllamaMeetingReasoner.instructions) && assistant.preview.contains(first.name),"Exact local meeting preview omitted backend/instructions")
        assistant.analyze(); try await finish(assistant)
        let initialPosts = await fixture.posts
        try expect(initialPosts >= 3 && assistant.summaryIsCurrent && assistant.meetingSummary.contains("[sections 1]") && assistant.sectionSummaries.count >= 2,"Actual app did not analyze every section and combine local Ollama notes")
        try expect(assistant.drafts.count == 1 && assistant.accepted.isEmpty && assistant.analysisCoverage.contains(first.digest.prefix(8)),"App saved automatically or lost model/evidence coverage")
        assistant.prepareReview(); assistant.analyze(); try await finish(assistant)
        try expect(await fixture.posts == initialPosts && assistant.summaryIsCurrent,"Successful section/rollup cache was not reused for identical model and text")
        let retainedText = assistant.text
        assistant.summaryLanguage = .asSpoken
        assistant.analyze()
        let languagePosts = await fixture.posts
        try expect(!assistant.summaryIsCurrent && assistant.meetingSummary.isEmpty && assistant.text == retainedText && languagePosts == initialPosts,"Output language reused cached English results, changed transcript or performed unreviewed inference")
        assistant.summaryLanguage = .english
        assistant.chooseSummaryModel(second.id)
        try expect(assistant.meetingSummary.isEmpty && assistant.drafts.isEmpty && !assistant.summaryIsCurrent && !assistant.text.isEmpty,"Changing model retained stale AI results or erased source text")
        assistant.analyze()
        try expect(!assistant.busy && assistant.status.contains("Review its exact input again"),"Changed model reused a previously reviewed preview")
        assistant.prepareReview(); assistant.analyze(); try await finish(assistant)
        try expect(await fixture.posts > initialPosts && assistant.analysisCoverage.contains(second.digest.prefix(8)),"Another model reused previous inference/cache")
        await fixture.changed()
        assistant.prepareReview(); assistant.analyze(); try await finish(assistant)
        try expect(!assistant.summaryIsCurrent && assistant.drafts.isEmpty && assistant.status.contains("changed"),"Retagged model reused cached accepted analysis")
        let isolated = LocalModelSetup(isolated:true,root:root.appendingPathComponent("isolated"))
        let captureSuite = "WorkHub.CaptureControls."+UUID().uuidString, captureDefaults = UserDefaults(suiteName:captureSuite)!
        defer { captureDefaults.removePersistentDomain(forName:captureSuite) }
        let recovery = MeetingAssistant(defaults:captureDefaults,modelSetup:isolated,projectLoader:{ [] })
        recovery.toggleCompact()
        try expect(recovery.captureWindowLevel == .floating && recovery.minimumContentSize.height == 200,"Compact capture lost its overlay level or safe minimum size")
        recovery.toggleCompact()
        try expect(recovery.captureWindowLevel == .normal && recovery.minimumContentSize.height == 540,"Full notes can obscure chat or shrink below its pinned controls")
        try expect(recovery.whisperLanguage == .englishHindi && recovery.summaryLanguage == .english && !recovery.includeMicrophone && !recovery.participantConsent,"Fresh capture defaults changed privacy or output-language boundaries")
        recovery.whisperLanguage = .english
        let restoredCapture = MeetingAssistant(defaults:captureDefaults,modelSetup:isolated,projectLoader:{ [] })
        try expect(restoredCapture.whisperLanguage == .english,"Saved speech language was overridden by the new default")
        recovery.text = "Invented retained text."; recovery.partial = ["Synthetic input":"Final invented words."]; recovery.state = "Listening"; recovery.elapsedSeconds = 11_048
        recovery.stop(paused:true)
        let stopDeadline = ContinuousClock.now.advanced(by:.seconds(5))
        while recovery.state == "Stopping", ContinuousClock.now < stopDeadline { await Task.yield() }
        try expect(recovery.state == "Paused" && recovery.text.contains("Invented retained text.") && recovery.text.contains("Final invented words.") && recovery.partial.isEmpty && recovery.elapsedLabel == "03:04:08","Pause/finalization lost temporary words or the multi-hour timer")
        let kept = recovery.text; recovery.start()
        try expect(recovery.state == "Paused" && recovery.text == kept && recovery.status.contains("Confirm"),"Resume bypassed participant consent or cleared retained notes")
        isolated.installSpeech(); isolated.installOllama(.compact); isolated.checkOllama(); isolated.openOllama(); isolated.cancel()
        try expect(!isolated.busy && isolated.models.isEmpty && isolated.installedSpeech == nil && isolated.status.contains("Synthetic fixture"),"Fixture model setup escaped its action gates")
        let cancellableFixture = MeetingModelFixture(); await cancellableFixture.delayed()
        let cancelled = MeetingAssistant(defaults:defaults,modelSetup:setup,projectLoader:{ [] }); cancelled.modelTransport = { try await cancellableFixture.read($0) }
        cancelled.text = assistant.text; cancelled.chooseSummaryModel(first.id); cancelled.prepareReview(); cancelled.analyze()
        cancelled.cancelAnalysis(); try await finish(cancelled)
        try expect(cancelled.drafts.isEmpty && !cancelled.summaryIsCurrent,"Cancelled model analysis published a late result")
        return count
    }
}
