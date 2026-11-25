import Foundation
import CryptoKit

/// Presentation of the already-permitted event slice. No Calendar discovery,
/// attendance inference or network requests are made by an agenda.
public enum MeetingAgenda {
    public enum Range: String, CaseIterable, Sendable { case today = "Today", next24Hours = "Next 24 hours" }
    public struct Day: Identifiable, Equatable, Sendable {
        public var id: Date { date }
        public let date: Date
        public let meetings: [MeetingSummary]
    }
    public static func days(_ events: [MeetingSummary], range: Range, now: Date = .now, calendar: Calendar = .current) -> [Day] {
        let start = range == .today ? calendar.startOfDay(for: now) : now
        let end = range == .today ? (calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)) : now.addingTimeInterval(86_400)
        var seen = Set<String>()
        let selected = events.filter {
            $0.startsAt < end && $0.endsAt > start && $0.endsAt > $0.startsAt && seen.insert(key($0)).inserted
        }.sorted { left, right in
            if left.isAllDay != right.isAllDay { return left.isAllDay }
            return left.startsAt == right.startsAt ? key(left) < key(right) : left.startsAt < right.startsAt
        }
        let grouped = Dictionary(grouping: selected) { event in calendar.startOfDay(for: max(start, event.startsAt)) }
        return grouped.keys.sorted().map { Day(date: $0, meetings: grouped[$0] ?? []) }
    }
    public static func key(_ meeting: MeetingSummary) -> String { "meeting:"+meeting.id+":"+String(meeting.startsAt.timeIntervalSince1970) }
    public static func version(_ meeting: MeetingSummary) -> String {
        let raw = key(meeting)+"|"+meeting.title+"|"+String(meeting.endsAt.timeIntervalSince1970)+"|"+(meeting.joinURL?.absoluteString ?? "")+"|"+String(meeting.isAllDay)
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    public static func conflicts(for meeting: MeetingSummary, in events: [MeetingSummary]) -> [MeetingSummary] {
        guard !meeting.isAllDay, meeting.endsAt > meeting.startsAt else { return [] }
        var seen = Set<String>()
        return events.filter {
            !$0.isAllDay && key($0) != key(meeting) && $0.endsAt > $0.startsAt && $0.startsAt < meeting.endsAt && $0.endsAt > meeting.startsAt && seen.insert(key($0)).inserted
        }.sorted { $0.startsAt < $1.startsAt }
    }
    public static func localChoice(_ record: MeetingActionRecord?, now: Date = .now) -> String? {
        guard let record else { return nil }
        switch record.action {
        case .joined: return "Join link opened · attendance unverified"
        case .skipped: return "Skipped locally · invitation unchanged"
        case .dismissed: return "Prompt dismissed locally"
        case .snoozed:
            guard let until = record.snoozedUntil, until > now else { return "Reminder snooze expired" }
            return "Reminder snoozed until "+until.formatted(date: .omitted, time: .shortened)
        }
    }
}

public struct AgendaSourceState: Equatable, Sendable {
    public enum Status: String, Sendable { case disconnected = "Not connected", loading = "Refreshing", notLoaded = "Not loaded", ready = "Checked", partial = "Partial", stale = "Stale", error = "Unavailable", offline = "Offline" }
    public let connected: Bool
    public let loaded: Bool
    public let refreshing: Bool
    public let offline: Bool
    public let partial: Bool
    public let failed: Bool
    public let refreshedAt: Date?
    public let staleAfter: TimeInterval
    public let detail: String
    public init(connected: Bool = false, loaded: Bool = false, refreshing: Bool = false, offline: Bool = false, partial: Bool = false, failed: Bool = false, refreshedAt: Date? = nil, staleAfter: TimeInterval = 600, detail: String = "Connect Google to see your primary-calendar schedule.") {
        self.connected = connected; self.loaded = loaded; self.refreshing = refreshing; self.offline = offline; self.partial = partial; self.failed = failed; self.refreshedAt = refreshedAt; self.staleAfter = staleAfter; self.detail = detail
    }
    public func status(now: Date = .now) -> Status {
        guard connected else { return .disconnected }
        if offline { return .offline }
        if refreshing { return .loading }
        if failed { return .error }
        guard loaded else { return .notLoaded }
        guard let refreshedAt else { return .notLoaded }
        if SourceFreshness.isStale(lastSuccess: refreshedAt, now: now, staleAfter: staleAfter) { return .stale }
        return partial ? .partial : .ready
    }
    public func emptyTitle(now: Date = .now) -> String {
        switch status(now: now) {
        case .ready: "No events in this loaded agenda"
        case .disconnected: "Connect your Calendar"
        case .loading: "Loading your schedule"
        case .notLoaded: "Refresh to load meetings"
        case .partial: "No events in this partial sample"
        case .stale, .error, .offline: "Your schedule needs a fresh check"
        }
    }
}
