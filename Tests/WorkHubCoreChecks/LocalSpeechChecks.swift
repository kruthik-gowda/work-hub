import Foundation
import WorkHubCore

enum LocalSpeechCoreChecks {
    static func mlxSpeechResult() throws {
        let word: [String:Any] = ["text":" Review कल", "start":1.0,"end":2.0,"probability":0.9]
        func encoded(_ words: [[String:Any]], extra: Bool = false) throws -> Data {
            var row: [String:Any] = ["language":"hi","confidence":0.8,"hi":0.8,"en":0.1,"words":words]
            if extra { row["tool_calls"] = [] }
            return try JSONSerialization.data(withJSONObject:row)
        }
        let good = try LocalMLXSpeechResult(data:encoded([word]))
        try expect(good.words.count == 1 && good.words[0].text == " Review कल" && good.decision.language == "hi", "Local speech reply lost bilingual text or timing")
        try expect(try LocalMLXSpeechResult(data:encoded([])).words.isEmpty,"Silence manufactured words")
        for (key,value) in [("start", -1.0 as Any),("end",31.0 as Any),("start",true as Any),("probability",1.1 as Any),("text","bad\u{0000}" as Any),("text",String(repeating:"x",count:2001) as Any)] {
            var bad = word; bad[key] = value
            try rejects { _ = try LocalMLXSpeechResult(data:encoded([bad])) }
        }
        var reversed = word; reversed["end"] = 0.5
        try rejects { _ = try LocalMLXSpeechResult(data:encoded([reversed])) }
        var earlier = word; earlier["start"] = 0
        try rejects { _ = try LocalMLXSpeechResult(data:encoded([word,earlier])) }
        var authority = word; authority["action"] = "create_task"
        try rejects { _ = try LocalMLXSpeechResult(data:encoded([authority])) }
        try rejects { _ = try LocalMLXSpeechResult(data:encoded([word],extra:true)) }
        try rejects { _ = try LocalMLXSpeechResult(data:encoded(Array(repeating:word,count:2001))) }
        var long = word; long["text"] = String(repeating:"x",count:2000)
        try rejects { _ = try LocalMLXSpeechResult(data:encoded(Array(repeating:long,count:9))) }
        try rejects { _ = try LocalMLXSpeechResult(data:Data(repeating:32,count:128001)) }
        try rejects { _ = try LocalMLXSpeechResult(data:Data(#"{"language":"en","confidence":0.9,"en":0.9,"hi":0.05,"words":[{"text":"x","start":1e999,"end":2,"probability":0.9}]}"#.utf8)) }
        let padding = try LocalMLXSpeechResult(data:encoded([["text":" tail","start":29.0,"end":30.4,"probability":0.9]]))
        var stream = LocalSpeechChunker(); _ = try stream.append(Array(repeating:0.01,count:160000))
        let short = stream.finish()!
        try expect(try LocalSpeechResultProjection.capturedText(words:padding.words,chunk:short).omitted == 1,"Worker timing bypassed actual audio bounds")
    }
    static func languageDecision() throws {
        let hi = try LocalSpeechLanguageDecision(data:Data(#"{"language":"hi","confidence":0.75,"hi":0.75,"en":0.2}"#.utf8))
        try expect(hi.language == "hi" && !hi.uncertain,"Independent local language decision lost its code or confidence")
        let en = try LocalSpeechLanguageDecision(data:Data(#"{"language":"en","confidence":0.55,"hi":0.3,"en":0.55}"#.utf8))
        try expect(en.uncertain,"Weak language choice was presented as certain")
        for value in [#"{"language":"hi","confidence":true,"hi":1,"en":0}"#, #"{"language":"hi","confidence":0.75,"hi":0.5,"en":0.2}"#, #"{"language":"hi","confidence":0.75,"hi":0.75,"en":0.4}"#, #"{"language":"unknown","confidence":0.75,"hi":0.75,"en":0.2}"#, #"{"language":"hi","confidence":0.75,"hi":0.75,"en":0.2,"tool_calls":[]}"#] {
            try rejects { _ = try LocalSpeechLanguageDecision(data:Data(value.utf8)) }
        }
        try rejects { _ = try LocalSpeechLanguageDecision(data:Data(repeating:32,count:4097)) }
    }
    struct Failure: Error { let reason: String }
    static func expect(_ value: Bool, _ reason: String) throws { if !value { throw Failure(reason:reason) } }
    static func rejects(_ body: () throws -> Void) throws {
        do { try body() } catch { return }; throw Failure(reason:"Invalid local speech input was accepted")
    }
    static let tenSeconds = [Float](repeating:0.01,count:160_000)
    static func chunk() throws -> LocalSpeechChunk {
        var value = LocalSpeechChunker(); _ = try value.append(tenSeconds); _ = try value.append(tenSeconds)
        return try value.append(tenSeconds)[0]
    }
    static func chunks() throws {
        var value = LocalSpeechChunker()
        try expect(try value.append(tenSeconds).isEmpty,"Premature window")
        _ = try value.append(tenSeconds)
        let first = try value.append(tenSeconds)[0]
        try expect(first.start == 0 && first.ownedStart == 0 && first.end == 30 && first.samples.count == 480_000 && !first.final,"First window")
        try expect(value.bufferedFrames == 32_000,"Overlap was not bounded")
        _ = try value.append([Float](repeating:0.01,count:16_000))
        let tail = value.finish()!
        try expect(tail.start == 28 && tail.ownedStart == 30 && tail.end == 31 && tail.final && value.bufferedFrames == 0 && value.finish() == nil,"Final tail ownership or cleanup")
        var exact = LocalSpeechChunker()
        for _ in 0..<3 { _ = try exact.append(tenSeconds) }
        try expect(exact.finish() == nil,"Overlap-only tail would replay words")
    }
    static func audioBounds() throws {
        for samples in [[], [Float.nan], [Float.infinity], [Float(3)], [Float](repeating:0,count:160_001)] {
            try rejects { var value = LocalSpeechChunker(); _ = try value.append(samples) }
        }
        var value = LocalSpeechChunker(); _ = value.finish()
        try rejects { _ = try value.append([0]) }
    }
    static func leadingDigitalSilence() throws {
        var stream = LocalSpeechChunker()
        _ = try stream.append(Array(repeating: 0, count: 160_000))
        _ = try stream.append(Array(repeating: 0, count: 160_000))
        let original = try stream.append(Array(repeating: 0, count: 48_000)+Array(repeating: 0.01, count: 112_000))[0]
        let active = original.droppingLeadingDigitalSilence()!
        try expect(active.start == 23 && active.end == 30 && active.ownedStart == 23 && active.samples == Array(original.samples.suffix(112_000)), "Digital lead-in trim changed real samples, time or ownership")
        let projected = try LocalSpeechResultProjection.text(words: [.init(text:"Preserved",start:0,end:1,probability:1)],chunk: active)
        try expect(projected?.start == 23 && projected?.end == 24, "Trimmed speech lost absolute meeting time")
        var quiet = LocalSpeechChunker()
        for _ in 0..<2 { _ = try quiet.append(Array(repeating: Float.leastNonzeroMagnitude, count: 160_000)) }
        let audible = try quiet.append(Array(repeating: Float.leastNonzeroMagnitude, count: 160_000))[0]
        try expect(audible.droppingLeadingDigitalSilence()?.samples == audible.samples && audible.droppingLeadingDigitalSilence()?.start == 0, "Quiet nonzero speech was treated as silence")
        var silent = LocalSpeechChunker()
        for _ in 0..<2 { _ = try silent.append(Array(repeating: 0, count: 160_000)) }
        let empty = try silent.append(Array(repeating: 0, count: 160_000))[0]
        try expect(empty.droppingLeadingDigitalSilence() == nil, "Digital silence reached the decoder")
    }
    static func projection() throws {
        let first = try chunk()
        let words: [LocalSpeechWord] = [.init(text:" Fix",start:1,end:2,probability:0.9),.init(text:" यह",start:2,end:3,probability:0.4),.init(text:" pipeline",start:3,end:4,probability:0.9)]
        let result = try LocalSpeechResultProjection.text(words:words,chunk:first)!
        try expect(result.text == "Fix यह pipeline" && result.start == 1 && result.end == 4 && result.uncertain,"Mixed text or uncertainty changed")
        var stream = LocalSpeechChunker(); for _ in 0..<3 { _ = try stream.append(tenSeconds) }; _ = try stream.append(tenSeconds)
        let tail = stream.finish()!
        let dedup = try LocalSpeechResultProjection.text(words:[.init(text:" previous",start:0,end:1,probability:1),.init(text:" नया",start:2,end:3,probability:1)],chunk:tail)
        try expect(dedup?.text == "नया" && dedup?.start == 30,"Overlap words were replayed")
        try expect(try LocalSpeechResultProjection.text(words:[],chunk:first) == nil,"Silence manufactured text")
    }
    static func resultBounds() throws {
        let first = try chunk()
        let bad: [[LocalSpeechWord]] = [
            [.init(text:"x",start:-1,end:1,probability:1)], [.init(text:"x",start:1,end:31,probability:1)],
            [.init(text:"x",start:2,end:1,probability:1)], [.init(text:"x",start:0,end:1,probability:.nan)],
            [.init(text:"x",start:.infinity,end:.infinity,probability:1)], [.init(text:"x",start:0,end:1,probability:2)],
            [.init(text:"x\u{0000}",start:0,end:1,probability:1)], [.init(text:String(repeating:"x",count:2001),start:0,end:1,probability:1)],
            [.init(text:"x",start:2,end:3,probability:1),.init(text:"y",start:1,end:2,probability:1)],
            Array(repeating:.init(text:"word",start:0,end:1,probability:1),count:2001),
            Array(repeating:.init(text:String(repeating:"x",count:2000),start:0,end:1,probability:1),count:9)
        ]
        for words in bad { try rejects { _ = try LocalSpeechResultProjection.text(words:words,chunk:first) } }
    }
    static func paddedResults() throws {
        let input = try chunk()
        let value = try LocalSpeechResultProjection.capturedText(words: [.init(text: " Verified", start: 1, end: 2, probability: 1), .init(text: " hallucinated", start: 44, end: 45, probability: 1)], chunk: input)
        try expect(value.text?.text == "Verified" && value.text?.uncertain == true && value.omitted == 1, "Off-audio words erased real speech or were retained silently")
        let omitted = try LocalSpeechResultProjection.capturedText(words: [.init(text: " invented", start: 31, end: 32, probability: 1)], chunk: input)
        try expect(omitted.text == nil && omitted.omitted == 1, "Padding manufactured captured speech")
        let boundary = try LocalSpeechResultProjection.capturedText(words: [.init(text: " Keep", start: 1, end: 2, probability: 1), .init(text: " straddles", start: 29, end: 45, probability: 1)], chunk: input)
        try expect(boundary.text?.text == "Keep" && boundary.text?.uncertain == true && boundary.omitted == 1, "An out-of-range boundary word erased valid neighbors or was accepted")
        try rejects { _ = try LocalSpeechResultProjection.capturedText(words: [.init(text: " invalid", start: .nan, end: 45, probability: 1)], chunk: input) }
    }
    static func inputHealth() throws {
        let now = Date(), samples = [Float](repeating: 0.01, count: 16_000)
        var health = LocalSpeechInputHealth()
        try expect(health.description(now: now, live: true).contains("No audio received"), "Missing buffers became silent audio or recognized speech")
        health.receive(samples, at: now)
        try expect(health.frames == 16_000 && health.seconds == 1 && abs((health.decibels ?? 0)+40) < 0.1, "Input level/duration changed audio or time units")
        try expect(health.description(now: now.addingTimeInterval(6), live: true).contains("not delivered") && !health.description(now: now.addingTimeInterval(6), live: false).contains("not delivered"), "A stopped snapshot was treated as an input stall")
        health.receive([Float](repeating: 0, count: 16_000), at: now)
        health.rejectedWindow()
        try expect(health.frames == 32_000 && health.description(now: now, live: false).contains("digital silence") && health.rejectedWindows == 1, "Silence and rejected recognition were hidden")
        let before = health; health.receive([.nan], at: now); health.receive([3], at: now)
        try expect(health == before, "Invalid samples entered diagnostic counters")
    }
    static func languagePreferences() throws {
        try expect(LocalWhisperLanguage.englishHindi.code == nil && LocalWhisperLanguage.english.code == "en", "Mixed speech/output labels changed the recognizer code")
        let english = "Please review the deployment. Do not merge today."
        try expect(LocalMixedSpeechSelection.needsHindiCheck(english), "English-dominant speech cannot compare a bounded mixed hypothesis")
        try expect(!LocalMixedSpeechSelection.needsHindiCheck(english+" कल काम पूरा करेंगे"), "Already mixed automatic output triggered redundant inference")
        func word(_ text: String, _ start: Double, _ end: Double) -> LocalSpeechWord { .init(text: text, start: start, end: end, probability: 0.9) }
        let automaticWords = [word(" Please",0,0.5),word(" do",0.5,1),word(" not",1,1.5),word(" merge",1.5,2),word(" today",2,2.5),word(" We",3,3.5),word(" will",3.5,4),word(" finish",4,4.5),word(" tomorrow",4.5,5)]
        let mixedWords = Array(automaticWords.prefix(5))+[word(" कल",3,3.5),word(" काम",3.5,4),word(" पूरा",4,4.5),word(" करेंगे",4.5,5)]
        try expect(LocalMixedSpeechSelection.preferTimedHindi(automatic: automaticWords,hindi: mixedWords,duration: 6,omitted: 0), "Automatic English rendering of the Hindi interval prevented bounded mixed selection")
        let droppedPassage = [word(" Please",0,0.5),word(" do",0.5,1),word(" not",1,1.5),word(" merge",1.5,2),word(" today",2,2.5)]
        let recoveredPassage = [word(" Please",0,0.5),word(" कल",0.5,1),word(" काम",1,1.5),word(" करेंगे",1.5,2),word(" do",3,3.5),word(" not",3.5,4),word(" merge",4,4.5),word(" today",4.5,5)]
        try expect(LocalMixedSpeechSelection.preferTimedHindi(automatic: droppedPassage,hindi: recoveredPassage,duration: 6,omitted: 0), "Stretched automatic timing rejected an alternate preserving every English word and adding the missing Hindi passage")
        try expect(LocalMixedSpeechSelection.preferTimedHindi(automatic: droppedPassage,hindi: recoveredPassage,duration: 6,omitted: 3), "Already omitted padding discarded validated mixed wording despite complete English preservation")
        try expect(!LocalMixedSpeechSelection.preferTimedHindi(automatic: droppedPassage,hindi: recoveredPassage,duration: 6,omitted: -1), "Invalid omission metadata enabled mixed selection")
        try expect(!LocalMixedSpeechSelection.preferTimedHindi(automatic: droppedPassage,hindi: recoveredPassage.filter { $0.text != " not" },duration: 6,omitted: 0), "Complete-English recovery allowed omitted negation")
        try expect(!LocalMixedSpeechSelection.preferTimedHindi(automatic: automaticWords,hindi: mixedWords.filter { $0.text != " not" },duration: 6,omitted: 0), "Alternate hypothesis dropped English negation outside its Hindi interval")
        try expect(LocalMixedSpeechSelection.preferTimedHindi(automatic: automaticWords,hindi: mixedWords,duration: 6,omitted: 1), "Validated captured words were rejected because unrelated padding was already omitted")
        try expect(!LocalMixedSpeechSelection.preferTimedHindi(automatic: automaticWords,hindi: mixedWords+[word(" invented",7,8)],duration: 6,omitted: 1), "Off-audio words entered mixed selection instead of being omitted before validation")
        try expect(!LocalMixedSpeechSelection.preferTimedHindi(automatic: automaticWords,hindi: Array(mixedWords.dropFirst(5)),duration: 6,omitted: 0), "Hindi-script-only output replaced English speech")
        let weakMixed = mixedWords.map { LocalSpeechWord(text: $0.text, start: $0.start, end: $0.end, probability: 0.5) }
        try expect(!LocalMixedSpeechSelection.preferTimedHindi(automatic: automaticWords,hindi: weakMixed,duration: 6,omitted: 0), "Low-confidence alternate language output was selected")
        let original = "मैं कल report submit करूंगा."
        let display = MeetingTranscriptDisplay.romanized(original, enabled: true)
        try expect(!display.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) } && display.contains("report submit") && MeetingTranscriptDisplay.romanized(original, enabled: false) == original, "Romanized view rewrote source text or hid English words")
        let row = [["title":"Submit the report","detail":"The speaker proposes submitting it tomorrow; verify the context.","evidence":original,"priority":"normal"]]
        let draft = try MeetingActionReview.parse(String(decoding: JSONSerialization.data(withJSONObject: row), as: UTF8.self), text: original)[0]
        let report = MeetingActionReview.Report(summary: "The report is proposed for tomorrow.", actions: [draft])
        try expect(try MeetingSummaryLanguage.english.checked(report).actions.first?.evidence == original, "English output translated the exact evidence")
        try rejects { _ = try MeetingSummaryLanguage.english.checked(.init(summary: "कल रिपोर्ट", actions: [])) }
        _ = try MeetingSummaryLanguage.asSpoken.checked(.init(summary: "कल रिपोर्ट", actions: []))
        try expect(try MeetingActionReview.prompt(text: original).contains(MeetingSummaryLanguage.english.instruction), "Section prompt omitted the English output preference")
    }
    static func longTransport() throws {
        var stream = LocalSpeechChunker(), windows = 0, end: Int64 = 0
        for _ in 0..<1140 {
            for chunk in try stream.append(tenSeconds) {
                try expect(chunk.ownedStartFrame == end && chunk.samples.count == 480_000,"A window skipped or repeated owned audio")
                end = chunk.endFrame; windows += 1
            }
            try expect(stream.bufferedFrames < LocalSpeechChunker.windowFrames,"Audio grew with meeting length")
        }
        let tail = stream.finish()!
        try expect(windows == 407 && tail.ownedStartFrame == end && tail.end == 11400 && stream.bufferedFrames == 0,"Three-hour-ten-minute transport coverage")
        // Synthetic PCM verifies bounded transport, not speech accuracy or a real soak.
    }
    static func withAssets(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("workhub-speech-check-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        defer { try? FileManager.default.removeItem(at:root) }
        for name in ["MelSpectrogram","AudioEncoder","TextDecoder"] {
            let folder = root.appendingPathComponent(name+".mlmodelc")
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            try Data([1]).write(to:folder.appendingPathComponent("fixture.bin"))
        }
        for name in ["tokenizer.json","tokenizer_config.json"] { try Data("{}".utf8).write(to:root.appendingPathComponent(name)) }
        try body(root)
    }
    static func assets() throws {
        try rejects { _ = try LocalWhisperAssets(folder:URL(string:"https://example.com/model")!) }
        try withAssets { root in
            try expect(try LocalWhisperAssets(folder:root).folder == root.resolvingSymlinksInPath(),"Selected directory changed")
            try FileManager.default.removeItem(at:root.appendingPathComponent("tokenizer.json"))
            try rejects { _ = try LocalWhisperAssets(folder:root) }
        }
    }
    static func assetEscapes() throws {
        for file in ["AudioEncoder.mlmodelc/escape","tokenizer.json","config.json","chat_template.json"] {
            try withAssets { root in
                let target = root.appendingPathComponent(file)
                try? FileManager.default.removeItem(at:target)
                try FileManager.default.createSymbolicLink(at:target,withDestinationURL:root.deletingLastPathComponent())
                try rejects { _ = try LocalWhisperAssets(folder:root) }
            }
        }
        try withAssets { root in
            try FileManager.default.createDirectory(at:root.appendingPathComponent("config.json"),withIntermediateDirectories:true)
            try rejects { _ = try LocalWhisperAssets(folder:root) }
        }
    }
}
