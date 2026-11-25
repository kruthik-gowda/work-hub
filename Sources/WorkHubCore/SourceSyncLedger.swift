import Foundation

/// Minimal local refresh history. It stores only a fixed source label,
/// timestamps, and an outcome; provider content and error text are excluded.
public struct SourceSyncLedgerRecord: Codable, Equatable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        case success
        case partial
        case unavailable
    }

    public let source: String
    public let attemptedAt: Date
    public let lastSuccessAt: Date?
    public let outcome: Outcome
    public var requiresAttention: Bool { outcome != .success }

    public init(source: String, attemptedAt: Date, lastSuccessAt: Date?, outcome: Outcome) {
        self.source = source
        self.attemptedAt = attemptedAt
        self.lastSuccessAt = lastSuccessAt
        self.outcome = outcome
    }
}

public struct SourceSyncLedger: Sendable {
    public static let allowedSources: Set<String> = [
        "GitLab", "GitHub", "Slack", "Slack membership", "Slack mentions",
        "Rootly", "Rootly incidents", "GitLab security reports", "Gmail", "OpenRouter", "Calendar", "Google Calendar"
    ]

    public let fileURL: URL

    public init(fileURL: URL) { self.fileURL = fileURL }

    public static func applicationStore(fileManager: FileManager = .default) -> SourceSyncLedger {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appending(path: "Library/Application Support")
        return SourceSyncLedger(fileURL: support.appending(path: "WorkHub/source-sync-ledger.json"))
    }

    /// Refreshes remain usable if local bookkeeping fails; status text contains
    /// no provider response and is never used to replace connector errors.
    public static func recordBestEffort(source: String, outcome: SourceSyncLedgerRecord.Outcome, at date: Date = .now) {
        try? applicationStore().record(source: source, outcome: outcome, at: date)
    }

    /// Returns the most recent refresh belonging to a currently connected
    /// provider. Some ledger labels describe a feature within a connector
    /// rather than the connector itself (for example, GitLab security reports).
    public static func latestRecord(
        forConnectedSources connectedSources: Set<String>,
        from records: [SourceSyncLedgerRecord]
    ) -> SourceSyncLedgerRecord? {
        connectedRecords(forConnectedSources: connectedSources, from: records)
            .max { $0.attemptedAt < $1.attemptedAt }
    }

    /// Includes exact feature selections and parent-connector selections so
    /// Overview and the menu-bar panel use the same source association rules.
    public static func connectedRecords(
        forConnectedSources connectedSources: Set<String>,
        from records: [SourceSyncLedgerRecord]
    ) -> [SourceSyncLedgerRecord] {
        records.filter { record in
            let connector = switch record.source {
            case "GitLab security reports": "GitLab"
            case "Slack membership", "Slack mentions": "Slack"
            case "Rootly incidents": "Rootly"
            default: record.source
            }
            return connectedSources.contains(record.source) || connectedSources.contains(connector)
        }
    }

    /// Builds a compact, per-scope freshness summary for surfaces that need to
    /// show more than the single most recent provider check. Scope names are
    /// the fixed ledger labels chosen by the app, never provider supplied text.
    public static func healthSummary(
        forConfiguredSources configuredSources: Set<String>,
        records: [SourceSyncLedgerRecord]?,
        staleAfter: TimeInterval,
        now: Date = .now
    ) -> String {
        guard !configuredSources.isEmpty else { return "No connected source checks yet" }
        guard let records else { return "Local refresh history unavailable · \(configuredSources.count) configured source scopes" }

        var fresh: [String] = []
        var attention: [String] = []
        var unchecked: [String] = []
        for source in configuredSources.sorted() {
            guard let record = records.first(where: { $0.source == source }) else {
                unchecked.append(source)
                continue
            }
            let lastSuccessIsStale = SourceFreshness.isStale(
                lastSuccess: record.lastSuccessAt,
                now: now,
                staleAfter: staleAfter
            )
            switch record.outcome {
            case .success:
                guard record.lastSuccessAt != nil else {
                    attention.append("\(source) freshness unknown")
                    continue
                }
                if lastSuccessIsStale { attention.append("\(source) stale") }
                else { fresh.append(source) }
            case .partial:
                attention.append("\(source) partial\(lastSuccessIsStale ? " · prior data stale" : "")")
            case .unavailable:
                let priorState = record.lastSuccessAt == nil ? " · no successful check" : (lastSuccessIsStale ? " · prior data stale" : "")
                attention.append("\(source) unavailable\(priorState)")
            }
        }

        return [
            fresh.isEmpty ? nil : "Fresh · \(fresh.joined(separator: ", "))",
            attention.isEmpty ? nil : "Needs attention · \(attention.joined(separator: ", "))",
            unchecked.isEmpty ? nil : "Not checked · \(unchecked.joined(separator: ", "))"
        ].compactMap { $0 }.joined(separator: "\n")
    }

    public func load() throws -> [SourceSyncLedgerRecord] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let records = try JSONDecoder().decode([SourceSyncLedgerRecord].self, from: PrivateLocalStorage.readData(at: fileURL))
        guard records.count <= Self.allowedSources.count,
              records.allSatisfy({ Self.allowedSources.contains($0.source) }),
              Set(records.map(\.source)).count == records.count else {
            throw SourceSyncLedgerError.invalidState
        }
        return records.sorted { $0.attemptedAt > $1.attemptedAt }
    }

    public func record(source: String, outcome: SourceSyncLedgerRecord.Outcome, at date: Date = .now) throws {
        guard Self.allowedSources.contains(source) else { throw SourceSyncLedgerError.invalidSource }
        var records = try load()
        let previous = records.first(where: { $0.source == source })
        let successAt = outcome == .unavailable ? previous?.lastSuccessAt : date
        let updated = SourceSyncLedgerRecord(source: source, attemptedAt: date, lastSuccessAt: successAt, outcome: outcome)
        records.removeAll { $0.source == source }
        records.append(updated)
        records.sort { $0.attemptedAt > $1.attemptedAt }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try PrivateLocalStorage.writeData(encoder.encode(records), to: fileURL)
    }
}

public enum SourceSyncLedgerError: Error, Equatable {
    case invalidSource
    case invalidState
}
