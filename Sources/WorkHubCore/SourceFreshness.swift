import Foundation

public enum SourceFreshness {
    public static func needsRefresh(lastSuccess: Date?, now: Date = .now, staleAfter: TimeInterval) -> Bool {
        lastSuccess == nil || isStale(lastSuccess: lastSuccess, now: now, staleAfter: staleAfter)
    }

    public static func isStale(lastSuccess: Date?, now: Date = .now, staleAfter: TimeInterval) -> Bool {
        guard let lastSuccess else { return false }
        // A clock adjustment can put a persisted check in the future. Do not
        // present it as fresh indefinitely or suppress the next refresh.
        return lastSuccess > now || now.timeIntervalSince(lastSuccess) >= max(0, staleAfter)
    }
}
