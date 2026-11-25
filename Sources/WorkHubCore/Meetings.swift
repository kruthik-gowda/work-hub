import Foundation

/// Calendar can return meetings that started before the current time. Keep a
/// bounded lookback so long-running meetings remain visible and eligible for
/// a late prompt after Work Hub or the Mac wakes.
public enum MeetingEventQueryWindow {
    public static let lookback: TimeInterval = 24 * 60 * 60

    public static func start(now: Date = .now) -> Date {
        now.addingTimeInterval(-lookback)
    }
}

public struct MeetingSummary: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let startsAt: Date
    public let endsAt: Date
    public let joinURL: URL?
    public let isAllDay: Bool

    public init(id: String, title: String, startsAt: Date, endsAt: Date, joinURL: URL?, isAllDay: Bool = false) {
        self.id = id
        self.title = Self.displayTitle(title)
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.joinURL = joinURL
        self.isAllDay = isAllDay
    }

    /// Calendar titles are local user-controlled text. Normalize them before
    /// they reach fixed-size alerts, menus, or a selected assistant context.
    public static func displayTitle(_ rawTitle: String, maximumLength: Int = 180) -> String {
        guard maximumLength > 0 else { return "Untitled meeting" }
        var normalized = ""
        var needsSpace = false
        for character in rawTitle {
            if character.unicodeScalars.allSatisfy({ CharacterSet.whitespacesAndNewlines.contains($0) }) {
                needsSpace = !normalized.isEmpty
                continue
            }
            let visible = String(character.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            guard !visible.isEmpty else { continue }
            if needsSpace {
                normalized.append(" ")
                needsSpace = false
            }
            normalized.append(contentsOf: visible)
            if normalized.count >= maximumLength {
                normalized = String(normalized.prefix(maximumLength))
                break
            }
        }
        return normalized.isEmpty ? "Untitled meeting" : normalized
    }

    /// Produces a stable local action key without using or persisting the event title.
    /// Calendar identifiers can be absent for unsaved events, so the time range is
    /// the deterministic fallback instead of a fresh random UUID on each read.
    public static func occurrenceID(
        eventIdentifier: String?,
        calendarItemIdentifier: String?,
        startsAt: Date,
        endsAt: Date
    ) -> String {
        let start = Int64(startsAt.timeIntervalSince1970)
        let end = Int64(endsAt.timeIntervalSince1970)
        let stableItem = [eventIdentifier, calendarItemIdentifier]
            .compactMap { $0?.isEmpty == false ? $0 : nil }
            .first ?? "unidentified-\(start)-\(end)"
        return "\(stableItem)|\(start)"
    }
}

/// Small local-only status for the menu-bar Today surface. Event titles are
/// flattened and bounded because Calendar text is user-controlled UI data.
public enum MeetingQuickSummary {
    public static func label(
        calendarEnabled: Bool,
        hasFullAccess: Bool,
        meetings: [MeetingSummary],
        now: Date = .now
    ) -> String {
        guard calendarEnabled && hasFullAccess else {
            return "Calendar is off · enable read access in Work Hub to see meetings"
        }
        guard let meeting = meetings
            .filter({ !$0.isAllDay && $0.endsAt > now })
            .sorted(by: { $0.startsAt < $1.startsAt })
            .first else {
            return "No timed meetings in the next 24 hours"
        }
        let flattenedTitle = meeting.title
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .unicodeScalars
            .filter { !CharacterSet.controlCharacters.contains($0) }
        let title = String(String(flattenedTitle).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(100))
        guard !title.isEmpty else { return "Next meeting · Untitled meeting" }
        if meeting.startsAt <= now {
            return "Meeting in progress · \(title) · ends \(meeting.endsAt.formatted(date: .omitted, time: .shortened))"
        }
        return "Next meeting · \(meeting.startsAt.formatted(date: .omitted, time: .shortened)) · \(title)"
    }
}

public struct MeetingActionRecord: Codable, Equatable, Sendable {
    public enum Action: String, Codable, Sendable {
        case joined
        case snoozed
        case dismissed
        case skipped
    }

    public let meetingID: String
    public let action: Action
    public let changedAt: Date
    public let snoozedUntil: Date?

    public init(meetingID: String, action: Action, changedAt: Date, snoozedUntil: Date? = nil) {
        self.meetingID = meetingID
        self.action = action
        self.changedAt = changedAt
        self.snoozedUntil = snoozedUntil
    }
}

