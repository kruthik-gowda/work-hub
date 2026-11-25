import Foundation
import CoreFoundation

/// Bounded local-worker data, never tool calls or instructions.
public struct LocalMLXSpeechResult: Sendable {
    public let decision: LocalSpeechLanguageDecision
    public let words: [LocalSpeechWord]
    public init(data: Data) throws {
        guard data.count <= 128_000, let row = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              Set(row.keys) == ["language","confidence","en","hi","words"], let rows = row["words"] as? [[String:Any]], rows.count <= 2000 else { throw LocalModelError.invalid }
        decision = try LocalSpeechLanguageDecision(data:JSONSerialization.data(withJSONObject:row.filter { $0.key != "words" }))
        func number(_ value: Any?) -> Double? { guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }; return n.doubleValue }
        var words: [LocalSpeechWord] = [], bytes = 0, previous = -1.0
        for item in rows {
            guard Set(item.keys) == ["text","start","end","probability"], let text = item["text"] as? String,
                  text.utf8.count <= 2000, !text.unicodeScalars.contains(where:{ CharacterSet.controlCharacters.contains($0) && ![9,10,13].contains($0.value) }),
                  let start = number(item["start"]), let end = number(item["end"]), let p = number(item["probability"]),
                  start.isFinite, end.isFinite, p.isFinite, start >= 0, start >= previous, end >= start, end <= 30.5, (0...1).contains(p) else { throw LocalModelError.invalid }
            bytes += text.utf8.count; guard bytes <= 16_000 else { throw LocalModelError.invalid }
            words.append(.init(text:text,start:start,end:end,probability:Float(p))); previous = start
        }
        self.words = words
    }
}
