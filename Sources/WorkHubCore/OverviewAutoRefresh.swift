import Foundation

public enum OverviewAutoRefreshPolicy {
    public static let interval = TimeInterval(OverviewAutoRefreshPreferences.defaultIntervalMinutes) * 60

    public static func interval(minutes: Int) -> TimeInterval {
        OverviewAutoRefreshPreferences(intervalMinutes: minutes).interval
    }

    public static func shouldRefresh(
        isEnabled: Bool,
        windowVisible: Bool,
        hasConnectedSources: Bool,
        backgroundEnabled: Bool = false
    ) -> Bool {
        isEnabled && (windowVisible || backgroundEnabled) && hasConnectedSources
    }
}
