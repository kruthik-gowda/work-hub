import AVFoundation
import Foundation
import WorkHubCore

/// Explicit developer-only, invented audio fixtures. Never opens an audio device
/// or account and never runs through normal application launch.
@MainActor
enum LocalSpeechEvaluation {
    struct Manifest: Decodable { let synthetic: Bool; let cases: [Sample] }
    struct Sample: Decodable {
        let id: String
        let file: String
        let language: String
        let reference: String
        let required: [[String]]
        let silence: Bool
    }
    struct Result: Encodable {
        let id: String
        let language: String
        let audioSeconds: Double
        let processingSeconds: Double
        let transcript: String
        let referenceWords: Int
        let wordEdits: Int
        let missingConcepts: [[String]]
        let segmentCount: Int
        let errors: [String]
        let warnings: [String]
        let rawDecoderText: String
        let alignmentIssues: [String]
        let passed: Bool
    }
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var words: [LocalSpeechText] = []
        private var failures: [String] = []
        private var pressure = false
        private var warnings: [String] = []
        private var raw = ""
        private var alignment: [LocalSpeechWord] = []
        func text(_ value: LocalSpeechText) { lock.lock(); defer { lock.unlock() }; words.append(value) }
        func fail(_ value: String) { lock.lock(); defer { lock.unlock() }; failures.append(value) }
        func pressured(_ value: Bool) { lock.lock(); defer { lock.unlock() }; pressure = value }
        func snapshot() -> ([LocalSpeechText], [String], Bool) { lock.lock(); defer { lock.unlock() }; return (words, failures, pressure) }
        func rawText(_ value: String) { lock.lock(); defer { lock.unlock() }; raw += value }
        func warn(_ value: String) { lock.lock(); defer { lock.unlock() }; if !warnings.contains(value) { warnings.append(value) } }
        func warningMessages() -> [String] { lock.lock(); defer { lock.unlock() }; return warnings }
        func aligned(_ value: [LocalSpeechWord], seconds: Double) {
            lock.lock(); defer { lock.unlock() }
            var previous = -1.0
            for word in value {
                if word.start < previous || word.start < 0 || word.end < word.start || word.end > seconds+0.5 || !word.start.isFinite || !word.end.isFinite || !word.probability.isFinite || !(0...1).contains(word.probability) { alignment.append(word) }
                previous = word.start
            }
        }
        func diagnostics() -> (String, [String]) { lock.lock(); defer { lock.unlock() }; return (raw, alignment.prefix(20).map { "\($0.text): \($0.start)...\($0.end), p=\($0.probability)" }) }
    }
    static func run(folder: URL, manifest: URL) async throws -> [Result] {
        let handle = try FileHandle(forReadingFrom: manifest); defer { try? handle.close() }
        let data = try handle.read(upToCount: 64_001) ?? Data()
        guard data.count <= 64_000 else { throw LocalSpeechChunkError.invalidAudio }
        let input = try JSONDecoder().decode(Manifest.self, from: data)
        guard input.synthetic, (1...12).contains(input.cases.count), Set(input.cases.map(\.id)).count == input.cases.count else { throw LocalSpeechChunkError.invalidAudio }
        let root = manifest.deletingLastPathComponent().resolvingSymlinksInPath()
        let assets = try LocalWhisperAssets(folder: folder)
        var output: [Result] = []
        for sample in input.cases {
            let audio = root.appendingPathComponent(sample.file).resolvingSymlinksInPath()
            guard !sample.file.contains("/"), audio.deletingLastPathComponent() == root,
                  let language = LocalWhisperLanguage(rawValue: sample.language),
                  let size = try audio.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0, size <= 10_000_000 else { throw LocalSpeechChunkError.invalidAudio }
            let file = try AVAudioFile(forReading: audio), format = file.processingFormat
            let seconds = Double(file.length)/format.sampleRate
            guard format.sampleRate.isFinite, (8_000...192_000).contains(format.sampleRate), (1...2).contains(format.channelCount), seconds > 0, seconds <= 120 else { throw LocalSpeechChunkError.invalidAudio }
            let started = ContinuousClock.now, session = try await OfflineWhisperSession.load(assets: assets, language: language), log = Log()
            let pipe = WhisperSpeechPipe(recognize: { chunk in try await session.transcribe(chunk, diagnostic: log.rawText, alignmentDiagnostic: { log.aligned($0, seconds: Double(chunk.samples.count)/16_000) }, onWarning: { log.warn($0) }) }, onText: log.text, failure: log.fail, pressure: log.pressured)
            do {
                while file.framePosition < file.length {
                    // File evaluation is paced by the bounded worker, not an
                    // unbounded queue. This is not a wall-clock capture soak.
                    while log.snapshot().2 { try await Task.sleep(for: .milliseconds(20)) }
                    let length = AVAudioFrameCount(min(file.length-file.framePosition, Int64(format.sampleRate*5)))
                    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length) else { throw LocalSpeechChunkError.invalidAudio }
                    try file.read(into: buffer, frameCount: length); pipe.append(buffer)
                }
                await pipe.finish(); await session.unload()
            } catch { await pipe.finish(); await session.unload(); throw error }
            let (segments, errors, _) = log.snapshot(), text = segments.map(\.text).joined(separator: " ")
            let normalized = " "+words(text).joined(separator: " ")+" "
            let missing = sample.required.filter { alternatives in !alternatives.contains { normalized.contains(" "+words($0).joined(separator: " ")+" ") } }
            let reference = words(sample.reference), actual = words(text)
            let duration = started.duration(to: .now).components
            let elapsed = Double(duration.seconds)+Double(duration.attoseconds)/1e18
            let passed = errors.isEmpty && missing.isEmpty && (sample.silence ? actual.isEmpty : !actual.isEmpty)
            let (raw, issues) = log.diagnostics()
            output.append(.init(id: sample.id, language: sample.language, audioSeconds: seconds, processingSeconds: elapsed, transcript: text, referenceWords: reference.count, wordEdits: editDistance(reference, actual), missingConcepts: missing, segmentCount: segments.count, errors: errors, warnings: log.warningMessages(), rawDecoderText: raw, alignmentIssues: issues, passed: passed))
        }
        return output
    }
    private static func words(_ text: String) -> [String] {
        let allowed = CharacterSet.letters.union(.decimalDigits).union(.nonBaseCharacters)
        return String(String.UnicodeScalarView(text.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars.map { allowed.contains($0) ? $0 : " " })).split(whereSeparator: \.isWhitespace).map(String.init)
    }
    private static func editDistance(_ reference: [String], _ actual: [String]) -> Int {
        var prior = Array(0...actual.count)
        for (i, expected) in reference.enumerated() {
            var row = [i+1]
            for (j, word) in actual.enumerated() { row.append(min(prior[j+1]+1, row[j]+1, prior[j]+(word == expected ? 0 : 1))) }
            prior = row
        }
        return prior.last ?? reference.count
    }
}
