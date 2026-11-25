import Foundation

public enum AssistantSourceFreshnessDisclosure {
    public struct MissingSnapshot: Equatable, Sendable {
        public enum Reason: Equatable, Sendable {
            case notChecked
            case successfulSnapshotNotLoaded
            case partialSnapshotNotLoaded
            case latestAttemptUnavailable
        }

        public let reason: Reason
        public let lastSuccessAt: Date?
        public let isStale: Bool

        public var freshnessUnknown: Bool { lastSuccessAt == nil }
        public var isPartial: Bool {
            reason == .partialSnapshotNotLoaded || reason == .latestAttemptUnavailable
        }

        public func summary(for source: String) -> String {
            let lastSuccess = lastSuccessAt.map { $0.formatted(date: .abbreviated, time: .shortened) }
            switch reason {
            case .notChecked:
                return "\(source) was selected but has not been checked; no source rows are loaded."
            case .successfulSnapshotNotLoaded:
                return "\(source) was checked\(lastSuccess.map { " at \($0)" } ?? ""), but its source rows are not loaded in this session."
            case .partialSnapshotNotLoaded:
                return "\(source)'s latest check was partial, but its source rows are not loaded in this session."
            case .latestAttemptUnavailable:
                let previous = lastSuccess.map { " The last successful check was at \($0)." } ?? ""
                return "\(source)'s latest check was unavailable; no current source rows are loaded.\(previous)"
            }
        }
    }

    /// Builds a truthful prompt disclosure when a user selected a source but
    /// this session has no source snapshot. An empty cache must never read as
    /// a successful empty provider result.
    public static func missingSnapshot(
        latestRecord: SourceSyncLedgerRecord?,
        now: Date = .now,
        staleAfter: TimeInterval = 15 * 60
    ) -> MissingSnapshot {
        guard let latestRecord else {
            return MissingSnapshot(reason: .notChecked, lastSuccessAt: nil, isStale: false)
        }
        let reason: MissingSnapshot.Reason = switch latestRecord.outcome {
        case .success: .successfulSnapshotNotLoaded
        case .partial: .partialSnapshotNotLoaded
        case .unavailable: .latestAttemptUnavailable
        }
        return MissingSnapshot(
            reason: reason,
            lastSuccessAt: latestRecord.lastSuccessAt,
            isStale: SourceFreshness.isStale(lastSuccess: latestRecord.lastSuccessAt, now: now, staleAfter: staleAfter)
        )
    }

    public static func summary(staleSources: Set<String>, unknownSources: Set<String>) -> String? {
        let stale = staleSources.sorted()
        let unknown = unknownSources.subtracting(staleSources).sorted()
        var parts: [String] = []
        if !stale.isEmpty { parts.append("Stale source data: \(stale.joined(separator: ", ")).") }
        if !unknown.isEmpty { parts.append("Freshness unavailable: \(unknown.joined(separator: ", ")).") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
