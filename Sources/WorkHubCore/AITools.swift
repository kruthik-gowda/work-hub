import Foundation

public struct DetectedAITool: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let command: String
    public let path: String
}

public struct PiUsageSummary: Equatable, Sendable {
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWriteTokens: Int
    public let totalTokens: Int
    public let costUSD: Double
    public let assistantResponses: Int
    public let modelCount: Int
    public let periodStart: Date
    public let models: [PiModelUsage]
    public let availability: PiUsageAvailability
    public let sessionFilesRead: Int
    public let unreadableSessionFiles: Int
    public let incompleteSessionFiles: Int
    public let reportedCostAvailable: Bool

    public static let empty = PiUsageSummary(
        inputTokens: 0, outputTokens: 0, cacheReadTokens: 0, cacheWriteTokens: 0,
        totalTokens: 0, costUSD: 0, assistantResponses: 0, modelCount: 0,
        periodStart: Date(), models: [], availability: .unavailable,
        sessionFilesRead: 0, unreadableSessionFiles: 0, incompleteSessionFiles: 0, reportedCostAvailable: false
    )
}

public enum PiUsageAvailability: Equatable, Sendable {
    case unavailable
    case noSessionFiles
    case noUsageInPeriod
    case available
    case partial(incompleteFiles: Int)
}

public struct PiModelUsage: Identifiable, Equatable, Sendable {
    public let id: String
    public let totalTokens: Int
    public let costUSD: Double
    public let reportedCostAvailable: Bool
}

public enum AIToolScanner {
    private static let commands: [(command: String, name: String)] = [
        ("pi", "Pi"),
        ("ollama", "Ollama local runtime"),
        ("opencode", "OpenCode"),
        ("codex", "Codex CLI"),
        ("claude", "Claude Code"),
        ("gemini", "Gemini CLI"),
        ("aider", "Aider"),
        ("amp", "Amp CLI"),
        ("cursor-agent", "Cursor Agent"),
        ("sensei", "Sensei MR/PR reviewer")
    ]

