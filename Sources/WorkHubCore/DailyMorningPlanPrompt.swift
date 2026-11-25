import Foundation

public enum DailyMorningPlanPromptChoice: Sendable {
    case startDraft
    case notNow
    case openSetup
}

/// Local reminder to start the day's AI draft when Work Hub opens.
/// It can be disabled and records only the day, never task or source content.
public struct DailyMorningPlanPromptPreferences: Equatable, Sendable {
    public static let enabledKey = "dailyMorningPlanPromptEnabled"
    public static let lastPromptDayKey = "dailyMorningPlanPromptLastDay"
    public static let defaultEnabled = true
    public static let supportedDraftCommands: Set<String> = ["pi"]

    public let isEnabled: Bool
    public let lastPromptDay: String?

    public init(isEnabled: Bool = Self.defaultEnabled, lastPromptDay: String? = nil) {
        self.isEnabled = isEnabled
        self.lastPromptDay = lastPromptDay
    }

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        Self(
            isEnabled: defaults.object(forKey: enabledKey) as? Bool ?? defaultEnabled,
            lastPromptDay: defaults.string(forKey: lastPromptDayKey)
        )
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(isEnabled, forKey: Self.enabledKey)
        if let lastPromptDay {
            defaults.set(lastPromptDay, forKey: Self.lastPromptDayKey)
        } else {
            defaults.removeObject(forKey: Self.lastPromptDayKey)
        }
    }

    public func shouldPrompt(at date: Date = .now, calendar: Calendar = .current) -> Bool {
        guard isEnabled, calendar.component(.hour, from: date) < 11 else { return false }
        return lastPromptDay != Self.localDayKey(for: date, calendar: calendar)
    }

    public static func missingDraftRunners(detectedCommands: Set<String>) -> [String] {
        guard !supportedDraftCommands.isDisjoint(with: detectedCommands) else {
            return ["Pi CLI with local Ollama"]
        }
        return []
    }

    public func markPrompted(at date: Date = .now, calendar: Calendar = .current) -> Self {
        Self(isEnabled: isEnabled, lastPromptDay: Self.localDayKey(for: date, calendar: calendar))
    }

    /// Opening setup does not consume the daily offer; the user may return
    /// after enabling a local model and start the plan the same morning.
    public func resolving(_ choice: DailyMorningPlanPromptChoice, at date: Date = .now, calendar: Calendar = .current) -> Self {
        switch choice {
        case .openSetup: self
        case .startDraft, .notNow: markPrompted(at: date, calendar: calendar)
        }
    }

    private static func localDayKey(for date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }
}

/// Holds a morning-plan prompt that became due while the app was refreshing
/// connected sources. The due time is local and in memory; the prompt is only
/// consumed after refresh finishes and preferences are checked again.
public struct DailyMorningPlanPromptSchedule: Equatable, Sendable {
    public private(set) var pendingDate: Date?

    public init(pendingDate: Date? = nil) {
        self.pendingDate = pendingDate
    }

    public mutating func promptDateIfReady(
        at now: Date = .now,
        refreshInProgress: Bool,
        preferences: DailyMorningPlanPromptPreferences,
        calendar: Calendar = .current
    ) -> Date? {
        if let pendingDate,
           !calendar.isDate(pendingDate, inSameDayAs: now) || !preferences.shouldPrompt(at: pendingDate, calendar: calendar) {
            self.pendingDate = nil
        }

        let dueDate = pendingDate ?? (preferences.shouldPrompt(at: now, calendar: calendar) ? now : nil)
        guard let dueDate else { return nil }
        guard !refreshInProgress else {
            pendingDate = dueDate
            return nil
        }
        pendingDate = nil
        return dueDate
    }
}

/// Local reminder to review the day's recap after the configured wrap-up time.
public struct DailyWrapUpPromptPreferences: Equatable, Sendable {
    public static let enabledKey = "dailyWrapUpPromptEnabled"
    public static let lastPromptDayKey = "dailyWrapUpPromptLastDay"
    public static let defaultEnabled = true

    public let isEnabled: Bool
    public let lastPromptDay: String?

    public init(isEnabled: Bool = Self.defaultEnabled, lastPromptDay: String? = nil) {
        self.isEnabled = isEnabled
        self.lastPromptDay = lastPromptDay
    }

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        Self(
            isEnabled: defaults.object(forKey: enabledKey) as? Bool ?? defaultEnabled,
            lastPromptDay: defaults.string(forKey: lastPromptDayKey)
        )
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(isEnabled, forKey: Self.enabledKey)
        if let lastPromptDay {
            defaults.set(lastPromptDay, forKey: Self.lastPromptDayKey)
        } else {
            defaults.removeObject(forKey: Self.lastPromptDayKey)
        }
    }

    public func shouldPrompt(at date: Date = .now, afterHour: Int, calendar: Calendar = .current) -> Bool {
        guard isEnabled, calendar.component(.hour, from: date) >= min(max(afterHour, 0), 23) else { return false }
        return lastPromptDay != localDayKey(for: date, calendar: calendar)
    }

    public func markPrompted(at date: Date = .now, calendar: Calendar = .current) -> Self {
        Self(isEnabled: isEnabled, lastPromptDay: localDayKey(for: date, calendar: calendar))
    }

    private func localDayKey(for date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }
}
