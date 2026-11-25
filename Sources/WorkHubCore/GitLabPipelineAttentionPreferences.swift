import Foundation

public struct GitLabPipelineAttentionPreferences: Equatable, Sendable {
    public static let queuedMinutesKey = "gitLabPipelineQueuedAttentionMinutes"
    public static let runningMinutesKey = "gitLabPipelineRunningAttentionMinutes"
    public static let defaultQueuedMinutes = 5
    public static let defaultRunningMinutes = 15
    public static let minimumMinutes = 1
    public static let maximumMinutes = 180

    public let queuedMinutes: Int
    public let runningMinutes: Int

    public init(queuedMinutes: Int = defaultQueuedMinutes, runningMinutes: Int = defaultRunningMinutes) {
        self.queuedMinutes = Self.clamp(queuedMinutes)
        self.runningMinutes = Self.clamp(runningMinutes)
    }

    public var queuedDelaySeconds: Int { queuedMinutes * 60 }
    public var runningDurationSeconds: Int { runningMinutes * 60 }

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        Self(
            queuedMinutes: defaults.object(forKey: queuedMinutesKey) as? Int ?? defaultQueuedMinutes,
            runningMinutes: defaults.object(forKey: runningMinutesKey) as? Int ?? defaultRunningMinutes
        )
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(queuedMinutes, forKey: Self.queuedMinutesKey)
        defaults.set(runningMinutes, forKey: Self.runningMinutesKey)
    }

    private static func clamp(_ value: Int) -> Int {
        min(max(value, minimumMinutes), maximumMinutes)
    }
}
