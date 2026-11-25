import AppKit
import SwiftUI
import UserNotifications
import WorkHubCore

private typealias FollowUpViewState<Value> = SwiftUI.State<Value>

@MainActor
final class FollowUpNotifications: ObservableObject {
    static let shared = FollowUpNotifications()
    static let category = "WORKHUB_FOLLOW_UP"
    static let snoozeAction = "WORKHUB_FOLLOW_UP_SNOOZE"
    static let reviewAction = "WORKHUB_FOLLOW_UP_REVIEW"
    // Tests must not share FollowUpPolicy.prefix: normal reconciliation would
    // otherwise remove them as obsolete real commitments.
    nonisolated static let testID = "workhub-notification-test-v1"
    nonisolated static let testCategory = "WORKHUB_NOTIFICATION_TEST"
    static let testReviewAction = "WORKHUB_NOTIFICATION_TEST_REVIEW"
    static let testSnoozeAction = "WORKHUB_NOTIFICATION_TEST_SNOOZE"
    private static let enabledKey = "workHubFollowUpAlertsEnabledV1"
    private static let plannedKey = "workHubFollowUpPlansV1"
    private let defaults: UserDefaults
    private let isolated: Bool
    @Published var enabled: Bool
    @Published var status = "Follow-up alerts have not been checked."
    @Published var authorization = "Not checked"
    @Published var busy = false
    @Published var testDelivery = "No notification test inspected this session."
    @Published var testAction = "No test action received this session."
    private var commitments: [FollowUpCommitment] = []
    private var dirty = false
    private var running = false
    var openFollowUp: (String) -> Void = { _ in }

    init(defaults: UserDefaults = .standard, isolated: Bool = false) {
        self.defaults = defaults; self.isolated = isolated
        enabled = defaults.bool(forKey: Self.enabledKey)
        if isolated { status = "Synthetic fixture · no macOS notification access."; authorization = "Not requested in fixtures" }
    }

