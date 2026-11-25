import Foundation

public struct FollowUpCommitment: Equatable, Sendable {
    public let itemID: String
    public let date: Date
    public let version: String
    public init(itemID: String, date: Date, reason: String) {
        self.itemID = itemID; self.date = date
        // Notification state stores only a digest, never the item or reason.
        version = LocalSourceAlertDeduplicator.digest(itemID+"|"+String(date.timeIntervalSince1970)+"|"+reason)
    }
}

public enum FollowUpPolicy {
    public static let prefix = "workhub-followup-"
    public static func isHandled(_ commitment: FollowUpCommitment, tasks: [DailyTask]) -> Bool {
        tasks.contains { $0.sourceKey == "followup:"+commitment.version && $0.state != .open }
    }
    /// Follow-up dates in the context editor are date-only. Deliver at 09:00
    /// local time, or the next non-quiet time when that date is already due.
    public static func deliveryDate(for date: Date, now: Date, quiet: LocalSourceAlertPreferences, calendar: Calendar = .current) -> Date {
        let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date
        return outsideQuietHours(max(morning, now.addingTimeInterval(5)), quiet: quiet, calendar: calendar)
    }
    public static func outsideQuietHours(_ date: Date, quiet: LocalSourceAlertPreferences, calendar: Calendar = .current) -> Date {
        guard quiet.isQuiet(at: date, calendar: calendar) else { return date }
        var components = DateComponents()
        components.hour = quiet.quietEndMinute / 60
        components.minute = quiet.quietEndMinute % 60
        components.second = 0
        return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime, repeatedTimePolicy: .first) ?? date
    }
    public static func due(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> Bool {
        calendar.startOfDay(for: date) <= calendar.startOfDay(for: now)
    }
}
