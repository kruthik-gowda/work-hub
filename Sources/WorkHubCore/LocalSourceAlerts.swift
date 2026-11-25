import CryptoKit
import Foundation

public struct LocalSourceAlertPreferences: Equatable, Sendable {
    public static let enabledKey = "localSourceAlertsEnabled"
    public static let includeSourceBreakdownKey = "localSourceAlertsIncludeSourceBreakdown"
    public static let quietStartMinuteKey = "localSourceAlertsQuietStartMinute"
    public static let quietEndMinuteKey = "localSourceAlertsQuietEndMinute"
    public static let defaultQuietStartMinute = 22 * 60
    public static let defaultQuietEndMinute = 8 * 60

    public let isEnabled: Bool
    public let includeSourceBreakdown: Bool
    public let quietStartMinute: Int
    public let quietEndMinute: Int

    public init(
        isEnabled: Bool = false,
        includeSourceBreakdown: Bool = false,
        quietStartMinute: Int = Self.defaultQuietStartMinute,
        quietEndMinute: Int = Self.defaultQuietEndMinute
    ) {
        self.isEnabled = isEnabled
        self.includeSourceBreakdown = includeSourceBreakdown
        self.quietStartMinute = min(max(quietStartMinute, 0), 1439)
        self.quietEndMinute = min(max(quietEndMinute, 0), 1439)
    }

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        Self(
            isEnabled: defaults.object(forKey: enabledKey) as? Bool ?? false,
            includeSourceBreakdown: defaults.object(forKey: includeSourceBreakdownKey) as? Bool ?? false,
            quietStartMinute: defaults.object(forKey: quietStartMinuteKey) as? Int ?? defaultQuietStartMinute,
            quietEndMinute: defaults.object(forKey: quietEndMinuteKey) as? Int ?? defaultQuietEndMinute
        )
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(isEnabled, forKey: Self.enabledKey)
        defaults.set(includeSourceBreakdown, forKey: Self.includeSourceBreakdownKey)
        defaults.set(quietStartMinute, forKey: Self.quietStartMinuteKey)
        defaults.set(quietEndMinute, forKey: Self.quietEndMinuteKey)
    }

    public func isQuiet(at date: Date = .now, calendar: Calendar = .current) -> Bool {
        MeetingAttentionRules.isWithinQuietHours(
            date,
            enabled: true,
            startMinute: quietStartMinute,
            endMinute: quietEndMinute,
            calendar: calendar
        )
    }
}

public enum LocalSourceAlertPolicy {
    /// Returns counts by fixed provider label and app-owned task category.
    /// Never includes task titles, message content, provider IDs, or links.
    public static func sourceBreakdown(_ suggestions: [LocalTaskSuggestion]) -> String {
        let sourceCounts = Dictionary(grouping: suggestions, by: \.sourceLabel).mapValues(\.count)
        let sources = sourceCounts.keys.sorted().compactMap { source in
            sourceCounts[source].map { "\(source) \($0)" }
        }.joined(separator: " · ")
        let categoryCounts = Dictionary(grouping: suggestions, by: {
            DailyTaskCategory.forSource($0.sourceLabel, title: $0.title, detail: $0.detail)
        })
        let categories = DailyTaskCategory.allCases.compactMap { category in
            categoryCounts[category].map { "\(category.displayName) \($0.count)" }
        }.joined(separator: " · ")
        return "Sources · \(sources) · Categories · \(categories)"
    }

    public static func eligibleSuggestions(
        _ suggestions: [LocalTaskSuggestion],
        refreshedSourceLabels: Set<String>? = nil
    ) -> [LocalTaskSuggestion] {
        DailyBriefingRanker.ordered(suggestions.filter { suggestion in
            guard suggestion.priority >= .high else { return false }
            guard let refreshedSourceLabels else { return true }
            return refreshedSourceLabels.contains(suggestion.sourceLabel)
        }, limit: 50)
    }

    /// Avoids alerting about source suggestions already represented by local
    /// tasks, including tasks the user completed or dismissed.
    public static func excludingTrackedTasks(
        _ suggestions: [LocalTaskSuggestion],
        tasks: [DailyTask]
    ) -> [LocalTaskSuggestion] {
        let existingKeys = Set(tasks.compactMap(\.sourceKey))
        return suggestions.filter { !existingKeys.contains($0.sourceKey) }
    }

    /// Selects only newly actionable items from sources that refreshed during
    /// this pass. Filtering happens before the bounded ranking so old tracked
    /// items cannot crowd new work out of the alert batch.
    public static func newSuggestions(
        _ suggestions: [LocalTaskSuggestion],
        refreshedSourceLabels: Set<String>,
        tasks: [DailyTask],
        deduplicator: LocalSourceAlertDeduplicator,
        limit: Int = 50
    ) -> [LocalTaskSuggestion] {
        let untracked = excludingTrackedTasks(suggestions, tasks: tasks).filter {
            $0.priority >= .high && refreshedSourceLabels.contains($0.sourceLabel) &&
                !deduplicator.contains(sourceKey: $0.sourceKey)
        }
        return DailyBriefingRanker.ordered(untracked, limit: limit)
    }

    public static func shouldDeliver(
        preferences: LocalSourceAlertPreferences,
        at date: Date = .now,
        calendar: Calendar = .current
    ) -> Bool {
        preferences.isEnabled && !preferences.isQuiet(at: date, calendar: calendar)
    }
}

/// Stores only digests of source keys so notification deduplication does not
/// persist provider IDs, task text, or evidence links in notification state.
public struct LocalSourceAlertDeduplicator: Equatable, Sendable {
    public static let maximumRememberedKeys = 512
    private var digests: [String]

    public init(seenDigests: [String] = []) {
        var unique: [String] = []
        for digest in seenDigests where !unique.contains(digest) {
            unique.append(digest)
        }
        self.digests = Array(unique.suffix(Self.maximumRememberedKeys))
    }

    public var seenDigests: [String] { digests }

    public func contains(sourceKey: String) -> Bool {
        digests.contains(Self.digest(sourceKey))
    }

    public mutating func markSeen(sourceKeys: [String]) {
        for sourceKey in sourceKeys {
            let value = Self.digest(sourceKey)
            guard !digests.contains(value) else { continue }
            digests.append(value)
            if digests.count > Self.maximumRememberedKeys { digests.removeFirst(digests.count - Self.maximumRememberedKeys) }
        }
    }

    public static func digest(_ sourceKey: String) -> String {
        SHA256.hash(data: Data(sourceKey.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
