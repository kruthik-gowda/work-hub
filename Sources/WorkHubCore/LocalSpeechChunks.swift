import Foundation

public enum LocalWhisperLanguage: String, CaseIterable, Sendable {
    case automatic, englishHindi, english, hindi
    public var label: String {
        switch self { case .automatic: "Automatic"; case .englishHindi: "English + Hindi"; case .english: "English only"; case .hindi: "Hindi hint" }
    }
    public var code: String? {
        switch self { case .automatic, .englishHindi: nil; case .hindi: "hi"; case .english: "en" }
    }
}

/// Conservative comparison of two hypotheses from the same local model/audio.
/// Never combines their words or translates text. Script/confidence are useful
/// selection checks, not proof that wording was actually spoken.
public enum LocalMixedSpeechSelection {
    private static func latinWords(_ text: String) -> [String] {
        let text = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        guard let regex = try? NSRegularExpression(pattern: #"\p{Latin}+(?:['’]\p{Latin}+)*"#) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text).map { String(text[$0]).replacingOccurrences(of: "’", with: "'") } }
    }
    private static func hindiLetters(_ text: String) -> Int { text.unicodeScalars.filter { (0x0900...0x097F).contains($0.value) && $0.properties.isAlphabetic }.count }
    private static func hasHindi(_ text: String) -> Bool { hindiLetters(text) >= 4 }
    public static func needsHindiCheck(_ automatic: String) -> Bool { latinWords(automatic).count >= 3 && !hasHindi(automatic) }
    public static func preferTimedHindi(automatic: [LocalSpeechWord], hindi: [LocalSpeechWord], duration: Double, omitted: Int) -> Bool {
        guard duration.isFinite, duration > 0, duration <= 30, (0...2000).contains(omitted),
              !automatic.isEmpty, !hindi.isEmpty, automatic.count <= 2000, hindi.count <= 2000 else { return false }
        for words in [automatic, hindi] {
            var previous = -1.0, bytes = 0
            for word in words {
                bytes += word.text.utf8.count
                guard bytes <= 16_000, word.start.isFinite, word.end.isFinite, word.start >= previous, word.start >= 0, word.start < duration,
                      word.end >= word.start, word.end <= duration+0.5, word.probability.isFinite, (0...1).contains(word.probability) else { return false }
                previous = word.start
            }
        }
        let autoText = automatic.map(\.text).joined(), hindiText = hindi.map(\.text).joined()
        let probability = hindi.reduce(Float(0)) { $0+$1.probability }/Float(hindi.count)
        guard needsHindiCheck(autoText), hasHindi(hindiText), latinWords(hindiText).count >= 3, probability >= 0.65 else { return false }
        // Automatic decoding can render Hindi as English. Compare the complete
        // hypotheses, protecting English outside the alternate Hindi spans.
        // Never splice their words or accept an unaligned/padded alternative.
        var spans: [(Double, Double)] = [], current: (Double, Double)?
        for word in hindi {
            if latinWords(word.text).isEmpty {
                if hindiLetters(word.text) > 0 { current = (current?.0 ?? word.start, word.end) }
                else if let start = current?.0 { current = (start, word.end) }
            } else if let value = current { spans.append(value); current = nil }
        }
        if let current { spans.append(current) }
        guard !spans.isEmpty else { return false }
        let protected = automatic.filter { word in
            let midpoint = (word.start+word.end)/2
            return !spans.contains { midpoint >= $0.0 && midpoint <= $0.1 }
        }
        let alternateEnglish = latinWords(hindiText)
        // Automatic decoding may omit the Hindi passage and stretch English
        // timings across its gap. Full English agreement is stronger than a
        // time-based exclusion in that case: no English word can be removed,
        // reordered or replaced. Keep all existing confidence/timing guards.
        return latinWords(autoText) == alternateEnglish || latinWords(protected.map(\.text).joined()) == alternateEnglish
    }
}

public enum LocalSpeechChunkError: LocalizedError {
    case invalidAudio, overflow, invalidResult
    public var errorDescription: String? {
        switch self {
        case .invalidAudio: "The audio input was invalid or too large. Capture stopped; check coverage before using its notes."
        case .overflow: "Local transcription could not keep up. Capture stopped; queued or final speech may be incomplete."
        case .invalidResult: "The local speech result had invalid timing or text and was discarded. Review capture coverage."
        }
    }
}

public struct LocalSpeechChunk: Sendable {
    public static let sampleRate = 16_000
    public let number: Int
    public let startFrame: Int64
    public let ownedStartFrame: Int64
    public let endFrame: Int64
    public let final: Bool
    public let samples: [Float]
    public var start: TimeInterval { Double(startFrame)/Double(Self.sampleRate) }
    public var ownedStart: TimeInterval { Double(ownedStartFrame)/Double(Self.sampleRate) }
    public var end: TimeInterval { Double(endFrame)/Double(Self.sampleRate) }
    /// Remove only exact leading digital zeros before decoding. A long muted
    /// lead-in can dominate language/no-speech decisions. Preserve every nonzero
    /// sample (including arbitrarily quiet speech) and absolute ownership/time.
    public func droppingLeadingDigitalSilence() -> Self? {
        guard let first = samples.firstIndex(where: { $0 != 0 }) else { return nil }
        let ownedOffset = max(0, Int(ownedStartFrame-startFrame))
        guard ownedOffset < samples.count, samples[ownedOffset...].contains(where: { $0 != 0 }) else { return nil }
        guard first > 0 else { return self }
        let start = startFrame+Int64(first)
        return .init(number: number, startFrame: start, ownedStartFrame: max(ownedStartFrame,start), endFrame: endFrame, final: final, samples: Array(samples[first...]))
    }
}

/// A rolling window, never a full-meeting audio buffer. Two seconds of previous
/// audio help recognition at boundaries; word ownership uses absolute midpoints.
public struct LocalSpeechChunker: Sendable {
    public static let windowFrames = LocalSpeechChunk.sampleRate*30
    public static let overlapFrames = LocalSpeechChunk.sampleRate*2
    public static let maximumAppendFrames = LocalSpeechChunk.sampleRate*10
    private var samples: [Float] = []
    private var startFrame: Int64 = 0
    private var ownedStartFrame: Int64 = 0
    private var number = 0
    private var finished = false
    public init() {}
    public var bufferedFrames: Int { samples.count }
    public mutating func append(_ input: [Float]) throws -> [LocalSpeechChunk] {
        guard !finished, !input.isEmpty, input.count <= Self.maximumAppendFrames,
              input.allSatisfy({ $0.isFinite && abs($0) <= 2 }), startFrame < Int64.max-Int64(Self.windowFrames*2) else { throw LocalSpeechChunkError.invalidAudio }
        samples.append(contentsOf:input)
        var chunks: [LocalSpeechChunk] = []
        while samples.count >= Self.windowFrames {
            number += 1
            let end = startFrame+Int64(Self.windowFrames)
            chunks.append(.init(number:number,startFrame:startFrame,ownedStartFrame:ownedStartFrame,endFrame:end,final:false,samples:Array(samples.prefix(Self.windowFrames))))
            ownedStartFrame = end
            let stride = Self.windowFrames-Self.overlapFrames
            samples.removeFirst(stride); startFrame += Int64(stride)
        }
        return chunks
    }
    public mutating func finish() -> LocalSpeechChunk? {
        guard !finished else { return nil }; finished = true
        defer { samples = [] }
        let end = startFrame+Int64(samples.count)
        guard end > ownedStartFrame else { return nil }
        number += 1
        return .init(number:number,startFrame:startFrame,ownedStartFrame:ownedStartFrame,endFrame:end,final:true,samples:samples)
    }
}

public struct LocalSpeechWord: Equatable, Sendable {
    public let text: String
    public let start: TimeInterval
    public let end: TimeInterval
    public let probability: Float
    public init(text: String, start: TimeInterval, end: TimeInterval, probability: Float) { self.text = text; self.start = start; self.end = end; self.probability = probability }
}
public struct LocalSpeechText: Equatable, Sendable {
    public let text: String
    public let start: TimeInterval
    public let end: TimeInterval
    public let uncertain: Bool
    public init(text: String, start: TimeInterval, end: TimeInterval, uncertain: Bool) { self.text = text; self.start = start; self.end = end; self.uncertain = uncertain }
}
public enum LocalSpeechResultProjection {
    /// Decoder padding can produce words extending beyond the supplied audio.
    /// Discard the whole out-of-range word, keep valid neighboring words and
    /// strict validation for the captured interval,
    /// and return an explicit omission so capture can disclose the gap.
    public static func capturedText(words: [LocalSpeechWord], chunk: LocalSpeechChunk) throws -> (text: LocalSpeechText?, omitted: Int) {
        guard words.count <= 2000 else { throw LocalSpeechChunkError.invalidResult }
        let duration = Double(chunk.samples.count)/Double(LocalSpeechChunk.sampleRate)
        let captured = words.filter { !($0.start.isFinite && $0.end.isFinite && $0.end >= $0.start && ($0.start >= duration || $0.end > duration+0.5)) }
        let omitted = words.count-captured.count
        guard let value = try text(words: captured, chunk: chunk) else { return (nil, omitted) }
        return (.init(text: value.text, start: value.start, end: value.end, uncertain: value.uncertain || omitted > 0), omitted)
    }
    /// Timing remains model-reported, not verified ground truth. Midpoint
    /// ownership avoids replaying prior-window words; alignment can still err.
    public static func text(words: [LocalSpeechWord], chunk: LocalSpeechChunk) throws -> LocalSpeechText? {
        guard words.count <= 2000 else { throw LocalSpeechChunkError.invalidResult }
        var retained: [LocalSpeechWord] = [], bytes = 0, previousStart: TimeInterval = -1
        for word in words {
            guard word.start.isFinite, word.end.isFinite, word.start >= 0, word.end >= word.start,
                  word.end <= Double(chunk.samples.count)/Double(LocalSpeechChunk.sampleRate)+0.5,
                  word.start >= previousStart, word.probability.isFinite, (0...1).contains(word.probability),
                  word.text.utf8.count <= 2000, !word.text.unicodeScalars.contains(where:{ CharacterSet.controlCharacters.contains($0) && ![9,10,13].contains($0.value) }) else { throw LocalSpeechChunkError.invalidResult }
            previousStart = word.start
            let midpoint = chunk.start+(word.start+word.end)/2
            guard midpoint >= chunk.ownedStart, midpoint < chunk.end || (chunk.final && midpoint == chunk.end) else { continue }
            bytes += word.text.utf8.count
            guard bytes <= 16_000 else { throw LocalSpeechChunkError.invalidResult }
            retained.append(word)
        }
        let text = retained.map(\.text).joined().trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty, let first = retained.first, let last = retained.last else { return nil }
        return .init(text:text,start:chunk.start+first.start,end:min(chunk.end,chunk.start+last.end),uncertain:retained.contains { $0.probability < 0.5 })
    }
}

/// Validates only the user's selected local asset directory. No discovery,
/// credentials, network, user Documents cache or model download is performed.
public struct LocalWhisperAssets: Equatable, Sendable {
    public let folder: URL
    public init(folder: URL) throws {
        guard folder.isFileURL, folder.path.utf8.count <= 4000, folder.path.hasPrefix("/"),
              !folder.path.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) else { throw LocalSpeechChunkError.invalidAudio }
        let root = folder.standardizedFileURL.resolvingSymlinksInPath()
        let values = try root.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        guard values.isDirectory == true else { throw LocalWhisperSetupError.incomplete }
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey,.isRegularFileKey,.isSymbolicLinkKey,.isAliasFileKey,.fileSizeKey]
        var files = 0, total: Int64 = 0
        func validate(_ url: URL, maximum: Int64) throws {
            let v = try url.resourceValues(forKeys:keys)
            guard v.isAliasFile != true, url.resolvingSymlinksInPath().path.hasPrefix(root.path+"/") else { throw LocalWhisperSetupError.incomplete }
            if v.isRegularFile == true {
                let size = Int64(v.fileSize ?? -1)
                guard size >= 0, size <= maximum else { throw LocalWhisperSetupError.incomplete }
                files += 1; total += size
                guard files <= 10_000, total <= 8_000_000_000 else { throw LocalWhisperSetupError.incomplete }
            } else if v.isDirectory != true { throw LocalWhisperSetupError.incomplete }
        }
        for name in ["MelSpectrogram.mlmodelc","AudioEncoder.mlmodelc","TextDecoder.mlmodelc"] {
            let url = root.appendingPathComponent(name)
            try validate(url,maximum:8_000_000_000)
            var readFailed = false
            guard try url.resourceValues(forKeys:keys).isDirectory == true,
                  let enumerator = manager.enumerator(at:url,includingPropertiesForKeys:Array(keys),options:[],errorHandler:{ _,_ in readFailed = true; return false }) else { throw LocalWhisperSetupError.incomplete }
            var entries = 0
            while let child = enumerator.nextObject() as? URL {
                entries += 1; guard entries <= 10_000 else { throw LocalWhisperSetupError.incomplete }
                // Internal links are rejected too: enumerate and load the same finite tree.
                guard try child.resourceValues(forKeys:keys).isSymbolicLink != true else { throw LocalWhisperSetupError.incomplete }
                try validate(child,maximum:8_000_000_000)
            }
            guard entries > 0, !readFailed else { throw LocalWhisperSetupError.incomplete }
        }
        for name in ["tokenizer.json","tokenizer_config.json","config.json","chat_template.jinja","chat_template.json"] {
            let url = root.appendingPathComponent(name)
            let required = ["tokenizer.json","tokenizer_config.json"].contains(name)
            if !required && !manager.fileExists(atPath:url.path) { continue }
            try validate(url,maximum:20_000_000)
            let v = try url.resourceValues(forKeys:keys)
            guard v.isRegularFile == true, (v.fileSize ?? 0) > 0 else { throw LocalWhisperSetupError.incomplete }
        }
        self.folder = root
    }
}
public enum LocalWhisperSetupError: LocalizedError {
    case incomplete, tokenizer, englishOnly, unavailable
    public var errorDescription: String? {
        switch self {
        case .incomplete: "Choose a complete local Whisper Core ML folder with MelSpectrogram, AudioEncoder, TextDecoder and tokenizer.json/tokenizer_config.json. Missing assets never trigger a download."
        case .tokenizer: "The selected local tokenizer is missing required multilingual Whisper tokens. Choose compatible English/Hindi assets; no download was attempted."
        case .englishOnly: "This Whisper model is English-only. Choose a multilingual model for English/Hindi meetings."
        case .unavailable: "The selected local Whisper assets could not be loaded. Check their format and memory availability; no cloud fallback was used."
        }
    }
}
