import Foundation
import CoreFoundation

public struct LocalSpeechLanguageDecision: Sendable, Equatable {
    public let language: String
    public let confidence: Double
    public var uncertain: Bool { confidence < 0.7 }
    public init(data: Data) throws {
        func numeric(_ value: Any?) -> Double? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }; return number.doubleValue
        }
        guard data.count <= 4096, let row = try JSONSerialization.jsonObject(with: data) as? [String:Any], Set(row.keys) == ["language","confidence","en","hi"],
              let language = row["language"] as? String, ["en","hi"].contains(language),
              let confidence = numeric(row["confidence"]), let en = numeric(row["en"]), let hi = numeric(row["hi"]),
              [confidence,en,hi].allSatisfy({ $0.isFinite && (0...1).contains($0) }),
              abs(confidence-(language == "en" ? en : hi)) < 0.0001,
              confidence+0.0001 >= max(en,hi), en+hi <= 1.0001 else { throw LocalModelError.invalid }
        self.language = language; self.confidence = confidence
    }
}
