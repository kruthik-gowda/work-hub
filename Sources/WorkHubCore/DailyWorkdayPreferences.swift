import Foundation

/// Local-only timing for the Today panel's end-of-day wrap-up.
public struct DailyWorkdayPreferences: Equatable, Sendable {
    public static let key = "dailyWorkdayWrapUpHour"
    public static let availableHours = Array(12...23)
    public static let defaultWrapUpHour = 16

    public let wrapUpHour: Int

    public init(wrapUpHour: Int = Self.defaultWrapUpHour) {
        self.wrapUpHour = Self.availableHours.contains(wrapUpHour) ? wrapUpHour : Self.defaultWrapUpHour
    }

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        Self(wrapUpHour: defaults.object(forKey: key) as? Int ?? defaultWrapUpHour)
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(wrapUpHour, forKey: Self.key)
    }

    public func isWrapUp(at date: Date = .now, calendar: Calendar = .current) -> Bool {
        calendar.component(.hour, from: date) >= wrapUpHour
    }
}
