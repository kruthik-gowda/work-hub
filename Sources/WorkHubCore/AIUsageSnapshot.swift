import Foundation

/// A deliberately small export contract, not a conversation or credential reader.
public struct AIUsageSnapshot: Codable, Equatable, Sendable {
    public struct Window: Codable, Equatable, Sendable {
        public let label: String
        public let usedPercent: Double
        public let resetsAt: Date?
        public var remainingPercent: Double { 100 - usedPercent }
    }
    public let schemaVersion: Int
    public let provider: String
    public let recordedAt: Date
    public let source: String
    public let windows: [Window]
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let lifetimeTokens: Int?
    public static func decode(_ data: Data, expectedProvider: String, now: Date = .now) throws -> Self {
        guard data.count <= 32_768 else { throw SnapshotError.invalid }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let result = try decoder.decode(Self.self, from: data)
        guard result.schemaVersion == 1, ["codex", "claude"].contains(expectedProvider), result.provider == expectedProvider,
              result.recordedAt <= now.addingTimeInterval(60), result.source.count <= 80,
              result.windows.count <= 8, result.windows.allSatisfy({ (0...100).contains($0.usedPercent) && $0.usedPercent.isFinite && !$0.label.isEmpty && $0.label.count <= 100 }),
              [result.inputTokens, result.outputTokens, result.lifetimeTokens].allSatisfy({ $0 == nil || $0! >= 0 }) else { throw SnapshotError.invalid }
        return result
    }
    public func isStale(now: Date = .now) -> Bool { now.timeIntervalSince(recordedAt) > 15 * 60 }
    public enum SnapshotError: LocalizedError {
        case invalid
        public var errorDescription: String? { "This usage snapshot is invalid or belongs to another provider. Existing data was left unchanged." }
    }
    public static func fileURL(provider: String) -> URL {
        DailyTaskStore.applicationStore().fileURL.deletingLastPathComponent().appendingPathComponent("usage-\(provider).json")
    }
}
