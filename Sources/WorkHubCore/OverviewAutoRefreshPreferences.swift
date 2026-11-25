import Foundation

public struct OverviewAutoRefreshPreferences: Equatable, Sendable {
    public static let intervalMinutesKey = "overviewAutoRefreshIntervalMinutes"
    public static let enabledKey = "overviewAutoRefreshEnabled"
    public static let availableIntervalMinutes = [5, 15, 30]
    public static let defaultIntervalMinutes = 15
    public static let defaultEnabled = true

    public let intervalMinutes: Int

    public init(intervalMinutes: Int = Self.defaultIntervalMinutes) {
        self.intervalMinutes = Self.availableIntervalMinutes.contains(intervalMinutes)
            ? intervalMinutes
            : Self.defaultIntervalMinutes
    }

    public var interval: TimeInterval { TimeInterval(intervalMinutes * 60) }

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        Self(intervalMinutes: defaults.object(forKey: intervalMinutesKey) as? Int ?? defaultIntervalMinutes)
    }

    public static func isEnabled(from defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? defaultEnabled
    }

    public static func setEnabled(_ isEnabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(isEnabled, forKey: enabledKey)
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(intervalMinutes, forKey: Self.intervalMinutesKey)
    }
}
