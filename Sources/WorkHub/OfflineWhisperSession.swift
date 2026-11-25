import Foundation
@preconcurrency import WhisperKit
import WorkHubCore

/// Local-folder factories only. Never use WhisperKit's network-capable tokenizer
/// loader: it falls back to Hub downloads even when model download is disabled.
private struct OfflineWhisperTokenizer: WhisperTokenizer {
    let base: TokenizerWrapper
    let specialTokens: SpecialTokens
    let allLanguageTokens: Set<Int>
    let languageSymbols: [Int:String]
    init(folder: URL) async throws {
        let hub = HubApiWrapper(downloadBase:folder,hfToken:"",endpoint:"https://huggingface.co",useBackgroundSession:false)
        let tokenizer = try await AutoTokenizerWrapper.from(modelFolder:folder,hubApi:hub)
        func required(_ token: String) throws -> Int {
            guard let id = tokenizer.convertTokenToId(token) else { throw LocalWhisperSetupError.tokenizer }; return id
        }
        _ = try required("<|hi|>")
        guard let space = tokenizer.encode(text:" ").first else { throw LocalWhisperSetupError.tokenizer }
        specialTokens = try .init(endToken:required("<|endoftext|>"),englishToken:required("<|en|>"),noSpeechToken:required("<|nospeech|>"),noTimestampsToken:required("<|notimestamps|>"),specialTokenBegin:required("<|endoftext|>"),startOfPreviousToken:required("<|startofprev|>"),startOfTranscriptToken:required("<|startoftranscript|>"),timeTokenBegin:required("<|0.00|>"),transcribeToken:required("<|transcribe|>"),translateToken:required("<|translate|>"),whitespaceToken:space)
        var symbols: [Int:String] = [:]
        for code in Set(Constants.languages.values) { if let id = tokenizer.convertTokenToId("<|"+code+"|>") { symbols[id] = "<|"+code+"|>" } }
        languageSymbols = symbols
        allLanguageTokens = Set(symbols.keys)
        guard allLanguageTokens.contains(specialTokens.englishToken), allLanguageTokens.count >= 90 else { throw LocalWhisperSetupError.tokenizer }
        base = tokenizer
    }
    func encode(text: String) -> [Int] { base.encode(text:text) }
    func decode(tokens: [Int]) -> String {
        // WhisperKit decodes the sampled language ID to recover its code. BPE
        // decoding is for ordinary text; retain the exact control-token symbol.
        if tokens.count == 1, let symbol = languageSymbols[tokens[0]] { return symbol }
        return base.decode(tokens:tokens)
    }
    func convertTokenToId(_ token: String) -> Int? { base.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { base.convertIdToToken(id) }
    // Based on the MIT-licensed WhisperKit token/space grouping algorithm.
    // Hindi and English use spaces. Keep incomplete UTF-8 token pieces together.
    func splitToWordTokens(tokenIds: [Int]) -> (words: [String], wordTokens: [[Int]]) {
        var words: [String] = [], groups: [[Int]] = [], pending: [Int] = []
        for token in tokenIds {
            pending.append(token)
            let text = base.decode(tokens:pending)
            if text.contains("\u{fffd}") { continue }
            let punctuation = !text.isEmpty && text.trimmingCharacters(in:.whitespaces).unicodeScalars.allSatisfy(CharacterSet.punctuationCharacters.contains)
            if token >= specialTokens.specialTokenBegin || text.hasPrefix(" ") || punctuation || words.isEmpty {
                words.append(text); groups.append(pending)
            } else { words[words.count-1] += text; groups[groups.count-1].append(contentsOf:pending) }
            pending = []
        }
        if !pending.isEmpty { words.append(base.decode(tokens:pending)); groups.append(pending) }
        return (words,groups)
    }
}
private final class WhisperCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}

