import UserNotifications

/// Both registrations publish the complete app-owned category set. Concurrent
/// initial view tasks cannot overwrite one another's actions after an await.
@MainActor
enum WorkHubNotificationCategories {
    static func configure() {
        Task {
            let center = UNUserNotificationCenter.current()
            var categories = await center.notificationCategories()
            let owned = [SourceEventNotifications.category, FollowUpNotifications.category, FollowUpNotifications.testCategory]
            categories = Set(categories.filter { !owned.contains($0.identifier) })
            categories.insert(.init(identifier: SourceEventNotifications.category, actions: [.init(identifier: SourceEventNotifications.reviewAction, title: "Review updates", options: .foreground)], intentIdentifiers: [], options: []))
            categories.insert(.init(identifier: FollowUpNotifications.category, actions: [.init(identifier: FollowUpNotifications.reviewAction, title: "Review follow-up", options: .foreground), .init(identifier: FollowUpNotifications.snoozeAction, title: "Remind in one hour", options: [])], intentIdentifiers: [], options: []))
            categories.insert(.init(identifier: FollowUpNotifications.testCategory, actions: [.init(identifier: FollowUpNotifications.testReviewAction, title: "Review test", options: .foreground), .init(identifier: FollowUpNotifications.testSnoozeAction, title: "Remind in one minute", options: [])], intentIdentifiers: [], options: []))
            center.setNotificationCategories(categories)
        }
    }
}