public struct MeetingAttentionPreferences: Equatable, Sendable {
    public static let defaultLateAfterMinutes = 5
    public static let defaultSnoozeMinutes = 5
    public static let defaultQuietHoursStartMinute = 22 * 60
    public static let defaultQuietHoursEndMinute = 7 * 60
    public static let lateAfterMinutesKey = "meetingLateAfterMinutes"
    public static let snoozeMinutesKey = "meetingSnoozeMinutes"
    public static let quietHoursEnabledKey = "meetingQuietHoursEnabled"
    public static let quietHoursStartMinuteKey = "meetingQuietHoursStartMinute"
    public static let quietHoursEndMinuteKey = "meetingQuietHoursEndMinute"

    public let lateAfterMinutes: Int
    public let snoozeMinutes: Int
    public let quietHoursEnabled: Bool
    public let quietHoursStartMinute: Int
    public let quietHoursEndMinute: Int

    public init(
        lateAfterMinutes: Int = defaultLateAfterMinutes,
        snoozeMinutes: Int = defaultSnoozeMinutes,
        quietHoursEnabled: Bool = false,
        quietHoursStartMinute: Int = defaultQuietHoursStartMinute,
        quietHoursEndMinute: Int = defaultQuietHoursEndMinute
    ) {
        self.lateAfterMinutes = min(max(lateAfterMinutes, 1), 60)
        self.snoozeMinutes = min(max(snoozeMinutes, 1), 60)
        self.quietHoursEnabled = quietHoursEnabled
        self.quietHoursStartMinute = min(max(quietHoursStartMinute, 0), 1439)
        self.quietHoursEndMinute = min(max(quietHoursEndMinute, 0), 1439)
    }

    public static func load(from defaults: UserDefaults = .standard) -> MeetingAttentionPreferences {
        let late = defaults.object(forKey: lateAfterMinutesKey) as? Int ?? defaultLateAfterMinutes
        let snooze = defaults.object(forKey: snoozeMinutesKey) as? Int ?? defaultSnoozeMinutes
        let quietEnabled = defaults.object(forKey: quietHoursEnabledKey) as? Bool ?? false
        let quietStart = defaults.object(forKey: quietHoursStartMinuteKey) as? Int ?? defaultQuietHoursStartMinute
        let quietEnd = defaults.object(forKey: quietHoursEndMinuteKey) as? Int ?? defaultQuietHoursEndMinute
        return MeetingAttentionPreferences(lateAfterMinutes: late, snoozeMinutes: snooze, quietHoursEnabled: quietEnabled, quietHoursStartMinute: quietStart, quietHoursEndMinute: quietEnd)
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(lateAfterMinutes, forKey: Self.lateAfterMinutesKey)
        defaults.set(snoozeMinutes, forKey: Self.snoozeMinutesKey)
        defaults.set(quietHoursEnabled, forKey: Self.quietHoursEnabledKey)
        defaults.set(quietHoursStartMinute, forKey: Self.quietHoursStartMinuteKey)
        defaults.set(quietHoursEndMinute, forKey: Self.quietHoursEndMinuteKey)
    }
}

/// Calendar access is still opt-in, but once the user grants it the requested
/// late-meeting overlay is enabled on new installs. An explicit local off
/// choice is preserved across launches.
public enum MeetingOverlayPreferences {
    public static let enabledKey = "meetingOverlayEnabled"
    public static let defaultEnabled = true

    public static func isEnabled(from defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: enabledKey) != nil else { return defaultEnabled }
        return defaults.bool(forKey: enabledKey)
    }

    public static func save(_ isEnabled: Bool, to defaults: UserDefaults = .standard) {
        defaults.set(isEnabled, forKey: enabledKey)
    }
}

