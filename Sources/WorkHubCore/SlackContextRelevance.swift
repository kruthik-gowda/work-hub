import Foundation

public enum SlackContextRelevance {
    /// Names are explicit user aliases, never an inferred identity or urgency.
    public static func reasons(text: String, senderID: String?, userID: String, aliases: [String], directMessage: Bool) -> [String] {
        var result: [String] = []
        if text.contains("<@\(userID)>") { result.append("direct @mention") }
        if directMessage && senderID != nil && senderID != userID { result.append("incoming DM") }
        for alias in aliases.prefix(4) {
            let clean = alias.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (3...60).contains(clean.count) else { continue }
            let pattern = "(?<![\\p{L}\\p{N}_])"+NSRegularExpression.escapedPattern(for: clean)+"(?![\\p{L}\\p{N}_])"
            if text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil { result.append("name alias match (verify context)"); break }
        }
        return result
    }
}
