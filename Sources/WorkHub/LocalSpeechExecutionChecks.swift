import AVFoundation
import Foundation
import WorkHubCore

private actor SpeechCheckGate {
    var started = false
    private var open = false
    private var waiting: CheckedContinuation<Void,Never>?
    func hold() async { started = true; if !open { await withCheckedContinuation { waiting = $0 } } }
    func release() { open = true; waiting?.resume(); waiting = nil }
}
private final class SpeechCheckLog: @unchecked Sendable {
    private let lock = NSLock()
    private var segments: [LocalSpeechChunk] = []
    private var errors: [String] = []
    private var text: [LocalSpeechText] = []
    private var pressure: [Bool] = []
    private var finished = false
    private var raw = ""
    func modelText(_ value: String) { lock.lock(); raw += value; lock.unlock() }
    var rawText: String { lock.lock(); defer { lock.unlock() }; return raw }
    func markFinished() { lock.lock(); finished = true; lock.unlock() }
    var isFinished: Bool { lock.lock(); defer { lock.unlock() }; return finished }
    func input(_ value: LocalSpeechChunk) { lock.lock(); segments.append(value); lock.unlock() }
    func failed(_ value: String) { lock.lock(); errors.append(value); lock.unlock() }
    func output(_ value: LocalSpeechText) { lock.lock(); text.append(value); lock.unlock() }
    func pressured(_ value: Bool) { lock.lock(); pressure.append(value); lock.unlock() }
    func snapshot() -> (segments:[LocalSpeechChunk],errors:[String],text:[LocalSpeechText],pressure:[Bool]) {
        lock.lock(); defer { lock.unlock() }; return (segments,errors,text,pressure)
    }
}

