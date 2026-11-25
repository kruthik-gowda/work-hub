import Foundation

/// Retention applies only when the user explicitly runs local cleanup.
public struct DailyTaskRetentionPreferences: Equatable, Sendable {
    public static let key = "dailyTaskResolvedRetentionDays"
    public static let availableDays = [30, 90, 180]

    /// `nil` means keep resolved tasks indefinitely.
    public let days: Int?

    public init(days: Int?) {
        self.days = days.flatMap { Self.availableDays.contains($0) ? $0 : nil }
    }

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        Self(days: defaults.object(forKey: key) as? Int)
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let days { defaults.set(days, forKey: Self.key) }
        else { defaults.removeObject(forKey: Self.key) }
    }

    public func cutoff(from date: Date = .now, calendar: Calendar = .current) -> Date? {
        guard let days else { return nil }
        return calendar.date(byAdding: .day, value: -days, to: date)
    }
}
