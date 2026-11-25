import AVFoundation
import CryptoKit
import Darwin
import Foundation
import WorkHubCore

/// Explicit user-selected recording evaluation. Separate from invented fixtures.
/// No device, accounts, GUI, provider or model download; contents never go to stdout.
@MainActor
enum LocalRecordingSpeechEvaluation {
    struct Window: Codable {
        let number: Int
        let start: Double
        let end: Double
        let ownedStart: Double
        let processingSeconds: Double
        let text: String?
        let raw: String
        let wordCount: Int
        let offAudioWords: Int
        let meanWordProbability: Double?
        let error: String?
    }
    struct Metrics: Codable {
        let audioSHA256: String
        let audioSeconds: Double
        let language: String
        let processingSeconds: Double
        let windows: Int
        let nonemptyWindows: Int
        let failedWindows: Int
        let offAudioWords: Int
        let retainedCharacters: Int
        let latinLetters: Int
        let hindiLetters: Int
        let uncertainWindows: Int
        let detectedLanguages: [String:Int]?
        let backends: [String:Int]?
        let errors: [String]
        let warnings: [String]
    }
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var windows: [Window] = []
        private var texts: [LocalSpeechText] = []
        private var errors: [String] = []
        private var warnings: [String] = []
        private var pressure = false
        private var languages: [String:Int] = [:]
        private var backends: [String:Int] = [:]
        func backend(_ code: String) { lock.withLock { backends[code, default:0] += 1 } }
        var backendCounts: [String:Int] { lock.withLock { backends } }
        func language(_ code: String) { lock.withLock { languages[code, default:0] += 1 } }
        var languageCounts: [String:Int] { lock.withLock { languages } }
        func window(_ value: Window) { lock.withLock { windows.append(value) } }
        func text(_ value: LocalSpeechText) { lock.withLock { texts.append(value) } }
        func error(_ value: String) { lock.withLock { errors.append(value) } }
        func warning(_ value: String) { lock.withLock { if !warnings.contains(value) { warnings.append(value) } } }
        func pressured(_ value: Bool) { lock.withLock { pressure = value } }
        var pressured: Bool { lock.withLock { pressure } }
        func snapshot() -> ([Window], [LocalSpeechText], [String], [String]) { lock.withLock { (windows, texts, errors, warnings) } }
    }
    private final class DecodeLog: @unchecked Sendable {
        private let lock = NSLock()
        private var raw = ""
        private var words: [LocalSpeechWord] = []
        func text(_ text: String) { lock.withLock { raw = text } }
        func alignment(_ words: [LocalSpeechWord]) { lock.withLock { self.words = words } }
        var snapshot: (String, [LocalSpeechWord]) { lock.withLock { (raw, words) } }
    }
    static func run(folder: URL, audio: URL, output: URL, language: LocalWhisperLanguage) async throws -> Metrics {
        let fm = FileManager.default
        let input = try LocalSpeechRecordingInput(url: audio)
        let file = try AVAudioFile(forReading: input.url), format = file.processingFormat
        let seconds = Double(file.length) / format.sampleRate
        guard format.sampleRate == 16_000, format.channelCount == 1, format.commonFormat == .pcmFormatFloat32,
              seconds == input.seconds, file.length == input.frames else { throw LocalSpeechChunkError.invalidAudio }
        let destination = output.standardizedFileURL
        guard !fm.fileExists(atPath: destination.path) else { throw LocalSpeechChunkError.invalidAudio }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard destination.resolvingSymlinksInPath().path == destination.path else { throw LocalSpeechChunkError.invalidAudio }
        let assets = try LocalWhisperAssets(folder: folder)
        let started = ContinuousClock.now
        let session = try await OfflineWhisperSession.load(assets: assets, language: language)
        let log = Log()
        let pipe = WhisperSpeechPipe(recognize: { chunk in
            let clock = ContinuousClock.now, decode = DecodeLog()
            do {
                let text = try await session.transcribe(chunk, diagnostic: decode.text, alignmentDiagnostic: decode.alignment, languageDiagnostic: log.language, backendDiagnostic: log.backend, onWarning: log.warning)
                let (raw, words) = decode.snapshot
                log.window(.init(number: chunk.number, start: chunk.start, end: chunk.end, ownedStart: chunk.ownedStart,
                                 processingSeconds: elapsed(clock), text: text?.text, raw: raw, wordCount: words.count,
                                 offAudioWords: words.filter { $0.start >= chunk.end-chunk.start || $0.end > chunk.end-chunk.start+0.5 }.count,
                                 meanWordProbability: words.isEmpty ? nil : words.reduce(0) { $0+Double($1.probability) } / Double(words.count), error: nil))
                return text
            } catch {
                log.window(.init(number: chunk.number, start: chunk.start, end: chunk.end, ownedStart: chunk.ownedStart, processingSeconds: elapsed(clock), text: nil, raw: "", wordCount: 0, offAudioWords: 0, meanWordProbability: nil, error: "Decoder or result validation failed"))
                throw error
            }
        }, onText: log.text, failure: log.error, pressure: log.pressured, warning: log.warning)
        do {
            while file.framePosition < file.length {
                while log.pressured { try await Task.sleep(for: .milliseconds(20)) }
                let count = AVAudioFrameCount(min(file.length-file.framePosition, 80_000))
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { throw LocalSpeechChunkError.invalidAudio }
                try file.read(into: buffer, frameCount: count)
                guard buffer.frameLength > 0 else { throw LocalSpeechChunkError.invalidAudio }
                pipe.append(buffer)
            }
            await pipe.finish(); await session.unload()
        } catch { await pipe.finish(); await session.unload(); throw error }
        let (windows, texts, errors, warnings) = log.snapshot()
        let transcript = texts.map { String(format: "[%.2f–%.2f] ", $0.start, $0.end)+$0.text }.joined(separator: "\n\n")
        let scalars = texts.map(\.text).joined().unicodeScalars
        guard try LocalSpeechRecordingInput(url: audio).sha256 == input.sha256 else { throw LocalSpeechChunkError.invalidAudio }
        let metrics = Metrics(audioSHA256: input.sha256, audioSeconds: seconds, language: language.rawValue, processingSeconds: elapsed(started), windows: windows.count,
                              nonemptyWindows: windows.filter { !($0.text ?? "").isEmpty }.count, failedWindows: windows.filter { $0.error != nil }.count,
                              offAudioWords: windows.reduce(0) { $0+$1.offAudioWords }, retainedCharacters: transcript.count,
                              latinLetters: scalars.filter { $0.properties.isAlphabetic && $0.value < 0x0250 }.count,
                              hindiLetters: scalars.filter { $0.properties.isAlphabetic && (0x0900...0x097F).contains($0.value) }.count,
                              uncertainWindows: texts.filter(\.uncertain).count, detectedLanguages: log.languageCounts, backends:log.backendCounts, errors: errors, warnings: warnings)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try write(encoder.encode(windows), to: destination.appendingPathComponent("windows.json"))
        try write(Data(transcript.utf8), to: destination.appendingPathComponent("transcript.txt"))
        try write(encoder.encode(metrics), to: destination.appendingPathComponent("metrics.json"))
        return metrics
    }
    static func summarize(evaluation: URL, modelName: String) async throws -> Int {
        let root = evaluation.standardizedFileURL
        guard root.isFileURL, root.resolvingSymlinksInPath().path == root.path else { throw LocalSpeechChunkError.invalidAudio }
        let source = root.appendingPathComponent("transcript.txt")
        let attributes = try FileManager.default.attributesOfItem(atPath: source.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              ((attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o077 == 0,
              source.resolvingSymlinksInPath().path == source.path,
              let size = (attributes[.size] as? NSNumber)?.intValue, (1...1_000_000).contains(size) else { throw LocalSpeechChunkError.invalidAudio }
        let text = try String(contentsOf: source, encoding: .utf8)
        guard let model = try await LocalOllamaMeetingModel.list().first(where: { $0.name == modelName }) else { throw LocalModelError.unavailable }
        let sections = try LongMeetingReview.sections(text: text, includeTail: true)
        var notes: [LongMeetingReview.Note] = []
        for section in sections {
            // Source input can be larger than a reduction note; split into
            // byte-bounded text without dropping the start/middle/end.
            var remaining = section.text[...]
            while !remaining.isEmpty {
                var count = 0, end = remaining.startIndex
                while end < remaining.endIndex {
                    let next = remaining.index(after: end), bytes = remaining[end..<next].utf8.count
                    if count+bytes > 2500 { break }; count += bytes; end = next
                }
                guard end > remaining.startIndex else { throw LocalModelError.invalid }
                notes.append(.init(id: "section-\(section.number)-\(notes.count)", text: String(remaining[..<end]), sections: [section.number]))
                remaining = remaining[end...]
            }
        }
        var level = 0
        repeat {
            let batches = try LongMeetingReview.reductionBatches(notes)
            var next: [LongMeetingReview.Note] = []
            for (index, batch) in batches.enumerated() {
                next.append(try await OllamaMeetingReasoner.summary(model: model, notes: batch, id: "level-\(level)-\(index)", language: .english))
            }
            notes = next; level += 1
            guard level <= 12 else { throw LocalModelError.invalid }
        } while notes.count > 1
        guard let summary = notes.first, summary.sections.count == sections.count else { throw LocalModelError.invalid }
        try MeetingSummaryLanguage.english.validateGeneratedText(summary.text)
        let metricsData = try Data(contentsOf: root.appendingPathComponent("metrics.json"))
        let metrics = try JSONDecoder().decode(Metrics.self, from: metricsData)
        let document = "# English meeting summary — review required\n\nBased on an unverified machine transcript. Speaker identity, ownership and wording are not independently established. No task or source change was made.\n\nTranscript coverage: \(metrics.nonemptyWindows)/\(metrics.windows) windows retained text; \(metrics.uncertainWindows) are flagged uncertain. Empty windows do not prove silence, and processing every text section does not establish full spoken coverage.\n\n"+summary.text+"\n"
        try write(Data(document.utf8), to: root.appendingPathComponent("english-summary.md"))
        return sections.count
    }
    static func installComparison(folder: URL) async throws -> URL {
        let source = try LocalWhisperAssets(folder: folder).folder
        let installer = LocalSpeechModelInstaller(root: LocalSpeechModelInstaller.applicationRoot)
        // Reuse only exact public files from this explicit cache. The production
        // installer checks every pinned hash and publishes atomically. No network.
        return try await installer.install(manifest: .multilingualTurboFull, fetch: { file, _ in
            let original = source.appendingPathComponent(file.path)
            guard original.resolvingSymlinksInPath().path.hasPrefix(source.path+"/") else { throw LocalModelError.integrity }
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("workhub-public-model-"+UUID().uuidString)
            try FileManager.default.copyItem(at: original, to: temporary)
            return temporary
        }, requireOnline: {})
    }
    private nonisolated static func elapsed(_ start: ContinuousClock.Instant) -> Double {
        let components = start.duration(to: .now).components
        return Double(components.seconds)+Double(components.attoseconds)/1e18
    }
    private static func write(_ data: Data, to url: URL) throws {
        let descriptor = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard descriptor >= 0 else { throw LocalSpeechChunkError.invalidAudio }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        try file.write(contentsOf: data); try file.synchronize()
    }
}