/// A single loaded model per capture, serialized across meeting and microphone
/// inputs. No model downloads, persistent transcript, cloud inference or audio file.
actor OfflineWhisperSession {
    static func checkTokenizer(folder: URL) async throws -> [String:Bool] {
        let assets = try LocalWhisperAssets(folder: folder)
        let tokenizer = try await OfflineWhisperTokenizer(folder: assets.folder)
        let en = tokenizer.convertTokenToId("<|en|>")!, hi = tokenizer.convertTokenToId("<|hi|>")!
        return ["englishBaseRoundTrip":tokenizer.base.decode(tokens:[en]) == "<|en|>", "hindiBaseRoundTrip":tokenizer.base.decode(tokens:[hi]) == "<|hi|>",
                "englishAdapterRoundTrip":tokenizer.decode(tokens:[en]) == "<|en|>", "hindiAdapterRoundTrip":tokenizer.decode(tokens:[hi]) == "<|hi|>"]
    }
    private let engine: WhisperKit
    private let assets: LocalWhisperAssets
    private let language: LocalWhisperLanguage
    private let languageDetector: LocalMLXLanguageDetector?
    private var owner: UUID?
    private var waiters: [(UUID,CheckedContinuation<Bool,Never>)] = []
    private init(engine: WhisperKit, assets: LocalWhisperAssets, language: LocalWhisperLanguage, detector: LocalMLXLanguageDetector?) { self.engine = engine; self.assets = assets; self.language = language; languageDetector = detector }
    static func load(assets: LocalWhisperAssets, language: LocalWhisperLanguage = .automatic) async throws -> OfflineWhisperSession {
        try Task.checkCancellation()
        let checked = try LocalWhisperAssets(folder:assets.folder)
        let tokenizer = try await OfflineWhisperTokenizer(folder:checked.folder)
        let config = WhisperKitConfig(modelFolder:checked.folder.path,tokenizerFolder:checked.folder,verbose:false,prewarm:false,load:false,download:false,useBackgroundDownloadSession:false)
        let engine = try await WhisperKit(config)
        // A preloaded tokenizer bypasses every default Hub fallback. The adapter
        // uses actual decoder shape, not WhisperKit's default variant metadata.
        engine.tokenizer = tokenizer
        do {
            try await engine.loadModels()
            guard let vocabulary = engine.textDecoder.logitsSize, [51865,51866].contains(vocabulary) else { throw LocalWhisperSetupError.englishOnly }
            engine.textDecoder.isModelMultilingual = true
            guard tokenizer.specialTokens.timeTokenBegin < vocabulary else { throw LocalWhisperSetupError.tokenizer }
            try Task.checkCancellation()
            let detector = language == .englishHindi ? try LocalMLXLanguageDetector.configured() : nil
            return .init(engine:engine,assets:checked,language:language,detector:detector)
        } catch { await engine.unloadModels(); throw error }
    }
    private func acquire(_ id: UUID, flag: WhisperCancellation) async -> Bool {
        if flag.isCancelled { return false }
        if owner == nil { owner = id; return true }
        return await withCheckedContinuation { waiters.append((id,$0)) }
    }
    private func cancelWaiting(_ id: UUID) {
        if let index = waiters.firstIndex(where:{ $0.0 == id }) { waiters.remove(at:index).1.resume(returning:false) }
    }
    private func release(_ id: UUID) {
        guard owner == id else { return }
        if waiters.isEmpty { owner = nil }
        else { let next = waiters.removeFirst(); owner = next.0; next.1.resume(returning:true) }
    }
    func transcribe(_ sourceChunk: LocalSpeechChunk, diagnostic: (@Sendable (String) -> Void)? = nil, alignmentDiagnostic: (@Sendable ([LocalSpeechWord]) -> Void)? = nil, languageDiagnostic: (@Sendable (String) -> Void)? = nil, backendDiagnostic: (@Sendable (String) -> Void)? = nil, onWarning: (@Sendable (String) async -> Void)? = nil) async throws -> LocalSpeechText? {
        let id = UUID(), flag = WhisperCancellation()
        return try await withTaskCancellationHandler {
            guard await acquire(id,flag:flag) else { throw CancellationError() }
            defer { release(id) }
            try Task.checkCancellation()
            guard sourceChunk.samples.count <= LocalSpeechChunker.windowFrames, sourceChunk.samples.count > 0 else { throw LocalSpeechChunkError.invalidAudio }
            // Digital silence carries no speech. Avoid asking the model to
            // invent text in padded/muted input; do not gate quiet real speech.
            guard let chunk = sourceChunk.droppingLeadingDigitalSilence() else { return nil }
            let deadline = ContinuousClock.now.advanced(by:.seconds(90))
            var enhancedFailure = false
            var enhancedDecision: LocalSpeechLanguageDecision?
            var enhancedEnglish: LocalMLXSpeechResult?
            if language == .englishHindi, let languageDetector, languageDetector.supportsTranscription {
                do {
                    let result = try await languageDetector.transcribe(chunk.samples)
                    try Task.checkCancellation(); guard !flag.isCancelled, ContinuousClock.now < deadline else { throw LocalSpeechChunkError.overflow }
                    enhancedDecision = result.decision
                    // Local comparisons favor Core ML for English names and
                    // its guarded Hindi comparison in English-dominant windows.
                    // MLX recovers Hindi-dominant windows missed by Core ML.
                    // Choose a complete window; never splice model words.
                    if result.decision.language == "hi" {
                        let projection = try LocalSpeechResultProjection.capturedText(words:result.words,chunk:chunk)
                        languageDiagnostic?(result.decision.language); backendDiagnostic?("mlx")
                        diagnostic?(result.words.map(\.text).joined())
                        let offset = chunk.start-sourceChunk.start
                        alignmentDiagnostic?(result.words.map { .init(text:$0.text,start:$0.start+offset,end:$0.end+offset,probability:$0.probability) })
                        if result.decision.uncertain { await onWarning?("The local English/Hindi language choice was uncertain. Review this speech window against the audio.") }
                        if projection.omitted > 0 { await onWarning?("The local speech model produced words outside the captured audio. They were omitted; review transcript gaps.") }
                        guard let text = projection.text else { return nil }
                        return .init(text:text.text,start:text.start,end:text.end,uncertain:text.uncertain || result.decision.uncertain)
                    }
                    enhancedEnglish = result
                } catch {
                    try Task.checkCancellation(); guard !flag.isCancelled else { throw CancellationError() }
                    enhancedFailure = true
                    await onWarning?("Enhanced local bilingual transcription was unavailable for this window. Core ML was used instead; review recognition and Hindi coverage. No cloud fallback was used.")
                }
            }
            func decode(code: String?, detect: Bool) async throws -> (raw: String, words: [LocalSpeechWord], capturedWords: [LocalSpeechWord], text: LocalSpeechText?, omitted: Int) {
                guard ContinuousClock.now < deadline else { throw LocalSpeechChunkError.overflow }
                let options = DecodingOptions(verbose:false,task:.transcribe,language:code,temperature:0,temperatureFallbackCount:1,sampleLength:448,detectLanguage:detect,skipSpecialTokens:true,withoutTimestamps:false,wordTimestamps:true,concurrentWorkerCount:1)
                let results = try await engine.transcribe(audioArray:chunk.samples,decodeOptions:options,callback:{ _ in !flag.isCancelled && ContinuousClock.now < deadline })
                try Task.checkCancellation()
                guard !flag.isCancelled else { throw CancellationError() }
                guard ContinuousClock.now < deadline else { throw LocalSpeechChunkError.overflow }
                let words = results.flatMap(\.segments).flatMap { $0.words ?? [] }.map { LocalSpeechWord(text:$0.word,start:Double($0.start),end:Double($0.end),probability:$0.probability) }
                if words.isEmpty && results.contains(where:{ !$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }) { throw LocalSpeechChunkError.invalidResult }
                let projection = try LocalSpeechResultProjection.capturedText(words:words,chunk:chunk)
                let duration = chunk.end-chunk.start
                let captured = words.filter { $0.start < duration && $0.end <= duration+0.5 }
                return (results.map(\.text).joined(separator:" "), words, captured, projection.text, projection.omitted)
            }
            // Detect with fresh decoder inputs, independently of any previous
            // decoding hint, then transcribe with that explicit result. Keep one local engine;
            // do not infer language from transcript script or a saved preference.
            let code: String
            var languageUncertain = enhancedFailure
            if let explicit = language.code { code = explicit }
            else {
                var independent = enhancedDecision
                if let languageDetector, independent == nil, !enhancedFailure {
                    do { independent = try await languageDetector.detect(chunk.samples) }
                    catch {
                        try Task.checkCancellation()
                        await onWarning?("The local bilingual language detector was unavailable. Built-in language detection was used; review Hindi coverage before using these notes.")
                        languageUncertain = true
                    }
                }
                if let independent {
                    code = independent.language; languageUncertain = languageUncertain || independent.uncertain
                    if independent.uncertain { await onWarning?("The local English/Hindi language choice was uncertain. Review this speech window against the audio.") }
                } else { code = try await engine.detectLangauge(audioArray: chunk.samples).language }
                try Task.checkCancellation(); guard !flag.isCancelled, ContinuousClock.now < deadline else { throw LocalSpeechChunkError.overflow }
            }
            languageDiagnostic?(code)
            var selected = try await decode(code: code, detect: false)
            if language == .englishHindi, let automatic = selected.text, LocalMixedSpeechSelection.needsHindiCheck(automatic.text) {
                do {
                    let hindi = try await decode(code: "hi", detect: false)
                    if let text = hindi.text, LocalMixedSpeechSelection.preferTimedHindi(automatic: selected.capturedWords, hindi: hindi.capturedWords, duration: Double(chunk.samples.count)/16_000, omitted: hindi.omitted) {
                        selected = hindi
                        selected.text = .init(text: text.text, start: text.start, end: text.end, uncertain: true)
                        await onWarning?("English + Hindi compared two local language hypotheses and selected mixed-language wording. Review it carefully; language detection and approximate alignment do not prove what was spoken.")
                    }
                } catch {
                    try Task.checkCancellation(); guard !flag.isCancelled else { throw CancellationError() }
                    await onWarning?("The extra local Hindi check could not finish. The automatic transcript was retained; mixed-language coverage may be incomplete.")
                }
            }
            try Task.checkCancellation(); guard !flag.isCancelled else { throw CancellationError() }
            if selected.text == nil, let enhancedEnglish {
                let projection = try LocalSpeechResultProjection.capturedText(words:enhancedEnglish.words,chunk:chunk)
                if let text = projection.text {
                    backendDiagnostic?("mlx")
                    diagnostic?(enhancedEnglish.words.map(\.text).joined())
                    let offset = chunk.start-sourceChunk.start
                    alignmentDiagnostic?(enhancedEnglish.words.map { .init(text:$0.text,start:$0.start+offset,end:$0.end+offset,probability:$0.probability) })
                    await onWarning?("Core ML retained no text for a speech window. The local MLX result was retained instead; review it against the audio.")
                    if projection.omitted > 0 { await onWarning?("The local speech model produced words outside the captured audio. They were omitted; review transcript gaps.") }
                    return .init(text:text.text,start:text.start,end:text.end,uncertain:true)
                }
            }
            backendDiagnostic?("coreml")
            // Synthetic-check observers only; production has no file/log sink.
            diagnostic?(selected.raw)
            let offset = chunk.start-sourceChunk.start
            alignmentDiagnostic?(selected.words.map { .init(text: $0.text, start: $0.start+offset, end: $0.end+offset, probability: $0.probability) })
            if selected.omitted > 0 { await onWarning?("The speech model produced words outside the captured audio. They were omitted; review recognition and transcript gaps.") }
            if languageUncertain, let text = selected.text { selected.text = .init(text:text.text,start:text.start,end:text.end,uncertain:true) }
            return selected.text
        } onCancel: { flag.cancel(); Task { await self.cancelWaiting(id) } }
    }
    func unload() async {
        // Capture owns this session and calls only after both source workers end.
        await engine.unloadModels()
    }
}
