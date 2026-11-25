import AppKit
import AVFoundation
import Speech
@preconcurrency import ScreenCaptureKit
import WorkHubCore

enum LocalAudioError: LocalizedError {
    case unavailable(String)
    var errorDescription: String? { if case .unavailable(let message) = self { message } else { nil } }
}
struct LocalCaptureInputStatus: Identifiable, Sendable {
    let source: String
    let health: LocalSpeechInputHealth?
    var id: String { source }
}

/// Conversion is serial and bounded; no audio file, video output, network recognizer,
/// or conversation database is involved. Each input has its own transcriber.
@available(macOS 26.0, *)
final class LocalSpeechPipe: LocalSpeechInputPipe, @unchecked Sendable {
    private let lock = NSLock()
    private let format: AVAudioFormat
    private let analyzer: SpeechAnalyzer
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private var closed = false
    private var resultTask: Task<Void, Never>?
    private let failure: @Sendable (String) -> Void
    private let pressure: @Sendable (Bool) -> Void
    private var pressureIsHigh = false
    private var warnings: [String] = []
    var failureMessages: [String] { lock.lock(); defer { lock.unlock() }; return warnings }

    static func make(onText: @escaping @Sendable (String, Bool) async -> Void, failure: @escaping @Sendable (String) -> Void, pressure: @escaping @Sendable (Bool) -> Void) async throws -> LocalSpeechPipe {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) else {
            throw LocalAudioError.unavailable("Local English transcription is unavailable on this Mac.")
        }
        let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        guard await AssetInventory.status(forModules: [module]) == .installed else {
            throw LocalAudioError.unavailable("Install the on-device English speech model first. Recording has not started.")
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { throw LocalAudioError.unavailable("No local speech audio format is available.") }
        let analyzer = SpeechAnalyzer(modules: [module])
        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .bufferingOldest(1024))
        try await analyzer.prepareToAnalyze(in: format)
        let pipe = LocalSpeechPipe(format: format, analyzer: analyzer, continuation: continuation, failure: failure, pressure: pressure)
        pipe.resultTask = Task {
            do {
                for try await result in module.results { await onText(String(result.text.characters), result.isFinal) }
            } catch is CancellationError {} catch { pipe.rememberFailure("On-device transcription stopped. No cloud fallback was used.") }
        }
        do { try await analyzer.start(inputSequence:stream) }
        catch { pipe.closeInput(); pipe.resultTask?.cancel(); throw error }
        return pipe
    }
    private init(format: AVAudioFormat, analyzer: SpeechAnalyzer, continuation: AsyncStream<AnalyzerInput>.Continuation, failure: @escaping @Sendable (String) -> Void, pressure: @escaping @Sendable (Bool) -> Void) {
        self.format = format; self.analyzer = analyzer; self.continuation = continuation; self.failure = failure; self.pressure = pressure
    }
    deinit { continuation.finish(); resultTask?.cancel() }
    func append(_ input: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        guard input.frameLength > 0 else { return }
        guard input.format.sampleRate.isFinite, (8_000...192_000).contains(input.format.sampleRate), (1...8).contains(input.format.channelCount), Double(input.frameLength)/input.format.sampleRate <= 5 else { fail("The selected audio input returned an unusable format. Capture stopped."); return }
        if inputFormat != input.format {
            converter = AVAudioConverter(from: input.format, to: format)
            inputFormat = input.format
        }
        guard let converter else { fail("This audio device cannot be converted for local transcription."); return }
        let capacity = AVAudioFrameCount(Double(input.frameLength) * format.sampleRate / input.format.sampleRate + 256)
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { fail("Audio buffering could not continue. Capture stopped; review coverage before using the notes."); return }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, state in
            if supplied { state.pointee = .noDataNow; return nil }
            supplied = true; state.pointee = .haveData; return input
        }
        guard status != .error, error == nil else { fail("Audio conversion failed. Capture stopped; the latest segment may be incomplete."); return }
        if output.frameLength > 0 {
            switch continuation.yield(AnalyzerInput(buffer: output)) {
            case .enqueued(let remaining):
                let high = pressureIsHigh ? remaining < 900 : remaining < 512
                if high != pressureIsHigh { pressureIsHigh = high; pressure(high) }
            case .dropped:
                fail("Local speech processing could not keep up. Capture stopped; the latest audio segment may be incomplete.")
            case .terminated: closed = true
            @unknown default: break
            }
        }
    }
    func reportFailure(_ message: String) { lock.lock(); defer { lock.unlock() }; guard !closed else { return }; fail(message) }
    private func fail(_ message: String) { closed = true; continuation.finish(); warnings.append(message); failure(message) }
    private func rememberFailure(_ message: String) { lock.lock(); warnings.append(message); lock.unlock(); failure(message) }
    func finish() async {
        closeInput()
        do { try await analyzer.finalizeAndFinishThroughEndOfInput() } catch { rememberFailure("The final speech segment could not be finalized. Review the provisional text; capture coverage is incomplete.") }
        await resultTask?.value
    }
    private func closeInput() { lock.lock(); closed = true; continuation.finish(); lock.unlock() }
}

