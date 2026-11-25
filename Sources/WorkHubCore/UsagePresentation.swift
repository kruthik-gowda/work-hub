import Foundation

public enum UsagePresentation {
    public static func hasMeasuredPiUsage(_ usage: PiUsageSummary) -> Bool {
        switch usage.availability { case .available: true; case .partial: usage.modelCount > 0; default: false }
    }
    public static func piCoverage(_ usage: PiUsageSummary) -> String {
        switch usage.availability {
        case .unavailable: "Local Pi metadata is unavailable. Usage cannot be measured."
        case .noSessionFiles: "No Pi session files found. Usage is unavailable, not zero."
        case .noUsageInPeriod: "No supported usage records in the inspected period. This does not establish zero account usage."
        case .available: "Measured from local Pi usage metadata only. Provider account totals are separate."
        case .partial(let files): "Partial local read · \(files) incomplete or unreadable files. Recorded totals may be incomplete."
        }
    }
    public struct Allowance: Equatable, Sendable {
        public enum State: Sendable { case reported, stale, expired }
        public let state: State
        public let usedPercent: Double
        public let remainingPercent: Double?
        public let label: String
    }
    public static func allowance(_ window: AIUsageSnapshot.Window, snapshot: AIUsageSnapshot, now: Date = .now) -> Allowance {
        if let reset = window.resetsAt, reset <= now { return Allowance(state: .expired, usedPercent: window.usedPercent, remainingPercent: nil, label: "Window expired · remaining allowance unavailable until refreshed") }
        if snapshot.isStale(now: now) || snapshot.recordedAt > now.addingTimeInterval(60) { return Allowance(state: .stale, usedPercent: window.usedPercent, remainingPercent: nil, label: "Stale record · current remaining allowance unavailable") }
        return Allowance(state: .reported, usedPercent: window.usedPercent, remainingPercent: window.remainingPercent, label: "Provider-reported remaining allowance")
    }
}
