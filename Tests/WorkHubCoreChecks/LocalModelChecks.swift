import Foundation
import CryptoKit
import WorkHubCore

private actor ModelFixture {
    let model: LocalOllamaMeetingModel
    var calls = 0
    var retag = false
    var response: Data
    var queued: [Data] = []
    var prompts: [String] = []
    func queue(_ values: [Data]) { queued = values }
    let compatibility: Bool
    init(data: Data, retag: Bool = false, compatibility: Bool = false) throws { model = try .init(name:"fixture:4b",digest:String(repeating:"a",count:64)); self.response = data; self.retag = retag; self.compatibility = compatibility }
    func read(_ request: URLRequest) throws -> (Data,HTTPURLResponse) {
        calls += 1
        if compatibility, request.url?.lastPathComponent == "chat", let body = request.httpBody, let object = (try? JSONSerialization.jsonObject(with:body)) as? [String:Any], object["format"] != nil {
            return (Data(#"{"error":"structured output is unavailable"}"#.utf8),HTTPURLResponse(url:request.url!,statusCode:501,httpVersion:nil,headerFields:nil)!)
        }
        let payload: [String:Any]
        if request.url!.lastPathComponent == "tags" { payload = ["models":[["name":model.name,"digest":String(repeating:retag && calls > 1 ? "b" : "a",count:64)]]] }
        else {
            if let body = request.httpBody, let value = try JSONSerialization.jsonObject(with:body) as? [String:Any], let messages = value["messages"] as? [[String:Any]], let prompt = messages.last?["content"] as? String { prompts.append(prompt) }
            payload = try JSONSerialization.jsonObject(with:queued.isEmpty ? response : queued.removeFirst()) as! [String:Any]
        }
        return (try JSONSerialization.data(withJSONObject:payload),HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!)
    }
}
enum LocalModelChecks {
    struct Failure: Error { let detail: String }
    static func expect(_ value: Bool, _ detail: String) throws { if !value { throw Failure(detail:detail) } }
    static func rejects(_ body: () throws -> Void) throws { do { try body() } catch { return }; throw Failure(detail:"Invalid model input accepted") }
    static func model() throws -> LocalOllamaMeetingModel { try .init(name:"fixture:4b",digest:String(repeating:"a",count:64)) }
    static func envelope(_ content: String) -> [String:Any] { ["model":"fixture:4b","done":true,"done_reason":"stop","message":["role":"assistant","content":content]] }
    private static func makeFixture(response: [String:Any], retag: Bool = false, compatibility: Bool = false) throws -> ModelFixture { try ModelFixture(data:JSONSerialization.data(withJSONObject:response),retag:retag,compatibility:compatibility) }
    static let text = "I will review the deployment tomorrow. कल काम की समीक्षा होगी।"
    static let report = #"{"summary":"Deployment review is proposed; confirm ownership.","actions":[{"title":"Review deployment","detail":"Review the proposed deployment; confirm ownership.","evidence":"I will review the deployment tomorrow.","priority":"normal"}]}"#
    static func manifest() throws {
        let manifest = SpeechModelManifest.multilingualTurbo
        try expect(manifest.files.count == 24 && manifest.bytes == 648_662_093,"Pinned speech manifest changed")
        let full = SpeechModelManifest.multilingualTurboFull
        try expect(full.files.count == 26 && full.bytes == 1_641_457_626 && full.id != manifest.id, "Larger speech export lost pinned identity, files or byte budget")
        try expect(full.files.filter { $0.path.hasPrefix("tokenizer") }.map(\.sha256) == manifest.files.filter { $0.path.hasPrefix("tokenizer") }.map(\.sha256), "Model comparison changed the pinned multilingual tokenizer")
        try rejects { _ = try SpeechModelManifest(id:"oversized",files:[.init(path:"model",url:URL(string:"https://huggingface.co/public/file")!,bytes:1_500_000_001,sha256:String(repeating:"0",count:64))]) }
        try expect(Set(manifest.files.map(\.path)).count == 24 && manifest.files.allSatisfy { $0.url.host == "huggingface.co" && $0.sha256.count == 64 },"Manifest provenance invalid")
        let sample = manifest.files[0]
        for path in ["../escape","/escape","x//y","x/./y","x\\y"] {
            try rejects { _ = try SpeechModelManifest(id:"fixture",files:[.init(path:path,url:sample.url,bytes:1,sha256:sample.sha256)]) }
        }
        for value in ["https://evil.example/model","http://huggingface.co/model","https://user@huggingface.co/model"] {
            try rejects { _ = try SpeechModelManifest(id:"fixture",files:[.init(path:"model",url:URL(string:value)!,bytes:1,sha256:sample.sha256)]) }
        }
        try expect(PublicModelDownload.redirectAllowed(URL(string:"https://cas-bridge.xethub.hf.co/public")!) && !PublicModelDownload.redirectAllowed(URL(string:"https://huggingface.co.evil.example/file")!) && !PublicModelDownload.redirectAllowed(URL(string:"http://huggingface.co/file")!),"Public download redirect boundary widened")
    }
    static func catalog() async throws {
        let digest = String(repeating:"a",count:64)
        let data = try JSONSerialization.data(withJSONObject:["models":[["name":"fixture:4b","digest":digest],["name":"fixture:9b-cloud","digest":digest],["name":"remote:4b","digest":digest,"remote_host":"https://ollama.com"],["name":"bad:4b","digest":"short"]]])
        try expect(try LocalOllamaMeetingModel.parse(data) == [model()],"Cloud or invalid model escaped catalog")
        for name in ["foo:cloud","foo:397b-cloud","https://ollama.com/foo","-foo","foo\nbar"] { try rejects { _ = try LocalOllamaMeetingModel(name:name,digest:digest) } }
        let request = try OllamaMeetingReasoner.request(model:model(),prompt:MeetingActionReview.prompt(text:text))
        let payload = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
        try expect(request.url == LocalModelHTTP.endpoint("chat") && request.value(forHTTPHeaderField:"Authorization") == nil && !request.httpShouldHandleCookies && payload["tools"] == nil && payload["keep_alive"] as? Int == 0 && payload["think"] as? Bool == false && payload["stream"] as? Bool == false && payload["format"] as? String == "json","Local structured request lost JSON mode or carried tools/auth/unbounded retention")
        try rejects { _ = try OllamaMeetingReasoner.request(model:model(),prompt:String(repeating:"x",count:12_001)) }
        let config = LocalModelHTTP.configuration()
        try expect(config.urlCredentialStorage == nil && config.httpCookieStorage == nil && config.urlCache == nil,"Local model HTTP could reuse credentials/cache")
        let redirected: LocalModelHTTP.Transport = { request in (Data(),HTTPURLResponse(url:URL(string:"https://example.com")!,statusCode:200,httpVersion:nil,headerFields:nil)!) }
        do { _ = try await LocalOllamaMeetingModel.list(using:redirected); throw Failure(detail:"Redirected model response accepted") } catch LocalModelError.invalid { }
    }
    static func actions() async throws {
        let fixture = try makeFixture(response:envelope(report))
        let result = try await OllamaMeetingReasoner.actions(model:model(),text:text,using:{ try await fixture.read($0) })
        try expect(result.actions.count == 1 && result.actions[0].evidence == "I will review the deployment tomorrow." && result.discardedActions == 0,"Actual Ollama meeting parser lost grounded evidence")
        try expect(await fixture.calls == 3,"Model identity was not checked before and after inference")
        let compatible = try makeFixture(response:envelope("```json\n"+report+"\n```"),compatibility:true)
        let accepted = try await OllamaMeetingReasoner.actions(model:model(),text:text,using:{ try await compatible.read($0) })
        try expect(accepted.actions.count == 1 && compatible.model.name == "fixture:4b","Exact capability retry/fenced JSON lost evidence or switched model")
        try expect(await compatible.calls == 5,"Compatibility retry was not bounded with a new pre-retry identity check")
        let invalid = report.replacingOccurrences(of:"I will review the deployment tomorrow.",with:"Invented unquoted evidence")
        let bad = try makeFixture(response:envelope(invalid))
        let guarded = try await OllamaMeetingReasoner.actions(model:model(),text:text,using:{ try await bad.read($0) })
        try expect(guarded.actions.isEmpty && guarded.discardedActions == 1,"Invented task quote survived host review")
    }
    static func responseGuards() async throws {
        var invalid: [[String:Any]] = []
        for (key,value) in [("done",false as Any),("done_reason","length" as Any),("model","other:4b" as Any)] { var row = envelope(report); row[key] = value; invalid.append(row) }
        invalid.append(["model":"fixture:4b","done":true,"done_reason":"stop","message":["role":"assistant","content":report,"tool_calls":[["function":"write"]]]])
        invalid.append(envelope("not JSON"))
        for row in invalid {
            let fixture = try makeFixture(response:row)
            do { _ = try await OllamaMeetingReasoner.actions(model:model(),text:text,using:{ try await fixture.read($0) }); throw Failure(detail:"Invalid model response accepted") }
            catch is Failure { throw Failure(detail:"Invalid model response accepted") } catch { }
        }
        let changed = try makeFixture(response:envelope(report),retag:true)
        do { _ = try await OllamaMeetingReasoner.actions(model:model(),text:text,using:{ try await changed.read($0) }); throw Failure(detail:"Retagged result accepted") } catch LocalModelError.changed { }
        let unrelated: LocalModelHTTP.Transport = { request in (Data(#"{"error":"different failure"}"#.utf8),HTTPURLResponse(url:request.url!,statusCode:501,httpVersion:nil,headerFields:nil)!) }
        do { _ = try await LocalModelHTTP.checked(LocalModelHTTP.request("chat"),using:unrelated); throw Failure(detail:"Unrelated HTTP failure became a compatibility response") } catch LocalModelError.invalid { }
    }
    static func rollup() async throws {
        let notes = [LongMeetingReview.Note(id:"one",text:"Deployment review proposed; owner unconfirmed.",sections:[1]),.init(id:"two",text:"No release date agreed.",sections:[2])]
        let fixture = try makeFixture(response:envelope(#"{"summary":"Review proposed; owner and release date unconfirmed [N1] [N2].","citations":["[N1]","[N2]"]}"#))
        let result = try await OllamaMeetingReasoner.summary(model:model(),notes:notes,id:"rollup",using:{ try await fixture.read($0) })
        try expect(result.sections == [1,2] && result.text.contains("[sections 1]") && result.text.contains("unconfirmed"),"Rollup lost original-section mapping or uncertainty")
        let bad = try makeFixture(response:envelope(#"{"summary":"Invented [N9]","citations":["[N9]"]}"#))
        do { _ = try await OllamaMeetingReasoner.summary(model:model(),notes:notes,id:"rollup",using:{ try await bad.read($0) }); throw Failure(detail:"Unknown rollup citation accepted") } catch MeetingActionReview.ReviewError.invalidResponse { }
    }
    static func rollupRecovery() async throws {
        let notes = [LongMeetingReview.Note(id:"one",text:"No merge today; owner unconfirmed.",sections:[4]),.init(id:"two",text:"Review tomorrow, not an accepted assignment.",sections:[9])]
        let bad = envelope(#"{"summary":"Invented [N7]","citations":["[N7]"]}"#)
        let good = envelope(#"{"summary":"No merge today; review proposed for tomorrow, owner unconfirmed [N1] [N2].","citations":["[N1]","[N2]"]}"#)
        for initial in [bad,envelope(#"{"summary":"नहीं","citations":["[N1]"]}"#)] {
            let fixture = try makeFixture(response:initial)
            await fixture.queue([try JSONSerialization.data(withJSONObject:initial),try JSONSerialization.data(withJSONObject:good)])
            let result = try await OllamaMeetingReasoner.summary(model:model(),notes:notes,id:"recovered",using:{try await fixture.read($0)})
            let calls = await fixture.calls, prompts = await fixture.prompts
            try expect(result.sections == [4,9] && result.text.contains("No merge") && result.text.contains("unconfirmed") && calls == 6,"One guarded retry lost original coverage, constraints or identity checks")
            try expect(prompts.count == 2 && !prompts[1].contains("N7") && prompts[1].contains(notes[0].text) && prompts[1].contains(notes[1].text),"Summary repair trusted rejected model output or lost original inputs")
        }
        let repeated = try makeFixture(response:bad)
        do { _ = try await OllamaMeetingReasoner.summary(model:model(),notes:notes,id:"bad",using:{try await repeated.read($0)});throw Failure(detail:"Repeated bad citation accepted") } catch MeetingActionReview.ReviewError.invalidResponse { }
        try expect(await repeated.calls == 6,"Invalid citation retries were unbounded")
        let changed = try makeFixture(response:bad,retag:true)
        do { _ = try await OllamaMeetingReasoner.summary(model:model(),notes:notes,id:"changed",using:{try await changed.read($0)});throw Failure(detail:"Changed model reached summary repair") } catch LocalModelError.changed { }
        try expect(await changed.calls == 3,"Changed model was retried")
        do { _ = try await OllamaMeetingReasoner.summary(model:model(),notes:notes,id:"cancel",using:{_ in throw CancellationError()});throw Failure(detail:"Canceled summary retried") } catch is CancellationError { }
    }
    static func pull() throws {
        var stream = OllamaPullDecoder()
        let bytes = Data("{\"status\":\"pulling manifest\"}\n{\"status\":\"pulling layer\",\"total\":100,\"completed\":50}\n{\"status\":\"success\"}\n".utf8)
        var updates: [OllamaPullProgress] = []
        for byte in bytes { if let update = try stream.append(byte) { updates.append(update) } }
        _ = try stream.finish(); try expect(stream.success && updates.count == 3 && updates[1].completed == 50,"Bounded pull stream lost progress")
        for value in ["{\"status\":\"pulling layer\"}\n","{\"error\":\"denied\"}\n","{\"status\":\"pulling\",\"total\":1,\"completed\":2}\n",String(repeating:"x",count:8193),"{\"status\":\"success\"}\n{\"status\":\"another\"}\n"] {
            try rejects { var parser = OllamaPullDecoder(); for byte in value.utf8 { _ = try parser.append(byte) }; _ = try parser.finish() }
        }
        for choice in OllamaInstallChoice.allCases {
            let request = try OllamaModelInstallation.request(choice), body = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
            try expect(request.url == LocalModelHTTP.endpoint("pull") && body["model"] as? String == choice.rawValue && body["stream"] as? Bool == true,"Pull request can choose an unapproved endpoint/model")
        }
    }
    static func install() async throws {
        let manager = FileManager.default, root = manager.temporaryDirectory.appendingPathComponent("workhub-model-check-"+UUID().uuidString)
        try manager.createDirectory(at:root,withIntermediateDirectories:true); defer { try? manager.removeItem(at:root) }
        let files = ["MelSpectrogram.mlmodelc/fixture.bin","AudioEncoder.mlmodelc/fixture.bin","TextDecoder.mlmodelc/fixture.bin","tokenizer.json","tokenizer_config.json"]
        let content = Data("{}".utf8), sha = SHA256.hash(data:content).map { String(format:"%02x",$0) }.joined()
        let manifest = try SpeechModelManifest(id:"fixture",files:files.map { .init(path:$0,url:URL(string:"https://huggingface.co/public/file")!,bytes:2,sha256:sha) })
        let fetch: LocalSpeechModelInstaller.Fetch = { file,progress in
            let temp = root.appendingPathComponent("download-"+UUID().uuidString); try content.write(to:temp); progress(2); return temp
        }
        let installer = LocalSpeechModelInstaller(root:root.appendingPathComponent("models"))
        let installed = try await installer.install(manifest:manifest,fetch:fetch,requireOnline:{})
        try expect(try LocalWhisperAssets(folder:installed).folder == installed.resolvingSymlinksInPath(),"Installed model was not published as valid assets")
        let reused = try await installer.install(manifest:manifest,fetch:{ _,_ in throw Failure(detail:"Complete model downloaded again") },requireOnline:{ throw Failure(detail:"Offline complete cache was blocked") })
        try expect(reused == installed,"Complete model was not reused offline")
        try Data("xx".utf8).write(to:installed.appendingPathComponent("tokenizer.json"))
        let repaired = try await installer.install(manifest:manifest,fetch:fetch,requireOnline:{})
        try expect(repaired != installed && manager.fileExists(atPath:installed.path),"Repair overwrote previous files")
        let fresh = LocalSpeechModelInstaller(root:root.appendingPathComponent("cancelled"))
        do { _ = try await fresh.install(manifest:manifest,fetch:{ _,_ in throw CancellationError() },requireOnline:{}); throw Failure(detail:"Cancelled install published") } catch is CancellationError { }
        try expect(try manager.contentsOfDirectory(atPath:root.appendingPathComponent("cancelled").path).allSatisfy { !$0.hasPrefix(".install-") && !$0.hasPrefix("fixture-") },"Cancelled install left a partial model")
        let corrupt = LocalSpeechModelInstaller(root:root.appendingPathComponent("corrupt"))
        do { _ = try await corrupt.install(manifest:manifest,fetch:{ _,_ in let temp = root.appendingPathComponent("bad"); try Data("xx".utf8).write(to:temp); return temp },requireOnline:{}); throw Failure(detail:"Bad hash accepted") } catch LocalModelError.integrity { }
        let link = root.appendingPathComponent("link"); try manager.createSymbolicLink(at:link,withDestinationURL:root)
        do { _ = try await LocalSpeechModelInstaller(root:link).install(manifest:manifest,fetch:fetch,requireOnline:{}); throw Failure(detail:"Symlink install root accepted") } catch LocalModelError.integrity { }
    }
}

extension LocalModelChecks {
    static func installCache(_ source: URL) async throws {
        let manager = FileManager.default, root = manager.temporaryDirectory.appendingPathComponent("workhub-install-cache-smoke-"+UUID().uuidString)
        try manager.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700]); defer { try? manager.removeItem(at:root) }
        let installer = LocalSpeechModelInstaller(root:root.appendingPathComponent("models")), manifest = SpeechModelManifest.multilingualTurbo
        let installed = try await installer.install(manifest:manifest,fetch:{ file,progress in
            let from = source.appendingPathComponent(file.path)
            guard from.resolvingSymlinksInPath().path.hasPrefix(source.resolvingSymlinksInPath().path+"/") else { throw LocalModelError.integrity }
            let temp = root.appendingPathComponent(UUID().uuidString)
            try FileManager.default.copyItem(at:from,to:temp); progress(file.bytes); return temp
        },requireOnline:{})
        let reused = try await installer.install(manifest:manifest,fetch:{ _,_ in throw Failure(detail:"Verified cache required redownload") },requireOnline:{ throw NetworkAccessError.offlineOnly })
        try expect(installed == reused && manager.fileExists(atPath:installed.appendingPathComponent("LICENSE.txt").path),"Real asset installation failed publication/reuse/license")
    }
    static func downloadSmoke() async throws {
        let file = SpeechModelManifest.multilingualTurbo.files.first { $0.path == "tokenizer_config.json" }!
        let url = try await PublicModelDownload.fetch(file,progress:{ _ in }); defer { try? FileManager.default.removeItem(at:url) }
        try expect(try LocalSpeechModelInstaller.hash(url,bytes:file.bytes) == file.sha256,"Production downloader hash mismatch")
    }
}
