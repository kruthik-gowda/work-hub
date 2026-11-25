import EventKit
import Foundation
import WorkHubCore

enum CalendarConnectionResult: Equatable, Sendable {
    case connected
    case unavailable(String)
}

private final class CalendarPermissionCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<CalendarConnectionResult, Never>?

    init(_ continuation: CheckedContinuation<CalendarConnectionResult, Never>) {
        self.continuation = continuation
    }

    func resolve(_ result: CalendarConnectionResult) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: result)
    }
}

@MainActor
enum CalendarConnector {
    private static let enabledKey = "calendarConnectionEnabled"
    private static let eventStore = EKEventStore()

    static var isEnabled: Bool { !WorkHubRuntimeMode.isSourceRun && UserDefaults.standard.bool(forKey: enabledKey) }
    static var authorizationStatus: EKAuthorizationStatus {
        WorkHubRuntimeMode.isSourceRun ? .notDetermined : EKEventStore.authorizationStatus(for: .event)
    }
    private static var authorizationSummary: String {
        switch authorizationStatus {
        case .notDetermined: "macOS has not recorded a Calendar decision for this build."
        case .restricted: "Calendar access is restricted by macOS."
        case .denied: "Calendar access is denied in macOS Privacy & Security settings."
        case .fullAccess: "macOS reports Full Calendar Access."
        case .writeOnly: "macOS grants write-only access; Work Hub needs read access."
        @unknown default: "macOS returned an unrecognized Calendar permission state."
        }
    }
    static var hasFullAccess: Bool {
        if #available(macOS 14.0, *) { authorizationStatus == .fullAccess }
        else { authorizationStatus == .authorized }
    }

    static func connect() async -> CalendarConnectionResult {
        guard !WorkHubRuntimeMode.isSourceRun else {
            return .unavailable(WorkHubRuntimeMode.unavailableMacOSServicesMessage)
        }
        let decision = CalendarConnectionPermission.nextStep(
            isSupported: ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 14,
            hasFullAccess: hasFullAccess
        )
        // EventKit may not invoke a fresh permission callback when the user
        // has already granted Full Calendar Access in System Settings. In that
        // case, enable our read-only connector directly instead of leaving the
        // Connections card stuck on its pending state.
        if decision == .enableExistingGrant {
            UserDefaults.standard.set(true, forKey: enabledKey)
            return .connected
        }
        guard decision == .requestFullAccess else {
            return .unavailable("This macOS version does not support Calendar Full Access.")
        }
        let result = await withCheckedContinuation { continuation in
            let completion = CalendarPermissionCompletion(continuation)
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
                Task { @MainActor in
                    // Some macOS permission transitions do not complete the
                    // EventKit callback. Recheck the authoritative status so
                    // a grant still connects and an unanswered prompt can exit.
                    completion.resolve(hasFullAccess ? .connected : .unavailable(Self.authorizationSummary))
                }
            }
            eventStore.requestFullAccessToEvents { access, error in
                if access && error == nil {
                    completion.resolve(.connected)
                } else {
                    let errorDetail = error.map { String($0.localizedDescription.prefix(180)) }
                    Task { @MainActor in
                        let detail = errorDetail.map { "EventKit: \($0)" } ?? "Access was not granted. \(Self.authorizationSummary)"
                        completion.resolve(.unavailable(detail))
                    }
                }
            }
        }
        UserDefaults.standard.set(result == .connected, forKey: enabledKey)
        return result
    }

    static func stopReading() {
        UserDefaults.standard.set(false, forKey: enabledKey)
    }

    static func upcomingEvents(from start: Date = .now, through end: Date? = nil) -> [MeetingSummary] {
        guard !WorkHubRuntimeMode.isSourceRun, isEnabled, hasFullAccess else { return [] }
        let endDate = end ?? Calendar.current.date(byAdding: .hour, value: 24, to: start) ?? start.addingTimeInterval(24 * 60 * 60)
        let predicate = eventStore.predicateForEvents(withStart: start, end: endDate, calendars: nil)
        return eventStore.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .map { event in
                let eventTitle = event.title ?? ""
                let safeURL = event.url.flatMap { url -> URL? in
                    guard ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.user == nil, url.password == nil else { return nil }
                    return url
                }
                let occurrenceID = MeetingSummary.occurrenceID(
                    eventIdentifier: event.eventIdentifier,
                    calendarItemIdentifier: event.calendarItemIdentifier,
                    startsAt: event.startDate,
                    endsAt: event.endDate
                )
                return MeetingSummary(
                    id: occurrenceID,
                    title: eventTitle,
                    startsAt: event.startDate,
                    endsAt: event.endDate,
                    joinURL: safeURL,
                    isAllDay: event.isAllDay
                )
            }
    }
}