@available(macOS 26.0, *)
final class MeetingAudioRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var system: (any LocalSpeechInputPipe)?
    private var microphone: (any LocalSpeechInputPipe)?
    func set(system: (any LocalSpeechInputPipe)?, microphone: (any LocalSpeechInputPipe)?) { lock.lock(); self.system = system; self.microphone = microphone; lock.unlock() }
    func append(_ input: AVAudioPCMBuffer, microphone isMicrophone: Bool) {
        lock.lock(); let pipe = isMicrophone ? microphone : system; lock.unlock()
        pipe?.append(input)
    }
    func append(_ sample: CMSampleBuffer, microphone: Bool) {
        guard CMSampleBufferGetNumSamples(sample) > 0 else { return }
        func gap() { lock.lock(); let pipe = microphone ? self.microphone : system; lock.unlock(); pipe?.reportFailure("The selected meeting audio stream returned an unreadable segment. Capture stopped; notes may be incomplete.") }
        guard let description = CMSampleBufferGetFormatDescription(sample),
              let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              let format = AVAudioFormat(streamDescription: basic),
              format.sampleRate.isFinite, (8_000...192_000).contains(format.sampleRate), (1...8).contains(format.channelCount),
              Double(CMSampleBufferGetNumSamples(sample))/format.sampleRate <= 5,
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))) else { gap(); return }
        pcm.frameLength = pcm.frameCapacity
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(pcm.frameLength), into: pcm.mutableAudioBufferList) == noErr else { gap(); return }
        append(pcm, microphone: microphone)
    }
}

@available(macOS 26.0, *)
@MainActor
final class LocalAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate, SCContentSharingPickerObserver {
    private nonisolated let relay = MeetingAudioRelay()
    private var stream: SCStream?
    private var engine: AVAudioEngine?
    private var systemPipe: (any LocalSpeechInputPipe)?
    private var microphonePipe: (any LocalSpeechInputPipe)?
    private var generation = UUID()
    private var transcriptionGeneration: UUID?
    private var selecting = false
    private var stopping = false
    private var pickerCompletion: ((Result<Void, Error>) -> Void)?
    var onText: (String, String, Bool, LocalSpeechText?) -> Void = { _, _, _, _ in }
    private let whisperAssets: LocalWhisperAssets?
    private var whisper: OfflineWhisperSession?
    private let whisperLanguage: LocalWhisperLanguage
    init(whisperAssets: LocalWhisperAssets? = nil, language: LocalWhisperLanguage = .automatic) { self.whisperAssets = whisperAssets; whisperLanguage = language; super.init() }
    private func prepareSpeech(expected: UUID) async throws {
        if let whisperAssets, whisper == nil {
            let loaded = try await OfflineWhisperSession.load(assets:whisperAssets,language:whisperLanguage)
            guard generation == expected, !stopping, !Task.isCancelled else { await loaded.unload(); throw CancellationError() }
            whisper = loaded
        }
        guard generation == expected, !stopping else { throw CancellationError() }
        try Task.checkCancellation()
    }
    var onFailure: (String) -> Void = { _ in }
    var onWarning: (String) -> Void = { _ in }
    var onSpeechPressure: (Bool) -> Void = { _ in }
    private var pressuredInputs: Set<String> = []
    private var finishedInputStatuses: [LocalCaptureInputStatus] = []
    var inputStatuses: [LocalCaptureInputStatus] {
        var result: [LocalCaptureInputStatus] = []
        if let systemPipe { result.append(.init(source: "Meeting audio", health: systemPipe.inputHealth)) }
        if let microphonePipe { result.append(.init(source: "Microphone", health: microphonePipe.inputHealth)) }
        return result.isEmpty ? finishedInputStatuses : result
    }