    private var center: UNUserNotificationCenter { .current() }
    private var plans: [String: Double] { defaults.dictionary(forKey: Self.plannedKey) as? [String: Double] ?? [:] }
    private func save(_ value: [String: Double]) { defaults.set(value, forKey: Self.plannedKey) }
    func configure() {
        guard !isolated, !WorkHubRuntimeMode.isSourceRun else { return }
        WorkHubNotificationCategories.configure()
    }
    func setEnabled(_ value: Bool) { Task { _ = await applyEnabled(value) } }
    func applyEnabled(_ value: Bool) async -> String {
        if isolated { enabled = value; defaults.set(value, forKey: Self.enabledKey); return status }
        guard !busy else { return "A notification request is already in progress. Your new request was not applied." }
        if !value { enabled = false; defaults.set(false, forKey: Self.enabledKey); reconcile(commitments); return "Follow-up alerts are off. Your dated waits remain saved." }
        guard !WorkHubRuntimeMode.isSourceRun else { status = "Notifications need the signed app bundle."; return status }
        busy = true
        defer { busy = false }
        let settings = await center.notificationSettings()
        do {
            let allowed: Bool
            if settings.authorizationStatus == .notDetermined { allowed = try await center.requestAuthorization(options: [.alert, .sound]) }
            else { allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional }
            enabled = allowed
            defaults.set(allowed, forKey: Self.enabledKey)
            status = allowed ? "Follow-up alerts are enabled. macOS Focus controls visible delivery." : "Notifications are blocked in macOS. Enable Work Hub in System Settings → Notifications."
            reconcile(commitments)
        } catch { status = "macOS could not enable notifications. Your follow-ups are still saved." }
        return status
    }
    func reconcile(_ values: [FollowUpCommitment]) {
        commitments = values.sorted { $0.date == $1.date ? $0.version < $1.version : $0.date < $1.date }
        guard !isolated, !WorkHubRuntimeMode.isSourceRun else { return }
        dirty = true
        guard !running else { return }
        running = true
        Task {
            while dirty { dirty = false; await updateSchedule() }
            running = false
        }
    }
    private func updateSchedule() async {
        let values = Array(commitments.prefix(40)), active = Set(values.map(\.version))
        let settings = await center.notificationSettings()
        let allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        authorization = allowed ? "Allowed by macOS" : (settings.authorizationStatus == .denied ? "Blocked in macOS Settings" : "Not requested")
        let pending = await center.pendingNotificationRequests()
        let obsolete = pending.map(\.identifier).filter { $0.hasPrefix(FollowUpPolicy.prefix) && (!enabled || !allowed || !active.contains(String($0.dropFirst(FollowUpPolicy.prefix.count)))) }
        center.removePendingNotificationRequests(withIdentifiers: obsolete)
        let delivered = await center.deliveredNotifications()
        center.removeDeliveredNotifications(withIdentifiers: delivered.map { $0.request.identifier }.filter { $0.hasPrefix(FollowUpPolicy.prefix) && !active.contains(String($0.dropFirst(FollowUpPolicy.prefix.count))) })
        // Retain scheduled decisions across disable/re-enable and normal quit:
        // a previously due commitment must not produce an alert on every open.
        var recorded = plans.filter { active.contains($0.key) }
        save(recorded)
        guard enabled && allowed else { status = enabled ? "Follow-ups are saved; macOS notifications are unavailable." : "Off · follow-up dates stay visible in Projects and suggestions."; return }
        let quiet = LocalSourceAlertPreferences.load(from: defaults)
        var failures = 0
        let pendingIDs = Set(pending.map(\.identifier))
        for value in values {
            let id = FollowUpPolicy.prefix+value.version
            let prior = recorded[value.version].map { Date(timeIntervalSince1970: $0) }
            if let prior, prior <= .now { continue } // Scheduled once; delivery is controlled by macOS/Focus.
            let date = prior.map { FollowUpPolicy.outsideQuietHours($0, quiet: quiet) } ?? FollowUpPolicy.deliveryDate(for: value.date, now: .now, quiet: quiet)
            if pendingIDs.contains(id), prior == date { continue }
            do {
                try await enqueue(version: value.version, at: date)
                recorded[value.version] = date.timeIntervalSince1970
            } catch { failures += 1 }
        }
        save(recorded)
        let future = recorded.values.filter { $0 > Date.now.timeIntervalSince1970 }.count
        status = failures > 0 ? "Some follow-ups could not be scheduled. Retry checks your saved dates." : "\(values.count) dated follow-ups · \(future) scheduled · one alert per saved follow-up version."
        if commitments.count > 40 { status += " Nearest 40 scheduled; later dates remain in Projects." }
    }
    private func enqueue(version: String, at date: Date) async throws {
        let content = UNMutableNotificationContent()
        content.title = "Time to follow up"
        content.body = "A follow-up you scheduled is ready to review in Work Hub."
        content.sound = .default
        content.categoryIdentifier = Self.category
        content.userInfo = ["followUpVersion": version]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        try await center.add(UNNotificationRequest(identifier: FollowUpPolicy.prefix+version, content: content, trigger: trigger))
    }
    func respond(version: String, action: String) async {
        guard !isolated else { return }
        guard commitments.contains(where: { $0.version == version }) else { status = "This follow-up is no longer active."; return }
        if action == Self.snoozeAction {
            guard enabled else { status = "Follow-up alerts are off; the wait remains in Projects."; return }
            let date = FollowUpPolicy.outsideQuietHours(.now.addingTimeInterval(3600), quiet: .load(from: defaults))
            do {
                try await enqueue(version: version, at: date)
                var recorded = plans; recorded[version] = date.timeIntervalSince1970; save(recorded)
                status = "Follow-up reminder moved to "+date.formatted(date: .abbreviated, time: .shortened)+"."
            } catch { status = "Could not snooze this reminder. Your follow-up remains saved." }
        } else { openFollowUp(version) }
    }
    func test(ignoreQuietHours: Bool = false) {
        guard !isolated else { return }
        Task {
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .authorized else { status = "Enable macOS notifications before sending a test."; return }
            guard ignoreQuietHours || !LocalSourceAlertPreferences.load(from: defaults).isQuiet() else { status = "Test paused during your quiet hours."; return }
            do { try await enqueueTest(after: 2); status = "Private test queued. Real reminder preferences are unchanged."; await inspectTest() }
            catch { status = "macOS could not queue the test." }
        }
    }
    private func enqueueTest(after seconds: TimeInterval) async throws {
        let content = UNMutableNotificationContent()
        content.title = "Work Hub follow-up test"
        content.body = "Private test only. No message, meeting or task text. Open it to check the action."
        content.sound = .default; content.categoryIdentifier = Self.testCategory
        try await center.add(.init(identifier: Self.testID, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)))
    }
    func inspectTest() async {
        guard !isolated, !WorkHubRuntimeMode.isSourceRun else { return }
        let settings = await center.notificationSettings()
        let pending = await center.pendingNotificationRequests().contains { $0.identifier == Self.testID }
        let delivered = await center.deliveredNotifications().contains { $0.request.identifier == Self.testID }
        let permission = settings.authorizationStatus == .authorized ? "Allowed" : "Unavailable"
        let state = delivered ? "Listed as delivered by macOS" : pending ? "Pending with macOS" : "No pending or delivered test"
        testDelivery = "\(permission) · \(state). Banners: \(settings.alertSetting == .enabled ? "on" : "off"); sounds: \(settings.soundSetting == .enabled ? "on" : "off"). OS delivery does not prove a visible banner; Focus can suppress it."
    }
    func respondToTest(action: String) async {
        guard !isolated, !WorkHubRuntimeMode.isSourceRun else { return }
        if action == Self.testSnoozeAction {
            do { try await enqueueTest(after: 60); testAction = "Test action received: remind in one minute. Real follow-ups were not changed." }
            catch { testAction = "Test action received, but macOS could not reschedule it." }
        } else if action == Self.testReviewAction || action == UNNotificationDefaultActionIdentifier {
            testAction = "Test open action received at "+Date.now.formatted(date: .omitted, time: .standard)+". No work was changed."
        }
        await inspectTest()
    }
    func clearTest() {
        guard !isolated, !WorkHubRuntimeMode.isSourceRun else { return }
        center.removePendingNotificationRequests(withIdentifiers: [Self.testID, "workhub-followup-test"])
        center.removeDeliveredNotifications(withIdentifiers: [Self.testID, "workhub-followup-test"])
        testDelivery = "Private test cleared. Real reminders are unchanged."
    }
}

