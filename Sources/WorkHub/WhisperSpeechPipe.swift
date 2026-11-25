import AVFoundation
import Foundation
import WorkHubCore

protocol LocalSpeechInputPipe: AnyObject, Sendable {
    func append(_ input: AVAudioPCMBuffer)
    func reportFailure(_ message: String)
    func finish() async
    var failureMessages: [String] { get }
    var inputHealth: LocalSpeechInputHealth? { get }
}
extension LocalSpeechInputPipe { var inputHealth: LocalSpeechInputHealth? { nil } }

/// At most one in-flight window, two queued windows and one final tail per input.
/// Signals coalesce; audio never travels in unbounded Tasks or an audio file.
final class WhisperSpeechPipe: LocalSpeechInputPipe, @unchecked Sendable {
    typealias Recognize = @Sendable (LocalSpeechChunk) async throws -> LocalSpeechText?
    private let lock = NSLock()
    private let format = AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:16_000,channels:1,interleaved:false)!
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private var chunker = LocalSpeechChunker()
    private var queue: [LocalSpeechChunk] = []
    private var finalTail: LocalSpeechChunk?
    private var closed = false
    private var failed = false
    private var warnings: [String] = []
    private var health = LocalSpeechInputHealth()
    var inputHealth: LocalSpeechInputHealth? { lock.lock(); defer { lock.unlock() }; return health }
    var failureMessages: [String] { lock.lock(); defer { lock.unlock() }; return warnings }
    private var high = false
    private var inFlight = false
    private let signal: AsyncStream<Void>.Continuation
    private var worker: Task<Void,Never>?
    private let failure: @Sendable (String) -> Void
    private let pressure: @Sendable (Bool) -> Void

    init(recognize: @escaping Recognize, onText: @escaping @Sendable (LocalSpeechText) async -> Void,
         failure: @escaping @Sendable (String) -> Void, pressure: @escaping @Sendable (Bool) -> Void,
         warning: @escaping @Sendable (String) async -> Void = { _ in }) {
        let (signals,continuation) = AsyncStream.makeStream(of:Void.self,bufferingPolicy:.bufferingNewest(1))
        signal = continuation; self.failure = failure; self.pressure = pressure
        worker = Task { [weak self] in
            var invalidWindows = 0
            for await _ in signals {
                while let self, let chunk = self.take() {
                    defer { self.completed() }
                    do {
                        if let result = try await recognize(chunk) { await onText(result) }
                        invalidWindows = 0
                    } catch LocalSpeechChunkError.invalidResult {
                        invalidWindows += 1; self.rejectWindow()
                        if invalidWindows < 3 {
                            await warning("A speech window had invalid timing or text and was omitted. Capture continues; review transcript gaps before using notes.")
                            continue
                        }
                        self.abort("Three successive speech windows had invalid results. Capture stopped; check the selected input and local model before retrying.")
                        return
                    } catch {
                        let reason = (error as? LocalSpeechChunkError)?.localizedDescription ?? "The local speech decoder could not finish this window."
                        self.abort(reason+" Existing text is retained; the last segment may be incomplete.")
                        return
                    }
                }
            }
        }
    }
    deinit { signal.finish(); worker?.cancel() }
    func append(_ input: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard !closed, input.frameLength > 0 else { return }
        guard input.format.sampleRate.isFinite, (8_000...192_000).contains(input.format.sampleRate),
              (1...8).contains(input.format.channelCount), Double(input.frameLength)/input.format.sampleRate <= 5 else {
            fail("The audio input exceeded the supported format or buffer size. Capture stopped; review coverage."); return
        }
        if inputFormat != input.format { converter = AVAudioConverter(from:input.format,to:format); inputFormat = input.format }
        guard let converter else { fail("This audio device cannot be converted for local Whisper transcription."); return }
        let capacity = AVAudioFrameCount(Double(input.frameLength)*16_000/input.format.sampleRate+256)
        guard let output = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:capacity) else { fail("Local audio buffering failed. Capture stopped."); return }
        var supplied = false, error: NSError?
        let status = converter.convert(to:output,error:&error) { _,state in
            if supplied { state.pointee = .noDataNow; return nil }
            supplied = true; state.pointee = .haveData; return input
        }
        guard status != .error, error == nil, let samples = output.floatChannelData?[0] else { fail("Audio conversion failed. Capture stopped; the latest speech may be incomplete."); return }
        guard output.frameLength > 0 else { return }
        ingest(Array(UnsafeBufferPointer(start:samples,count:Int(output.frameLength))))
    }
    private func ingest(_ samples: [Float]) {
        do {
            let chunks = try chunker.append(samples)
            health.receive(samples)
            for chunk in chunks {
                guard queue.count < 2 else { fail(LocalSpeechChunkError.overflow.localizedDescription); return }
                queue.append(chunk)
            }
            updatePressure()
            if !chunks.isEmpty { signal.yield(()) }
        } catch { fail(error.localizedDescription) }
    }
    private func rejectWindow() { lock.lock(); health.rejectedWindow(); lock.unlock() }
    func reportFailure(_ message: String) { lock.lock(); defer { lock.unlock() }; guard !closed else { return }; fail(message) }
    private func fail(_ message: String) {
        guard !failed else { return }; failed = true; closed = true; warnings.append(message)
        // Keep already accepted windows; the missing tail is explicitly disclosed.
        chunker = .init(); signal.finish(); failure(message)
    }
    private func abort(_ message: String) {
        lock.lock(); defer { lock.unlock() }
        queue = []; finalTail = nil; chunker = .init()
        if !failed { failed = true; warnings.append(message); failure(message) }
        closed = true; signal.finish(); updatePressure()
    }
    private func updatePressure() {
        let value = inFlight || !queue.isEmpty || finalTail != nil
        if value != high { high = value; pressure(value) }
    }
    private func take() -> LocalSpeechChunk? {
        lock.lock(); defer { lock.unlock() }
        let next: LocalSpeechChunk?
        if !queue.isEmpty { next = queue.removeFirst() }
        else { next = finalTail; finalTail = nil }
        if next != nil { inFlight = true }
        updatePressure(); return next
    }
    private func completed() { lock.lock(); defer { lock.unlock() }; inFlight = false; updatePressure() }
    private func seal() {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        // Drain the sample-rate converter's small internal tail before sealing.
        if let converter {
            for attempt in 0..<3 {
                guard let output = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4096) else { fail("The final audio conversion could not finish. Coverage may be incomplete."); return }
                var error: NSError?
                let status = converter.convert(to:output,error:&error) { _,state in state.pointee = .endOfStream; return nil }
                guard status != .error, error == nil else { fail("The final audio conversion failed. Coverage may be incomplete."); return }
                if output.frameLength > 0, let samples = output.floatChannelData?[0] { ingest(Array(UnsafeBufferPointer(start:samples,count:Int(output.frameLength)))) }
                if closed { return }
                if status == .endOfStream || output.frameLength == 0 { break }
                if attempt == 2 { fail("The final audio conversion exceeded its bound. Coverage may be incomplete."); return }
            }
        }
        closed = true; finalTail = chunker.finish(); updatePressure(); signal.yield(()); signal.finish()
    }
    func finish() async { seal(); await worker?.value }
}