    public static func installedTools(
        path: String? = ProcessInfo.processInfo.environment["PATH"],
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [DetectedAITool] {
        let fileManager = FileManager.default
        var directories = (path ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0), isDirectory: true) }
        directories += [
            home.appending(path: ".local/bin", directoryHint: .isDirectory),
            home.appending(path: ".bun/bin", directoryHint: .isDirectory),
            URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true),
            URL(fileURLWithPath: "/usr/local/bin", isDirectory: true)
        ]
        let nvmRoot = home.appending(path: ".nvm/versions/node", directoryHint: .isDirectory)
        if let versions = try? fileManager.contentsOfDirectory(at: nvmRoot, includingPropertiesForKeys: [.isDirectoryKey]) {
            directories += versions.map { $0.appending(path: "bin", directoryHint: .isDirectory) }
        }

        var results: [DetectedAITool] = []
        for item in commands {
            guard let executable = directories
                .map({ $0.appending(path: item.command) })
                .first(where: { fileManager.isExecutableFile(atPath: $0.path) }) else { continue }
            results.append(DetectedAITool(
                id: item.command,
                name: item.name,
                command: item.command,
                path: executable.path
            ))
        }
        return results
    }

    /// Reads only Pi session type, provider/model, timestamps, and reported usage.
    /// Prompt text, assistant content, and tool arguments are not decoded or retained.
    public static func piUsage(
        since periodStart: Date = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date(),
        agentDirectory: URL? = nil
    ) -> PiUsageSummary {
        let environment = ProcessInfo.processInfo.environment
        let root = agentDirectory
            ?? environment["PI_CODING_AGENT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".pi/agent", directoryHint: .isDirectory)
        let sessions = root.appending(path: "sessions", directoryHint: .isDirectory)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: sessions.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return PiUsageSummary(inputTokens: 0, outputTokens: 0, cacheReadTokens: 0, cacheWriteTokens: 0, totalTokens: 0, costUSD: 0, assistantResponses: 0, modelCount: 0, periodStart: periodStart, models: [], availability: .unavailable, sessionFilesRead: 0, unreadableSessionFiles: 0, incompleteSessionFiles: 0, reportedCostAvailable: false)
        }
        guard let enumerator = FileManager.default.enumerator(at: sessions, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return PiUsageSummary(inputTokens: 0, outputTokens: 0, cacheReadTokens: 0, cacheWriteTokens: 0, totalTokens: 0, costUSD: 0, assistantResponses: 0, modelCount: 0, periodStart: periodStart, models: [], availability: .unavailable, sessionFilesRead: 0, unreadableSessionFiles: 0, incompleteSessionFiles: 0, reportedCostAvailable: false)
        }

        var totals = UsageTotals()
        var seen = Set<String>()
        var sessionFilesRead = 0
        var unreadableSessionFiles = 0
        var incompleteSessionFiles = 0
        for case let url as URL in enumerator where url.pathExtension == "jsonl" {
            var fileHasMalformedRecords = false
            let fileWasRead = forEachJSONLine(at: url) { line in
                guard let record = try? JSONDecoder().decode(PiUsageRecord.self, from: line) else {
                    fileHasMalformedRecords = true
                    return
                }
                let isAssistantUsage = record.type == "message" && record.message?.role == "assistant"
                let isAuxiliaryUsage = ["usage", "compaction", "branch_summary"].contains(record.type ?? "")
                guard isAssistantUsage || isAuxiliaryUsage else { return }
                guard let timestamp = record.timestamp.flatMap(parseDate),
                      let usage = record.message?.usage ?? record.usage,
                      let provider = record.provider ?? record.message?.provider,
                      let model = record.model ?? record.message?.model else {
                    fileHasMalformedRecords = true
                    return
                }
                guard timestamp >= periodStart else { return }
                if let id = record.id, !seen.insert(id).inserted { return }

                let key = "\(provider)/\(model)"
                var modelTotals = totals.byModel[key, default: UsageTotals.Model()]
                modelTotals.add(usage, assistantResponse: isAssistantUsage)
                totals.byModel[key] = modelTotals
            }
            if fileWasRead {
                sessionFilesRead += 1
                if fileHasMalformedRecords { incompleteSessionFiles += 1 }
            } else {
                unreadableSessionFiles += 1
                incompleteSessionFiles += 1
            }
        }
        for value in totals.byModel.values { totals.add(value) }
        let availability: PiUsageAvailability
        if incompleteSessionFiles > 0 {
            availability = .partial(incompleteFiles: incompleteSessionFiles)
        } else if sessionFilesRead == 0 {
            availability = .noSessionFiles
        } else if totals.byModel.isEmpty {
            availability = .noUsageInPeriod
        } else {
            availability = .available
        }
        return PiUsageSummary(
            inputTokens: totals.input,
            outputTokens: totals.output,
            cacheReadTokens: totals.cacheRead,
            cacheWriteTokens: totals.cacheWrite,
            totalTokens: totals.total,
            costUSD: totals.cost,
            assistantResponses: totals.responses,
            modelCount: totals.byModel.count,
            periodStart: periodStart,
            models: totals.byModel.map { PiModelUsage(id: $0.key, totalTokens: $0.value.total, costUSD: $0.value.cost, reportedCostAvailable: $0.value.costEntries > 0) }
                .sorted { $0.totalTokens > $1.totalTokens },
            availability: availability,
            sessionFilesRead: sessionFilesRead,
            unreadableSessionFiles: unreadableSessionFiles,
            incompleteSessionFiles: incompleteSessionFiles,
            reportedCostAvailable: totals.costEntries > 0
        )
    }

    private static func parseDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let standard = ISO8601DateFormatter()
        return standard.date(from: value)
    }

    @discardableResult
    private static func forEachJSONLine(at url: URL, consume: (Data) -> Void) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        var buffer = Data()
        do {
            while let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: 0x0A) {
                    let line = Data(buffer[..<newline])
                    if !line.isEmpty { consume(line) }
                    buffer = Data(buffer[buffer.index(after: newline)...])
                }
            }
            if !buffer.isEmpty { consume(buffer) }
            return true
        } catch { return false }
    }
}

private struct PiUsageRecord: Decodable {
    let id: String?
    let type: String?
    let timestamp: String?
    let provider: String?
    let model: String?
    let message: Message?
    let usage: Usage?

    struct Message: Decodable {
        let role: String?
        let provider: String?
        let model: String?
        let usage: Usage?
    }

    struct Usage: Decodable {
        let input: Int?
        let output: Int?
        let cacheRead: Int?
        let cacheWrite: Int?
        let totalTokens: Int?
        let cost: Cost?
        struct Cost: Decodable { let total: Double? }
    }
}

private struct UsageTotals {
    struct Model {
        var input = 0
        var output = 0
        var cacheRead = 0
        var cacheWrite = 0
        var total = 0
        var cost = 0.0
        var responses = 0
        var costEntries = 0

        mutating func add(_ usage: PiUsageRecord.Usage, assistantResponse: Bool) {
            let input = usage.input ?? 0
            let output = usage.output ?? 0
            let cacheRead = usage.cacheRead ?? 0
            let cacheWrite = usage.cacheWrite ?? 0
            self.input += input
            self.output += output
            self.cacheRead += cacheRead
            self.cacheWrite += cacheWrite
            self.total += usage.totalTokens ?? (input + output + cacheRead + cacheWrite)
            self.cost += usage.cost?.total ?? 0
            if usage.cost?.total != nil { costEntries += 1 }
            if assistantResponse { responses += 1 }
        }
    }

    var byModel: [String: Model] = [:]
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite = 0
    var total = 0
    var cost = 0.0
    var responses = 0
    var costEntries = 0

    mutating func add(_ value: Model) {
        input += value.input
        output += value.output
        cacheRead += value.cacheRead
        cacheWrite += value.cacheWrite
        total += value.total
        cost += value.cost
        responses += value.responses
        costEntries += value.costEntries
    }
}
