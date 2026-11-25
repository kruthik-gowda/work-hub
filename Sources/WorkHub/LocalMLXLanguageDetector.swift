import CryptoKit
import Darwin
import Foundation
import WorkHubCore

/// Explicit local bilingual speech worker. Bounded child, no shell, inherited
/// credentials, audio file or network request. Replies stay in the app's memory.
final class LocalMLXLanguageDetector: @unchecked Sendable {
    struct Configuration: Codable {
        let schema: Int
        let python: String
        let model: String
        let weightsSHA256: String
    }
    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/WorkHub/BilingualSpeech", isDirectory: true)
    static var configurationURL: URL { root.appendingPathComponent("configuration.json") }
    static var disabledConfigurationURL: URL { root.appendingPathComponent("configuration-disabled.json") }
    static var isConfigured: Bool { FileManager.default.fileExists(atPath: configurationURL.path) }
    static let weightsSHA256 = "05ff791ce3630fae47e7c51004e9666204d786246ec07cac6110af768099b40d"
    static let modelConfigSHA256 = "34982ce6ae286095000f82ae9583b3431639e8b092bf60c961f203745e6500e3"
    private let python: URL
    private let model: URL
    private let script: URL
    private let transcriptionScript: URL?
    private let maximumWait: TimeInterval
    private init(python: URL, model: URL, script: URL, transcriptionScript: URL? = nil, maximumWait: TimeInterval = 30) { self.python = python; self.model = model; self.script = script; self.transcriptionScript = transcriptionScript; self.maximumWait = maximumWait }
    var supportsTranscription: Bool { transcriptionScript != nil }
    static func setEnabled(_ enabled: Bool) throws {
        let fm = FileManager.default
        let source = enabled ? disabledConfigurationURL : configurationURL, destination = enabled ? configurationURL : disabledConfigurationURL
        guard fm.fileExists(atPath: source.path), !fm.fileExists(atPath: destination.path) else { throw LocalModelError.invalid }
        try fm.moveItem(at: source, to: destination)
        if enabled { do { _ = try configured() } catch { try? fm.moveItem(at:destination,to:source); throw error } }
    }