/// Stores only local handling state, never Calendar event titles or contents.
public struct MeetingActionStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) { self.fileURL = fileURL }

    public static func applicationStore(fileManager: FileManager = .default) -> MeetingActionStore {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appending(path: "Library/Application Support")
        return MeetingActionStore(fileURL: support.appending(path: "WorkHub/meeting-actions.json"))
    }

    public func action(for meetingID: String, now: Date = .now) throws -> MeetingActionRecord? {
        guard let record = try load().first(where: { $0.meetingID == meetingID }) else { return nil }
        if record.action == .snoozed, let until = record.snoozedUntil, until <= now { return nil }
        return record
    }

    public func set(_ action: MeetingActionRecord.Action, for meetingID: String, at date: Date = .now, snoozedUntil: Date? = nil) throws {
        var records = try load().filter { $0.meetingID != meetingID }
        records.append(MeetingActionRecord(meetingID: meetingID, action: action, changedAt: date, snoozedUntil: snoozedUntil))
        try save(records)
    }

    public func records() throws -> [MeetingActionRecord] { try load() }
    public func clear(_ expected: MeetingActionRecord) throws {
        let records = try load()
        guard records.first(where: { $0.meetingID == expected.meetingID }) == expected else { throw MeetingChoiceError.changed }
        try save(records.filter { $0.meetingID != expected.meetingID })
    }

    public func prune(olderThan cutoff: Date) throws {
        let records = try load()
        let retained = records.filter { $0.changedAt >= cutoff }
        guard retained.count != records.count else { return }
        try save(retained)
    }

    public func summary(for day: Date = .now, calendar: Calendar = .current) throws -> MeetingActionDaySummary {
        let actions = try load().filter { calendar.isDate($0.changedAt, inSameDayAs: day) }
        return MeetingActionDaySummary(
            joined: actions.filter { $0.action == .joined }.count,
            snoozed: actions.filter { $0.action == .snoozed }.count,
            dismissed: actions.filter { $0.action == .dismissed }.count,
            skipped: actions.filter { $0.action == .skipped }.count
        )
    }

    private func load() throws -> [MeetingActionRecord] {
        try LocalWorkRecoveryGate.prepare(fileURL)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        return try JSONDecoder().decode([MeetingActionRecord].self, from: PrivateLocalStorage.readData(at: fileURL))
    }

    private func save(_ records: [MeetingActionRecord]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try PrivateLocalStorage.writeData(encoder.encode(records), to: fileURL)
    }
}

public struct MeetingActionDaySummary: Equatable, Sendable {
    public let joined: Int
    public let snoozed: Int
    public let dismissed: Int
    public let skipped: Int

    public var total: Int { joined + snoozed + dismissed + skipped }
}

public enum MeetingAttentionRules {
    public enum PromptChoice: Equatable, Sendable {
        case join
        case snooze
        case dismiss
        case skipped
        case cancel
    }

    /// Maps the visible native alert button order to a local action. An
    /// explicit cancel choice is always last and never changes meeting state.
    public static func promptChoice(buttonIndex: Int, hasJoinLink: Bool) -> PromptChoice? {
        var choices: [PromptChoice] = hasJoinLink ? [.join, .snooze, .dismiss, .skipped] : [.snooze, .dismiss, .skipped]
        choices.append(.cancel)
        guard choices.indices.contains(buttonIndex) else { return nil }
        return choices[buttonIndex]
    }

    public static func minutesLate(_ meeting: MeetingSummary, now: Date) -> Int? {
        guard !meeting.isAllDay, now >= meeting.startsAt, now < meeting.endsAt else { return nil }
        return max(0, Int(now.timeIntervalSince(meeting.startsAt) / 60))
    }

    public static func needsLatePrompt(
        _ meeting: MeetingSummary,
        now: Date,
        action: MeetingActionRecord?,
        lateAfterMinutes: Int = MeetingAttentionPreferences.defaultLateAfterMinutes,
        quietHoursEnabled: Bool = false,
        quietHoursStartMinute: Int = MeetingAttentionPreferences.defaultQuietHoursStartMinute,
        quietHoursEndMinute: Int = MeetingAttentionPreferences.defaultQuietHoursEndMinute,
        calendar: Calendar = .current
    ) -> Bool {
        let threshold = min(max(lateAfterMinutes, 1), 60)
        guard !meeting.isAllDay else { return false }
        guard now >= meeting.startsAt.addingTimeInterval(TimeInterval(threshold * 60)), now < meeting.endsAt else { return false }
        guard !isWithinQuietHours(now, enabled: quietHoursEnabled, startMinute: quietHoursStartMinute, endMinute: quietHoursEndMinute, calendar: calendar) else { return false }
        guard let action else { return true }
        if action.action == .snoozed { return action.snoozedUntil.map { now >= $0 } ?? true }
        return false
    }

    public static func isWithinQuietHours(
        _ date: Date,
        enabled: Bool,
        startMinute: Int,
        endMinute: Int,
        calendar: Calendar = .current
    ) -> Bool {
        guard enabled else { return false }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        guard let hour = parts.hour, let minute = parts.minute else { return false }
        let currentMinute = hour * 60 + minute
        let start = min(max(startMinute, 0), 1439)
        let end = min(max(endMinute, 0), 1439)
        guard start != end else { return false }
        if start < end { return currentMinute >= start && currentMinute < end }
        return currentMinute >= start || currentMinute < end
    }
}

public enum MeetingChoiceError: LocalizedError {
    case changed
    public var errorDescription: String? { "This meeting or local choice changed. Review the current agenda before trying again." }
}
