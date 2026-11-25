import Foundation

public enum AssistantContextBudget {
    public struct Result: Sendable { public let text: String; public let isPartial: Bool }
    /// Balance the selected sources before inference instead of rejecting a
    /// multi-source day or letting the first source consume the whole budget.
    public static func balance(_ parts: [String], maximumBytes: Int = LocalWorkAssistantChat.maximumContextBytes) -> Result {
        guard !parts.isEmpty, maximumBytes > 0 else { return .init(text: "", isPartial: !parts.isEmpty) }
        guard max(0, parts.count - 1) * 2 <= maximumBytes else { return .init(text: "", isPartial: true) }
        let total = parts.joined(separator: "\n\n")
        if total.utf8.count <= maximumBytes { return .init(text: total, isPartial: false) }
        let suffix = "\nPARTIAL: remaining rows omitted from this local preview."
        let perSource = max(0, (maximumBytes - max(0, parts.count - 1) * 2) / parts.count)
        let allowance = max(0, perSource - suffix.utf8.count)
        let bounded = parts.map { part -> String in
            if part.utf8.count <= perSource { return part }
            var result = ""
            for line in part.components(separatedBy: "\n") {
                let candidate = result.isEmpty ? line : result+"\n"+line
                guard candidate.utf8.count <= allowance else { break }
                result = candidate
            }
            return result + (perSource >= suffix.utf8.count ? suffix : "")
        }
        return .init(text: bounded.joined(separator: "\n\n"), isPartial: true)
    }
}
