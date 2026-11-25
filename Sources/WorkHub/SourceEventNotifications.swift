import Foundation
import UserNotifications
import WorkHubCore

/// Only this controller talks to Notification Center. The version/baseline
/// ledger is independently testable and contains no source contents or links.
@MainActor
final class SourceEventNotifications {
    static let category = "WORKHUB_SOURCE_UPDATE_V2"
    static let reviewAction = "WORKHUB_SOURCE_REVIEW"
    nonisolated static let tokenKey = "sourceAlertTokens"
    private let store: SourceNotificationStateStore
    private let defaults: UserDefaults
    var currentFeeds: () throws -> [SourceNotificationFeed] = { [] }
    var report: (String) -> Void = { _ in }
    private var delivering = false
    private var retryRequested = false
    private var revision = 0
    private var center: UNUserNotificationCenter { .current() }
    init(store: SourceNotificationStateStore = .applicationStore(), defaults: UserDefaults = .standard) {
        self.store = store; self.defaults = defaults
    }
    func configure() {
        guard !WorkHubRuntimeMode.isSourceRun else { return }
        WorkHubNotificationCategories.configure()
    }
    func enabledChanged(_ enabled: Bool) throws {
        try store.setEnabled(enabled)
        revision += 1
        if !enabled { removeOwnNotifications() }
        report(enabled ? "On · the next successful check establishes a baseline. Later High/Urgent changes can alert, including changes to tracked work." : "Off · source updates remain in Inbox.")
    }
    func observe(_ feeds: [SourceNotificationFeed]) {
        guard !WorkHubRuntimeMode.isSourceRun else { return }
        do {
            _ = try store.observe(feeds, enabled: LocalSourceAlertPreferences.load(from: defaults).isEnabled)
            retryPending()
        } catch { report(error.localizedDescription) }
    }
    /// Called by quiet-hour timer, preferences and local workflow changes. It
    /// never invents a new event or marks a cached provider response refreshed.
    func retryPending() {
        guard !WorkHubRuntimeMode.isSourceRun else { return }
        retryRequested = true
        guard !delivering else { return }
        delivering = true
        Task {
            while retryRequested {
                retryRequested = false
                do { try await deliverCurrentPending() }
                catch { report(error.localizedDescription) }
            }
            delivering = false
        }
    }
    private func deliverCurrentPending() async throws {
        let preferences = LocalSourceAlertPreferences.load(from: defaults)
        guard preferences.isEnabled else { removeOwnNotifications(); return }
        let feeds = try currentFeeds()
        await removeObsolete(feeds: feeds)
        let pending = try store.load().pendingTokens
        guard !pending.isEmpty else { return }
        guard LocalSourceAlertPolicy.shouldDeliver(preferences: preferences), !NetworkAccessPolicy.isOfflineOnly else {
            report("Eligible updates are held during quiet hours/offline, for up to 24 hours. Their current state is checked before delivery."); return
        }
        let startRevision = revision
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            report("Source alerts are opted in, but macOS has not allowed delivery. Check System Settings → Notifications → Work Hub."); return
        }
        guard revision == startRevision, LocalSourceAlertPolicy.shouldDeliver(preferences: .load(from: defaults)), !NetworkAccessPolicy.isOfflineOnly else { return }
        let candidates = Array(try store.revalidate(tokens: pending, feeds: currentFeeds()).sorted { $0.event.priority == $1.event.priority ? $0.token < $1.token : $0.event.priority > $1.event.priority }.prefix(50))
        guard !candidates.isEmpty else { return }
        let tokens = Set(candidates.map(\.token))
        let content = UNMutableNotificationContent()
        content.title = "Work Hub updates to review"
        content.body = "\(candidates.count) High/Urgent source updates are ready. Open Work Hub to review."
        if LocalSourceAlertPreferences.load(from: defaults).includeSourceBreakdown {
            let providers = Dictionary(grouping: candidates, by: { $0.event.provider.rawValue }).mapValues(\.count)
            content.body += " Sources · "+providers.keys.sorted().map { $0+" "+String(providers[$0]!) }.joined(separator: " · ")
            let categories = Dictionary(grouping: candidates, by: { $0.event.category.rawValue }).mapValues(\.count)
            content.body += " Categories · "+DailyTaskCategory.allCases.compactMap { category in categories[category.rawValue].map { category.displayName+" "+String($0) } }.joined(separator: " · ")
        }
        content.sound = .default
        content.categoryIdentifier = Self.category
        content.userInfo = [Self.tokenKey: tokens.sorted()]
        let id = "workhub-source-v2-"+UUID().uuidString
        try await center.add(.init(identifier: id, content: content, trigger: nil))
        do {
            guard revision == startRevision, LocalSourceAlertPolicy.shouldDeliver(preferences: .load(from: defaults)), !NetworkAccessPolicy.isOfflineOnly,
                  Set(try store.revalidate(tokens: tokens, feeds: currentFeeds()).map(\.token)) == tokens else { throw SourceNotificationStateError.changed }
            try store.markDelivered(tokens: tokens)
            report("\(tokens.count) source updates accepted by macOS. Focus and banner settings control visible delivery.")
        } catch {
            center.removePendingNotificationRequests(withIdentifiers: [id]); center.removeDeliveredNotifications(withIdentifiers: [id])
            throw error
        }
    }
    private func removeObsolete(feeds: [SourceNotificationFeed]) async {
        let active = Set(feeds.filter(\.fresh).flatMap { feed in feed.events.filter { $0.eligible && $0.priority >= .high && !$0.representedByLocalAction }.map { $0.token(scope: feed.scope) } })
        let delivered = await center.deliveredNotifications()
        center.removeDeliveredNotifications(withIdentifiers: delivered.compactMap { notification in
            let request = notification.request
            guard request.content.categoryIdentifier == Self.category else { return nil }
            let tokens = request.content.userInfo[Self.tokenKey] as? [String] ?? []
            return active.isDisjoint(with: tokens) ? request.identifier : nil
        })
    }
    private func removeOwnNotifications() {
        Task {
            let pending = await center.pendingNotificationRequests(), delivered = await center.deliveredNotifications()
            // A queued disable must not remove a later enable's notifications.
            guard !LocalSourceAlertPreferences.load(from: defaults).isEnabled else { return }
            center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.content.categoryIdentifier == Self.category || $0.identifier.hasPrefix("workhub-source-") }.map(\.identifier))
            center.removeDeliveredNotifications(withIdentifiers: delivered.filter { $0.request.content.categoryIdentifier == Self.category || $0.request.identifier.hasPrefix("workhub-source-") }.map { $0.request.identifier })
        }
    }
}
