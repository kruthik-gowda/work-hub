import Foundation

public enum WorkHubDisplayFormatting {
    /// Formats counts with stable three-digit grouping independent of the
    /// machine's regional grouping convention.
    public static func count(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
