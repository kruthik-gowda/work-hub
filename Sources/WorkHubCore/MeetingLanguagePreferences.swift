import Foundation

/// Output language is independent of the speech recognizer's language hint.
public enum MeetingSummaryLanguage: String, CaseIterable, Sendable {
    case english, asSpoken
    public var label: String { self == .english ? "English" : "As spoken" }
    public var instruction: String {
        self == .english
            ? "Write the summary and task titles/details in English only, translating the meaning of Hindi where necessary. Preserve negation, time references and uncertain ownership. Keep evidence quotes verbatim in their original language; never translate or rewrite evidence."
            : "Use the languages of the supplied notes for generated wording. Keep evidence quotes verbatim in their original language."
    }
    public func validateGeneratedText(_ text: String) throws {
        // Conservative script guard, not a general English or truth detector.
        if self == .english, text.unicodeScalars.contains(where: { (0x0900...0x097F).contains($0.value) }) {
            throw MeetingActionReview.ReviewError.outputLanguage
        }
    }
    public func checked(_ report: MeetingActionReview.Report) throws -> MeetingActionReview.Report {
        try validateGeneratedText(report.summary)
        for action in report.actions { try validateGeneratedText(action.title); try validateGeneratedText(action.detail) }
        return report // exact original-language evidence is intentionally retained
    }
}

public enum MeetingTranscriptDisplay {
    /// Display only. Never use this text to replace the transcript or evidence.
    public static func romanized(_ text: String, enabled: Bool) -> String {
        guard enabled else { return text }
        return text.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? text
    }
}