/// Actual converter/queue/finalization paths, invented PCM and temporary settings.
/// No audio device, microphone permission, provider, model weight or GUI is used.
@MainActor
enum LocalSpeechExecutionChecks {
    static func run(root: URL, defaults: UserDefaults) async throws -> Int {
        var count = 0
        func expect(_ value: Bool, _ reason: String) throws {
            if !value { throw WorkbenchExecutionChecks.Failure(detail:reason) }; count += 1
        }
        func buffer(seconds: Double = 5, rate: Double = 16_000, channels: AVAudioChannelCount = 1) -> AVAudioPCMBuffer {
            let format = AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:rate,channels:channels,interleaved:false)!
            let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(seconds*rate))!
            buffer.frameLength = buffer.frameCapacity
            for channel in 0..<Int(channels) { buffer.floatChannelData![channel].update(repeating:0.01,count:Int(buffer.frameLength)) }
            return buffer
        }
        let normal = SpeechCheckLog()
        let pipe = WhisperSpeechPipe(recognize:{ chunk in normal.input(chunk); return .init(text:"Check यह",start:chunk.ownedStart,end:chunk.end,uncertain:false) },onText:normal.output,failure:normal.failed,pressure:normal.pressured)
        pipe.append(buffer(seconds:1,rate:48_000,channels:2)); await pipe.finish(); await pipe.finish()
        let converted = normal.snapshot()
        try expect(converted.errors.isEmpty && converted.segments.count == 1 && converted.text.count == 1,"Actual resampling or final-tail finalization failed")
        try expect(converted.segments[0].final && abs(converted.segments[0].end-1) < 0.05 && converted.segments[0].samples.allSatisfy { $0.isFinite && abs($0-0.01) < 0.005 },"Stereo 48 kHz audio was not converted to bounded mono 16 kHz")
        pipe.append(buffer()); await pipe.finish()
        try expect(normal.snapshot().segments.count == 1,"Audio was accepted after finish")

        let deliveryGate = SpeechCheckGate(), delivery = SpeechCheckLog()
        let delivering = WhisperSpeechPipe(recognize:{ chunk in .init(text:"Synthetic final text",start:chunk.start,end:chunk.end,uncertain:false) },onText:{ result in await deliveryGate.hold(); delivery.output(result) },failure:delivery.failed,pressure:delivery.pressured)
        delivering.append(buffer(seconds:1))
        let finalizing = Task { await delivering.finish(); delivery.markFinished() }
        let deliveryDeadline = ContinuousClock.now.advanced(by:.seconds(5))
        while !(await deliveryGate.started), ContinuousClock.now < deliveryDeadline { await Task.yield() }
        guard await deliveryGate.started else { await deliveryGate.release(); await finalizing.value; throw WorkbenchExecutionChecks.Failure(detail:"Final text callback did not start") }
        try expect(!delivery.isFinished && delivery.snapshot().text.isEmpty,"Finish returned before final text publication")
        await deliveryGate.release(); await finalizing.value
        try expect(delivery.isFinished && delivery.snapshot().text.count == 1,"Finish did not await final text delivery")

        let gate = SpeechCheckGate(), slow = SpeechCheckLog()
        let delayed = WhisperSpeechPipe(recognize:{ chunk in
            await gate.hold(); slow.input(chunk); return nil
        },onText:slow.output,failure:slow.failed,pressure:slow.pressured)
        for _ in 0..<6 { delayed.append(buffer()) }
        let deadline = ContinuousClock.now.advanced(by:.seconds(5))
        while !(await gate.started), ContinuousClock.now < deadline { await Task.yield() }
        guard await gate.started else { await gate.release(); await delayed.finish(); throw WorkbenchExecutionChecks.Failure(detail:"Speech worker did not start") }
        try expect(slow.snapshot().pressure.last == true,"In-flight speech released model pressure before recognition finished")
        for _ in 0..<18 { delayed.append(buffer()) }
        try expect(slow.snapshot().errors.count == 1 && slow.snapshot().pressure.contains(true),"Slow recognition did not expose overflow/pressure")
        await gate.release(); await delayed.finish()
        try expect(slow.snapshot().segments.count == 3 && slow.snapshot().errors.count == 1,"Overflow lost accepted windows or kept accepting audio")

        let tailGate = SpeechCheckGate(), tailLog = SpeechCheckLog()
        let tailPipe = WhisperSpeechPipe(recognize:{ chunk in await tailGate.hold(); tailLog.input(chunk); return nil },onText:tailLog.output,failure:tailLog.failed,pressure:tailLog.pressured)
        for _ in 0..<6 { tailPipe.append(buffer()) }
        let tailDeadline = ContinuousClock.now.advanced(by:.seconds(5))
        while !(await tailGate.started), ContinuousClock.now < tailDeadline { await Task.yield() }
        guard await tailGate.started else { await tailGate.release(); await tailPipe.finish(); throw WorkbenchExecutionChecks.Failure(detail:"Final-tail worker did not start") }
        for _ in 0..<12 { tailPipe.append(buffer()) }
        let finishing = Task { await tailPipe.finish() }
        await Task.yield(); await tailGate.release(); await finishing.value
        let drained = tailLog.snapshot()
        try expect(drained.errors.isEmpty && drained.segments.count == 4 && drained.segments.last?.final == true && drained.segments.last?.end == 90,"A full queue dropped the separate bounded final tail")

        let badLog = SpeechCheckLog()
        let invalid = WhisperSpeechPipe(recognize:{ _ in nil },onText:badLog.output,failure:badLog.failed,pressure:badLog.pressured)
        invalid.append(buffer(seconds:6)); await invalid.finish()
        try expect(badLog.snapshot().errors.count == 1 && badLog.snapshot().text.isEmpty && invalid.failureMessages == badLog.snapshot().errors,"Oversized audio was accepted or final failure was lost")
        let failedLog = SpeechCheckLog()
        let failed = WhisperSpeechPipe(recognize:{ _ in throw LocalSpeechChunkError.overflow },onText:failedLog.output,failure:failedLog.failed,pressure:failedLog.pressured)
        failed.append(buffer(seconds:1)); await failed.finish()
        try expect(failedLog.snapshot().errors.count == 1 && failedLog.snapshot().text.isEmpty && failed.failureMessages == failedLog.snapshot().errors,"Recognizer failure manufactured a transcript or lost its final warning")

        let recoveringLog = SpeechCheckLog(), recoveryWarnings = SpeechCheckLog()
        let recovering = WhisperSpeechPipe(recognize: { chunk in
            recoveringLog.input(chunk)
            if chunk.number == 1 { throw LocalSpeechChunkError.invalidResult }
            return .init(text: "Retained next window", start: chunk.ownedStart, end: chunk.end, uncertain: false)
        }, onText: recoveringLog.output, failure: recoveringLog.failed, pressure: recoveringLog.pressured, warning: { recoveryWarnings.failed($0) })
        for _ in 0..<12 { recovering.append(buffer()) }
        await recovering.finish()
        let recovered = recoveringLog.snapshot()
        try expect(recovered.errors.isEmpty && recovered.text.count == 2 && recoveryWarnings.snapshot().errors.count == 1, "A recoverable invalid window aborted the input or lost its awaited warning")
        try expect(recovering.inputHealth?.rejectedWindows == 1 && abs((recovering.inputHealth?.seconds ?? 0)-60) < 0.05, "Input diagnostics replayed overlapping audio or lost rejection counts")

        let rejectingLog = SpeechCheckLog()
        let rejecting = WhisperSpeechPipe(recognize: { chunk in rejectingLog.input(chunk); throw LocalSpeechChunkError.invalidResult }, onText: rejectingLog.output, failure: rejectingLog.failed, pressure: rejectingLog.pressured)
        for expected in 1...3 {
            for _ in 0..<6 { rejecting.append(buffer()) }
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while (rejecting.inputHealth?.rejectedWindows ?? 0) < expected, ContinuousClock.now < deadline { await Task.yield() }
        }
        await rejecting.finish()
        try expect(rejectingLog.snapshot().errors.count == 1 && rejectingLog.snapshot().errors[0].contains("Three successive") && rejectingLog.snapshot().text.isEmpty, "Repeated unusable recognition continued indefinitely or invented text")

        let emptyCapture = MeetingAssistant(defaults: defaults)
        emptyCapture.state = "Listening"; emptyCapture.stop()
        let stopDeadline = ContinuousClock.now.advanced(by: .seconds(5))
        while emptyCapture.state == "Stopping", ContinuousClock.now < stopDeadline { await Task.yield() }
        try expect(emptyCapture.state == "Stopped" && emptyCapture.status.contains("No reliable transcript") && emptyCapture.drafts.isEmpty && emptyCapture.meetingSummary.isEmpty, "Empty capture showed a generic success or created summary/tasks")

        let assistant = MeetingAssistant(defaults:defaults)
        try expect(assistant.speechBackend == .whisper && assistant.whisperLanguage == .englishHindi && assistant.whisperFolder.isEmpty && !assistant.active,"New local settings did not default to open-source English/Hindi speech")
        assistant.purpose = .task; assistant.start()
        try expect(!assistant.active && assistant.status.contains("Recording has not started"),"Missing Whisper assets reached capture or fell back to Apple")
        assistant.speechBackend = .appleEnglish
        try expect(MeetingAssistant(defaults:defaults).speechBackend == .appleEnglish,"Explicit engine selection was not preserved in injected settings")
        assistant.speechBackend = .whisper
        assistant.whisperLanguage = .hindi
        try expect(MeetingAssistant(defaults:defaults).whisperLanguage == .hindi && LocalWhisperLanguage.hindi.code == "hi" && LocalWhisperLanguage.automatic.code == nil,"Explicit local language hint was not preserved")
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        do { _ = try LocalWhisperAssets(folder:root); throw WorkbenchExecutionChecks.Failure(detail:"Missing local assets were accepted") }
        catch is WorkbenchExecutionChecks.Failure { throw WorkbenchExecutionChecks.Failure(detail:"Missing local assets were accepted") }
        catch { count += 1 }
        for name in ["MelSpectrogram","AudioEncoder","TextDecoder"] {
            let directory = root.appendingPathComponent(name+".mlmodelc")
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            try Data([1]).write(to:directory.appendingPathComponent("fixture.bin"))
        }
        for name in ["tokenizer.json","tokenizer_config.json"] { try Data("{}".utf8).write(to:root.appendingPathComponent(name)) }
        do { _ = try await OfflineWhisperSession.load(assets:LocalWhisperAssets(folder:root)); throw WorkbenchExecutionChecks.Failure(detail:"Malformed local tokenizer reached a usable session") }
        catch is WorkbenchExecutionChecks.Failure { throw WorkbenchExecutionChecks.Failure(detail:"Malformed local tokenizer reached a usable session") }
        catch { count += 1 }
        count += try await LocalMLXLanguageDetector.executionChecks(root:root)
        return count
    }

    /// Explicit synthetic fixture only. This mode does not open an audio device.
    static func smoke(folder: URL, audio: URL, mixed: Bool = false, language: LocalWhisperLanguage = .automatic) async throws -> String {
        let assets = try LocalWhisperAssets(folder:folder)
        guard audio.isFileURL, let size = try audio.resourceValues(forKeys:[.fileSizeKey]).fileSize, size > 0, size <= 20_000_000 else { throw LocalSpeechChunkError.invalidAudio }
        let file = try AVAudioFile(forReading:audio)
        let format = file.processingFormat
        guard format.sampleRate.isFinite, (8_000...192_000).contains(format.sampleRate), (1...2).contains(format.channelCount),
              file.length > 0, Double(file.length)/format.sampleRate <= 30 else { throw LocalSpeechChunkError.invalidAudio }
        let session = try await OfflineWhisperSession.load(assets:assets,language:language), log = SpeechCheckLog()
        let pipe = WhisperSpeechPipe(recognize:{ try await session.transcribe($0,diagnostic:log.modelText) },onText:log.output,failure:log.failed,pressure:log.pressured)
        do {
            while file.framePosition < file.length {
                let length = AVAudioFrameCount(min(file.length-file.framePosition,Int64(format.sampleRate*5)))
                guard let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:length) else { throw LocalSpeechChunkError.invalidAudio }
                try file.read(into:buffer,frameCount:length); pipe.append(buffer)
            }
            await pipe.finish(); await session.unload()
        } catch { await pipe.finish(); await session.unload(); throw error }
        let result = log.snapshot(), recognized = result.text.map(\.text).joined(separator:" ")
        guard result.errors.isEmpty, recognized.localizedCaseInsensitiveContains("review"), recognized.localizedCaseInsensitiveContains("deployment") else { throw WorkbenchExecutionChecks.Failure(detail:"Offline Whisper did not recognize the expected synthetic review/deployment fixture; transcript was not logged") }
        if mixed {
            let expected = ["कल","काम"], rawCount = expected.filter { log.rawText.contains($0) }.count, projectedCount = expected.filter { recognized.contains($0) }.count
            guard projectedCount == 2 else {
                let latinCount = ["kal","kaam"].filter { recognized.localizedCaseInsensitiveContains($0) }.count
                throw WorkbenchExecutionChecks.Failure(detail:"The selected test model did not preserve both expected Hindi words. Raw decoder matches: \(rawCount)/2; timed text: \(projectedCount)/2; tested Latin spellings: \(latinCount)/2. This is not accepted English/Hindi quality; transcript was not logged.")
            }
        }
        return "Offline Whisper recognized the synthetic \(mixed ? "English/Hindi" : "English") review/deployment fixture (\(result.text.count) timed segment(s), \(recognized.utf8.count) text bytes). No capture, provider or GUI."
    }
}