struct NativeFollowUpSettingsView: View {
    @ObservedObject var model: NativeWorkflowModel
    @ObservedObject private var alerts: FollowUpNotifications
    @FollowUpViewState private var confirmingTest = false
    init(model: NativeWorkflowModel) { self.model = model; _alerts = ObservedObject(wrappedValue: model.followUpNotifications) }
    var body: some View {
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            HStack { Label("Follow-up notifications", systemImage: "bell.badge").font(.title2).fontWeight(.semibold); Spacer(); Button("Done") { model.followUpSettingsPresented = false }.keyboardShortcut(.cancelAction) }
            Text("Get a private reminder for dates you set in Context & follow-up. Reply tracking without a date stays in Inbox; it never invents a deadline.").foregroundStyle(.secondary)
            Toggle("Notify me about my dated follow-ups", isOn: Binding(get: { alerts.enabled }, set: { alerts.setEnabled($0) })).disabled(alerts.busy)
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Text(alerts.authorization).font(.headline)
                    Text(alerts.status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text("At 09:00 local time on the date you chose. Already-due dates use the next non-quiet time. Clearing a wait or completing its task cancels its pending reminder. One alert per follow-up version; use Remind in one hour on the notification to snooze.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
            }
            Text("Quiet hours: "+quietLabel+". Change them in Settings → Attention → Source update alerts. Notification text stays generic. macOS Focus may suppress banners; scheduled does not mean delivered.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Button("Retry schedule") { alerts.reconcile(model.followUpCommitments) }; Button("Send private test") { alerts.test() }; Spacer() }
            Text(alerts.testDelivery).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(alerts.testAction).font(.caption).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Check test delivery") { Task { await alerts.inspectTest() } }
                Button("Test now, including quiet hours…") { confirmingTest = true }
                Button("Clear test", action: alerts.clearTest)
            }
            Divider()
            Text("To create a follow-up, open a task or source item’s Context, turn on Waiting, and choose a date. Review or change it from Projects → Waiting.").font(.callout).fixedSize(horizontal: false, vertical: true)
          }.padding(24)
        }.frame(width: 560, height: 540).task { alerts.reconcile(model.followUpCommitments); await alerts.inspectTest() }
            .confirmationDialog("Send one private test now?", isPresented: $confirmingTest, titleVisibility: .visible) {
                Button("Send private test now") { alerts.test(ignoreQuietHours: true) }
            } message: { Text("Only this invented test ignores quiet hours. Source alerts, real follow-ups and your saved preferences stay unchanged. No work data is included.") }
    }
    private var quietLabel: String {
        let quiet = LocalSourceAlertPreferences.load(from: model.defaults)
        return String(format: "%02d:%02d–%02d:%02d", quiet.quietStartMinute/60, quiet.quietStartMinute%60, quiet.quietEndMinute/60, quiet.quietEndMinute%60)
    }
}
