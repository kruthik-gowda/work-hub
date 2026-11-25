import Foundation

public struct ReadOnlySourceRefreshDisclosureState: Equatable, Sendable {
    public let text: String
    public let isStale: Bool
    public let requiresAttention: Bool
}

/// Describes when a read-only source is refreshed, using the same local
/// preferences that govern Overview's provider polling.
public enum ReadOnlySourceRefreshDisclosure {
    public static func connectedState(
        sourceName: String,
        dataDescription: String,
        lastSuccess: Date?,
        latestRecord: SourceSyncLedgerRecord?,
        offlineOnly: Bool,
        automaticRefreshEnabled: Bool,
        intervalMinutes: Int,
        now: Date = .now,
        backgroundEnabled: Bool = false
    ) -> ReadOnlySourceRefreshDisclosureState {
        let lastSuccessfulCheck = latestRecord?.lastSuccessAt ?? lastSuccess
        let freshnessWindow = staleAfter(offlineOnly: offlineOnly, automaticRefreshEnabled: automaticRefreshEnabled, intervalMinutes: intervalMinutes)
        let stale = SourceFreshness.needsRefresh(lastSuccess: lastSuccessfulCheck, now: now, staleAfter: freshnessWindow)
        let checkDescription: String
        if let latestRecord {
            let time = latestRecord.attemptedAt.formatted(date: .abbreviated, time: .shortened)
            switch latestRecord.outcome {
            case .success: checkDescription = "Last check succeeded at \(time)."
            case .partial: checkDescription = "Last check was partial at \(time)."
            case .unavailable: checkDescription = "Last check was unavailable at \(time)."
            }
        } else if let lastSuccessfulCheck {
            checkDescription = "Last successful check \(lastSuccessfulCheck.formatted(date: .abbreviated, time: .shortened))."
        } else {
            checkDescription = "No successful check yet."
        }
        let cadence = connectedStatus(
            sourceName: sourceName,
            dataDescription: dataDescription,
            offlineOnly: offlineOnly,
            automaticRefreshEnabled: automaticRefreshEnabled,
            intervalMinutes: intervalMinutes,
            backgroundEnabled: backgroundEnabled
        )
        let latestAttemptFailed: Bool
        switch latestRecord?.outcome {
        case .success, nil: latestAttemptFailed = false
        case .partial, .unavailable: latestAttemptFailed = true
        }
        let attention = offlineOnly || stale || latestAttemptFailed
        return ReadOnlySourceRefreshDisclosureState(
            text: "\(checkDescription)\(stale ? " · stale" : "")\n\(cadence)",
            isStale: stale,
            requiresAttention: attention
        )
    }

    public static func staleAfter(offlineOnly: Bool, automaticRefreshEnabled: Bool, intervalMinutes: Int) -> TimeInterval {
        guard automaticRefreshEnabled && !offlineOnly else { return 15 * 60 }
        let cadence = OverviewAutoRefreshPreferences(intervalMinutes: intervalMinutes).interval
        return max(15 * 60, cadence * 2)
    }

    /// Uses the same saved cadence and enablement choice as Overview polling
    /// for local summaries such as the menu-bar and floating Today panels.
    public static func staleAfter(offlineOnly: Bool, defaults: UserDefaults = .standard) -> TimeInterval {
        staleAfter(
            offlineOnly: offlineOnly,
            automaticRefreshEnabled: OverviewAutoRefreshPreferences.isEnabled(from: defaults),
            intervalMinutes: OverviewAutoRefreshPreferences.load(from: defaults).intervalMinutes
        )
    }

    public static func connectedStatus(
        sourceName: String,
        dataDescription: String,
        offlineOnly: Bool,
        automaticRefreshEnabled: Bool,
        intervalMinutes: Int,
        backgroundEnabled: Bool = false
    ) -> String {
        if offlineOnly {
            return "Connected · offline mode pauses \(sourceName) requests."
        }
        guard automaticRefreshEnabled else {
            return "Connected · automatic refresh is off; use Overview’s Refresh to check \(sourceName)."
        }
        let interval = OverviewAutoRefreshPreferences(intervalMinutes: intervalMinutes).intervalMinutes
        return "Connected · Work Hub checks \(dataDescription) from \(sourceName) every \(interval) minutes \(backgroundEnabled ? "while Work Hub is running (including in the menu bar)" : "while the window is visible"); use Overview’s Refresh for an immediate check."
    }
}
