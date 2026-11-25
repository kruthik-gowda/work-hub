import Foundation

/// Fixed, invented presentation data. Never calls scanners or provider APIs.
public enum RenderedFixtureData {
    public static func routerUsage(now: Date) -> OpenRouterLiveUsage {
        .init(profile: .init(label: "Synthetic management account", isFreeTier: nil, isManagementKey: true, lastRefreshed: now), keyLimit: nil, keyRemaining: nil, keyUsage: 1.25, keyReset: nil, keyExpiry: nil, accountCreditsRemaining: 17.20, accountCreditsRequiresManagementKey: false, accountCreditsError: nil, activity: .init(inputTokens: 42_000, outputTokens: 13_000, cachedTokens: 2_000, reasoningTokens: 1_000, requests: 18, costUSD: 1.25, models: ["Synthetic API model"]), activityRequiresManagementKey: false, activityError: nil)
    }
    public static func codexUsage(now: Date) -> AIUsageSnapshot {
        .init(schemaVersion: 1, provider: "codex", recordedAt: now, source: "Synthetic usage feed", windows: [.init(label: "Synthetic short window", usedPercent: 35, resetsAt: now.addingTimeInterval(3600))], inputTokens: 1200, outputTokens: 400, lifetimeTokens: nil)
    }
    public static func piUsage(now: Date) -> PiUsageSummary {
        .init(inputTokens: 42_000, outputTokens: 18_000, cacheReadTokens: 9_000, cacheWriteTokens: 1_000, totalTokens: 70_000, costUSD: 0.42, assistantResponses: 24, modelCount: 2, periodStart: now.addingTimeInterval(-30*86400), models: [
            .init(id: "Synthetic local model A", totalTokens: 52_000, costUSD: 0.32, reportedCostAvailable: true),
            .init(id: "Synthetic local model B", totalTokens: 18_000, costUSD: 0.10, reportedCostAvailable: true)
        ], availability: .available, sessionFilesRead: 3, unreadableSessionFiles: 0, incompleteSessionFiles: 0, reportedCostAvailable: true)
    }
    public static func inventory(root: URL, now: Date) -> WorkstationSnapshot {
        .init(operatingSystem: "Synthetic macOS", architecture: "Synthetic Apple silicon", memory: "24 GB · synthetic", applications: [
            .init(id: "fixture:editor", name: "Synthetic Editor", version: "1.0", category: .development),
            .init(id: "fixture:chat", name: "Synthetic Chat", version: "2.0", category: .communication)
        ], aiCommandLineTools: [.init(id: "fixture-cli", name: "Synthetic CLI", command: "fixture-cli", path: "/synthetic/bin/fixture-cli")], piUsage: piUsage(now: now), repositories: .init(count: 4, status: "Four invented repositories; no folder scan"), repositoryRoot: root.appendingPathComponent("synthetic-repositories"), refreshedAt: now)
    }
}