    static func configured() throws -> LocalMLXLanguageDetector? {
        guard isConfigured else { return nil }
        let fm = FileManager.default
        let attrs = try fm.attributesOfItem(atPath: configurationURL.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular, (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              ((attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o077 == 0,
              ((attrs[.size] as? NSNumber)?.intValue ?? 5000) < 4096 else { throw LocalModelError.invalid }
        let config = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: configurationURL))
        let python = root.appendingPathComponent("runtime/bin/python"), model = root.appendingPathComponent("model"), script = root.appendingPathComponent("language-probe.py")
        guard config.schema == 1, config.python == python.path, config.model == model.path, config.weightsSHA256 == weightsSHA256,
              root.resolvingSymlinksInPath().path == root.path, fm.isExecutableFile(atPath: python.path),
              (try fm.attributesOfItem(atPath: model.appendingPathComponent("weights.npz").path)[.size] as? NSNumber)?.int64Value == 3_083_520_416,
              SHA256.hash(data:try Data(contentsOf:model.appendingPathComponent("config.json"))).map({String(format:"%02x",$0)}).joined() == modelConfigSHA256,
              try String(contentsOf: script, encoding: .utf8) == probeSource else { throw LocalModelError.invalid }
        let speech = root.appendingPathComponent("speech-worker.py")
        let hasSpeech = fm.fileExists(atPath:speech.path)
        if hasSpeech { guard try String(contentsOf:speech,encoding:.utf8) == transcriptionSource else { throw LocalModelError.invalid } }
        return .init(python: python, model: model, script: script, transcriptionScript:hasSpeech ? speech : nil)
    }
    static func install(runtime: URL, model: URL) throws {
        let fm = FileManager.default
        guard runtime.isFileURL, model.isFileURL, fm.isExecutableFile(atPath: runtime.appendingPathComponent("bin/python").path) else { throw LocalModelError.invalid }
        if isConfigured {
            _ = try configured()
            let speech = root.appendingPathComponent("speech-worker.py")
            if !fm.fileExists(atPath:speech.path) { try Data(transcriptionSource.utf8).write(to:speech,options:.withoutOverwriting); try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:speech.path) }
            _ = try configured(); return
        }
        guard !fm.fileExists(atPath: root.path) else { throw LocalModelError.invalid }
        try fm.createDirectory(at: root.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions:0o700])
        let stage = root.deletingLastPathComponent().appendingPathComponent(".bilingual-install-"+UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions:0o700])
        defer { try? fm.removeItem(at:stage) }
        try fm.copyItem(at: runtime, to: stage.appendingPathComponent("runtime"))
        let stagedModel = stage.appendingPathComponent("model")
        try fm.createDirectory(at: stagedModel, withIntermediateDirectories: false, attributes: [.posixPermissions:0o700])
        for name in ["config.json","weights.npz"] { try fm.copyItem(at:model.appendingPathComponent(name),to:stagedModel.appendingPathComponent(name)) }
        guard SHA256.hash(data:try Data(contentsOf:stagedModel.appendingPathComponent("config.json"))).map({String(format:"%02x",$0)}).joined() == modelConfigSHA256 else { throw LocalModelError.integrity }
        let weights = stagedModel.appendingPathComponent("weights.npz"), input = try FileHandle(forReadingFrom: weights)
        defer { try? input.close() }
        var hash = SHA256(); var count: Int64 = 0
        while let data = try input.read(upToCount: 1_048_576), !data.isEmpty { count += Int64(data.count); guard count <= 3_083_520_416 else { throw LocalModelError.integrity }; hash.update(data:data) }
        guard count == 3_083_520_416, hash.finalize().map({ String(format:"%02x",$0) }).joined() == weightsSHA256 else { throw LocalModelError.integrity }
        let runtimeTarget = root.appendingPathComponent("runtime"), modelTarget = root.appendingPathComponent("model")
        // Publish the descriptor last. Failed setup is disconnected and does not
        // modify a previous speech model, notes, work records or credentials.
        try Data(probeSource.utf8).write(to: stage.appendingPathComponent("language-probe.py"), options: .withoutOverwriting)
        try Data(transcriptionSource.utf8).write(to: stage.appendingPathComponent("speech-worker.py"), options: .withoutOverwriting)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:stage.appendingPathComponent("speech-worker.py").path)
        try fm.setAttributes([.posixPermissions:0o600], ofItemAtPath: stage.appendingPathComponent("language-probe.py").path)
        let config = Configuration(schema:1,python:runtimeTarget.appendingPathComponent("bin/python").path,model:modelTarget.path,weightsSHA256:weightsSHA256)
        let stagedConfig = stage.appendingPathComponent("configuration.json")
        try JSONEncoder().encode(config).write(to: stagedConfig, options: .withoutOverwriting)
        try fm.setAttributes([.posixPermissions:0o600], ofItemAtPath: stagedConfig.path)
        try fm.moveItem(at:stage,to:root)
        _ = try configured()
    }
    private final class Child: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var canceled = false
        func set(_ value: Process) throws { try lock.withLock { guard !canceled else { throw CancellationError() }; process = value; try value.run() } }
        func stop() { lock.withLock { canceled = true; if let process, process.isRunning { process.terminate() } } }
        func finished() { lock.withLock { process = nil } }
    }
    func detect(_ samples: [Float]) async throws -> LocalSpeechLanguageDecision {
        try LocalSpeechLanguageDecision(data:await run(samples,script:script,limit:4096))
    }
    func transcribe(_ samples: [Float]) async throws -> LocalMLXSpeechResult {
        guard let transcriptionScript else { throw LocalModelError.unavailable }
        return try LocalMLXSpeechResult(data:await run(samples,script:transcriptionScript,limit:128_000))
    }
    private func run(_ samples: [Float], script selectedScript: URL, limit: Int) async throws -> Data {
        guard !samples.isEmpty, samples.count <= 480_000, samples.allSatisfy({ $0.isFinite && abs($0) <= 2 }) else { throw LocalSpeechChunkError.invalidAudio }
        let child = Child()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async { [self] in
                    do {
                        var sockets: [Int32] = [-1,-1]
                        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else { throw LocalModelError.unavailable }
                        var noSignal: Int32 = 1
                        guard setsockopt(sockets[0], SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size)) == 0 else { close(sockets[0]); close(sockets[1]); throw LocalModelError.unavailable }
                        _ = fcntl(sockets[0],F_SETFD,FD_CLOEXEC); _ = fcntl(sockets[1],F_SETFD,FD_CLOEXEC)
                        let local = FileHandle(fileDescriptor:sockets[0],closeOnDealloc:true), remote = FileHandle(fileDescriptor:sockets[1],closeOnDealloc:true)
                        defer { try? local.close(); try? remote.close() }
                        let output = Pipe(), process = Process()
                        process.executableURL = python; process.arguments = ["-I","-B",selectedScript.path,model.path]
                        process.environment = ["PATH":"/usr/bin:/bin:/opt/homebrew/bin","LANG":"en_US.UTF-8","HF_HUB_OFFLINE":"1","HF_HUB_DISABLE_TELEMETRY":"1","HF_HUB_DISABLE_IMPLICIT_TOKEN":"1","DO_NOT_TRACK":"1"]
                        process.currentDirectoryURL = selectedScript.deletingLastPathComponent()
                        process.standardInput = remote; process.standardOutput = output; process.standardError = FileHandle.nullDevice
                        let deadline = DispatchWorkItem { child.stop() }
                        try child.set(process)
                        try? output.fileHandleForWriting.close()
                        DispatchQueue.global(qos:.userInitiated).asyncAfter(deadline:.now()+maximumWait,execute:deadline)
                        defer { deadline.cancel() }
                        try? remote.close()
                        try local.write(contentsOf:samples.withUnsafeBytes { Data($0) }); try local.close()
                        var data = Data()
                        while let part = try output.fileHandleForReading.read(upToCount:min(8192,limit+1-data.count)), !part.isEmpty {
                            data.append(part); guard data.count <= limit else { throw LocalModelError.invalid }
                        }
                        process.waitUntilExit()
                        guard process.terminationStatus == 0 else { throw LocalModelError.unavailable }
                        child.finished(); continuation.resume(returning:data)
                    } catch { child.stop(); child.finished(); continuation.resume(throwing:error) }
                }
            }
        } onCancel: { child.stop() }
    }
    static func executionChecks(root: URL) async throws -> Int {
        let fm = FileManager.default, folder = root.appendingPathComponent("bilingual-process-checks")
        try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let python = URL(fileURLWithPath:"/usr/bin/python3")
        let variable = "WORKHUB_SYNTHETIC_"+UUID().uuidString.replacingOccurrences(of:"-",with:"")
        setenv(variable,"invented-non-secret",1); defer { unsetenv(variable) }
        func worker(_ name: String, _ body: String, wait: TimeInterval = 3, speech: Bool = false) throws -> LocalMLXLanguageDetector {
            let script = folder.appendingPathComponent(name+".py")
            try Data(body.utf8).write(to:script,options:.withoutOverwriting)
            return .init(python:python,model:folder,script:script,transcriptionScript:speech ? script : nil,maximumWait:wait)
        }
        let good = try worker("valid", "import sys,struct,json,os\nraw=sys.stdin.buffer.read()\nassert raw==struct.pack('<f',0.25)*16000\nassert '\(variable)' not in os.environ\nprint(json.dumps({'language':'en','confidence':0.9,'en':0.9,'hi':0.05}))\n")
        let result = try await good.detect(Array(repeating:0.25,count:16000))
        guard result.language == "en" else { throw LocalModelError.invalid }
        let early = try worker("early-exit","import sys\nsys.exit(1)\n")
        do { _ = try await early.detect(Array(repeating:0.25,count:480000)); throw WorkbenchExecutionChecks.Failure(detail:"Early worker exit was accepted") }
        catch is WorkbenchExecutionChecks.Failure { throw LocalModelError.invalid } catch { }
        // More than a pipe buffer: the parent must drain before waiting for exit.
        let speech = try worker("speech-words", "import sys,json\nsys.stdin.buffer.read()\nprint(json.dumps({'language':'en','confidence':0.9,'en':0.9,'hi':0.05,'words':[{'text':' x','start':0.0,'end':0.1,'probability':0.9}]*1100}))\n",speech:true)
        guard try await speech.transcribe([0.25]).words.count == 1100 else { throw LocalModelError.invalid }
        let speechOverflow = try worker("speech-overflow","import sys\nsys.stdin.buffer.read()\nprint(' '*128001)\n",speech:true)
        do { _ = try await speechOverflow.transcribe([0.25]); throw WorkbenchExecutionChecks.Failure(detail:"Oversized speech JSON was accepted") }
        catch is WorkbenchExecutionChecks.Failure { throw LocalModelError.invalid } catch { }
        let overflow = try worker("oversized","import sys\nsys.stdin.buffer.read()\nprint(' '*5000)\n")
        do { _ = try await overflow.detect([0.25]); throw WorkbenchExecutionChecks.Failure(detail:"Oversized language JSON was accepted") }
        catch is WorkbenchExecutionChecks.Failure { throw LocalModelError.invalid } catch { }
        let slow = try worker("timeout","import time\ntime.sleep(10)\n",wait:0.2)
        let start = Date()
        do { _ = try await slow.detect(Array(repeating:0.25,count:480000)); throw WorkbenchExecutionChecks.Failure(detail:"Stalled language worker was accepted") }
        catch is WorkbenchExecutionChecks.Failure { throw LocalModelError.invalid } catch { }
        guard Date().timeIntervalSince(start) < 5 else { throw LocalModelError.invalid }
        let canceled = try worker("cancel","import time\ntime.sleep(10)\n")
        let task = Task { try await canceled.detect(Array(repeating:0.25,count:480000)) }
        try await Task.sleep(for:.milliseconds(80)); task.cancel()
        do { _ = try await task.value; throw WorkbenchExecutionChecks.Failure(detail:"Canceled language worker was accepted") }
        catch is WorkbenchExecutionChecks.Failure { throw LocalModelError.invalid } catch { }
        guard try fm.contentsOfDirectory(atPath:folder.path).allSatisfy({ $0.hasSuffix(".py") }) else { throw LocalModelError.invalid }
        return 8
    }
    static let probeSource = """
import os,sys,json,socket
for key in ['HF_HUB_OFFLINE','HF_HUB_DISABLE_TELEMETRY','HF_HUB_DISABLE_IMPLICIT_TOKEN','DO_NOT_TRACK']:os.environ[key]='1'
def denied(*args,**kwargs):raise RuntimeError('IP networking disabled')
socket.socket.connect=denied
import numpy as np
import mlx.core as mx
from mlx_whisper.load_models import load_model
from mlx_whisper.audio import log_mel_spectrogram,pad_or_trim,N_SAMPLES,N_FRAMES
raw=sys.stdin.buffer.read(1_920_001)
assert 0<len(raw)<=1_920_000 and len(raw)%4==0
samples=np.frombuffer(raw,dtype='<f4').copy();assert np.isfinite(samples).all() and np.max(np.abs(samples))<=2
model=load_model(sys.argv[1],dtype=mx.float16)
mel=log_mel_spectrogram(samples,n_mels=model.dims.n_mels,padding=N_SAMPLES)
_,probabilities=model.detect_language(pad_or_trim(mel,N_FRAMES,axis=-2).astype(mx.float16))
code=max(probabilities,key=probabilities.get)
print(json.dumps({'language':code,'confidence':float(probabilities[code]),'en':float(probabilities.get('en',0)),'hi':float(probabilities.get('hi',0))}))
"""
    static let transcriptionSource = """
import os,sys,json,socket
for key in ['HF_HUB_OFFLINE','HF_HUB_DISABLE_TELEMETRY','HF_HUB_DISABLE_IMPLICIT_TOKEN','DO_NOT_TRACK']:os.environ[key]='1'
def denied(*args,**kwargs):raise RuntimeError('IP networking disabled')
socket.socket.connect=denied
import numpy as np
import mlx.core as mx
import mlx_whisper
from mlx_whisper.transcribe import ModelHolder
from mlx_whisper.audio import log_mel_spectrogram,pad_or_trim,N_SAMPLES,N_FRAMES
raw=sys.stdin.buffer.read(1_920_001)
assert 0<len(raw)<=1_920_000 and len(raw)%4==0
samples=np.frombuffer(raw,dtype='<f4').copy();assert np.isfinite(samples).all() and np.max(np.abs(samples))<=2
model=ModelHolder.get_model(sys.argv[1],mx.float16)
mel=log_mel_spectrogram(samples,n_mels=model.dims.n_mels,padding=N_SAMPLES)
_,probabilities=model.detect_language(pad_or_trim(mel,N_FRAMES,axis=-2).astype(mx.float16))
code=max(probabilities,key=probabilities.get);assert code in ['en','hi']
result=mlx_whisper.transcribe(samples,path_or_hf_repo=sys.argv[1],language=code,task='transcribe',temperature=0.0,word_timestamps=True,condition_on_previous_text=True,verbose=None)
words=[{'text':w['word'],'start':float(w['start']),'end':float(w['end']),'probability':float(w['probability'])} for s in result['segments'] for w in s.get('words',[])]
assert len(words)<=2000
reply=json.dumps({'language':code,'confidence':float(probabilities[code]),'en':float(probabilities.get('en',0)),'hi':float(probabilities.get('hi',0)),'words':words})
assert len(reply.encode())<=128000
print(reply)
"""
}