    static func installSpeechAssets() async throws {
        try NetworkAccessPolicy.requireOnline()
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) else { throw LocalAudioError.unavailable("English is not supported by the local speech transcriber.") }
        let module = SpeechTranscriber(locale: locale, preset: .transcription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) { try await request.downloadAndInstall() }
    }
    private func pipe(_ source: String, generation expected: UUID) async throws -> any LocalSpeechInputPipe {
        transcriptionGeneration = expected
        let failure: @Sendable (String) -> Void = { [weak self] message in
            Task { @MainActor in guard let self, self.transcriptionGeneration == expected else { return }; self.onFailure(source+": "+message) }
        }
        let pressure: @Sendable (Bool) -> Void = { [weak self] high in
            Task { @MainActor in
                guard let self, self.generation == expected else { return }
                if high { self.pressuredInputs.insert(source) } else { self.pressuredInputs.remove(source) }
                self.onSpeechPressure(!self.pressuredInputs.isEmpty)
            }
        }
        if let whisper {
            let warning: @Sendable (String) async -> Void = { [weak self] message in
                await MainActor.run { guard let self, self.transcriptionGeneration == expected else { return }; self.onWarning(source+": "+message) }
            }
            return WhisperSpeechPipe(recognize:{ try await whisper.transcribe($0, onWarning: warning) },onText:{ [weak self] value in
                await MainActor.run { guard let self, self.transcriptionGeneration == expected else { return }; self.onText(source,value.text,true,value) }
            },failure:failure,pressure:pressure,warning: { [weak self] message in
                await MainActor.run { guard let self, self.transcriptionGeneration == expected else { return }; self.onWarning(source+": "+message) }
            })
        }
        // Apple is used only when explicitly chosen, never as a Whisper fallback.
        guard whisperAssets == nil else { throw LocalWhisperSetupError.unavailable }
        return try await LocalSpeechPipe.make(onText:{ [weak self] text,final in
            await MainActor.run { guard let self, self.transcriptionGeneration == expected else { return }; self.onText(source,text,final,nil) }
        },failure:failure,pressure:pressure)
    }
    func startMicrophone() async throws {
        let expected = generation
        try await prepareSpeech(expected:expected)
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw LocalAudioError.unavailable("Microphone access was declined. Enable Work Hub in macOS Privacy & Security → Microphone if you want voice input.") }
        guard expected == generation else { throw CancellationError() }
        let speech = try await pipe("Microphone", generation: expected)
        guard expected == generation else { await speech.finish(); throw CancellationError() }
        microphonePipe = speech; relay.set(system: nil, microphone: speech)
        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw LocalAudioError.unavailable("No usable microphone was found.") }
        engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { [relay] buffer, _ in relay.append(buffer, microphone: true) }
        self.engine = engine
        engine.prepare(); try engine.start()
    }
    func chooseMeetingAudio(includeMicrophone: Bool) async throws {
        let expected = generation
        try await prepareSpeech(expected:expected)
        systemPipe = try await pipe("Meeting audio", generation: expected)
        guard expected == generation, !Task.isCancelled else { throw CancellationError() }
        if includeMicrophone {
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw LocalAudioError.unavailable("Microphone access was declined; no meeting capture was started.") }
            microphonePipe = try await pipe("Microphone", generation: expected)
        }
        guard expected == generation else { throw CancellationError() }
        relay.set(system: systemPipe, microphone: microphonePipe)
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleApplication]
        config.excludedBundleIDs = ["com.local.workhub"]
        config.allowsChangingSelectedContent = false
        picker.defaultConfiguration = config
        picker.add(self); picker.isActive = true; selecting = true
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            pickerCompletion = { continuation.resume(with: $0) }
            picker.present(using: .application)
        }
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor [weak self] in
            guard let self, self.selecting else { return }
            self.selecting = false
            let completion = self.pickerCompletion; self.pickerCompletion = nil
            do {
                let config = SCStreamConfiguration()
                config.capturesAudio = true; config.excludesCurrentProcessAudio = true
                config.sampleRate = 48_000; config.channelCount = 1
                config.width = 2; config.height = 2; config.minimumFrameInterval = CMTime(seconds: 1, preferredTimescale: 1)
                config.captureMicrophone = self.microphonePipe != nil
                let capture = SCStream(filter: filter, configuration: config, delegate: self)
                try capture.addStreamOutput(self, type: .audio, sampleHandlerQueue: DispatchQueue(label: "workhub.meeting-audio"))
                if config.captureMicrophone { try capture.addStreamOutput(self, type: .microphone, sampleHandlerQueue: DispatchQueue(label: "workhub.meeting-microphone")) }
                self.stream = capture
                let expected = self.generation
                try await capture.startCapture()
                guard self.generation == expected else { try? await capture.stopCapture(); throw CancellationError() }
                completion?(.success(()))
            } catch { completion?(.failure(error)) }
        }
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor [weak self] in self?.cancelPicker() }
    }
    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        Task { @MainActor [weak self] in self?.cancelPicker() }
    }
    private func cancelPicker() {
        selecting = false
        let completion = pickerCompletion; pickerCompletion = nil
        completion?(.failure(CancellationError()))
    }
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio || type == .microphone { relay.append(sampleBuffer, microphone: type == .microphone) }
    }
    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor [weak self] in guard let self, !self.stopping, self.stream != nil else { return }; self.onFailure("macOS stopped meeting capture. Your existing text remains available.") }
    }
    func stop() async {
        guard !stopping else { return }; stopping = true
        generation = UUID()
        cancelPicker()
        SCContentSharingPicker.shared.remove(self); SCContentSharingPicker.shared.isActive = false
        let capture = stream; stream = nil
        relay.set(system: nil, microphone: nil)
        if let engine { engine.inputNode.removeTap(onBus: 0); engine.stop() }; engine = nil
        try? await capture?.stopCapture()
        await systemPipe?.finish(); await microphonePipe?.finish()
        finishedInputStatuses = inputStatuses
        let warnings = (systemPipe?.failureMessages ?? []).map { "Meeting audio: "+$0 }+(microphonePipe?.failureMessages ?? []).map { "Microphone: "+$0 }
        for message in Set(warnings) { onFailure(message) }
        await whisper?.unload(); whisper = nil
        await Task.yield()
        transcriptionGeneration = nil
        systemPipe = nil; microphonePipe = nil; generation = UUID()
    }
}
