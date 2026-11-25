import Darwin
import Foundation

public enum LocalTaskDraftRunner {
    public static func run(piPath: String, model: String, prompt: String, timeout: TimeInterval = 90) throws -> [DailyTaskDraft] {
        guard isSafeModelName(model) else { throw LocalTaskDraftRunnerError.invalidModel }
        let fileManager = FileManager.default
        let workingDirectory = fileManager.temporaryDirectory.appending(path: "WorkHub-TaskDraft-\(UUID().uuidString)", directoryHint: .isDirectory)
        let isolatedHome = workingDirectory.appending(path: "home", directoryHint: .isDirectory)
        let isolatedAgent = workingDirectory.appending(path: "pi-agent", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: isolatedHome, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fileManager.createDirectory(at: isolatedAgent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fileManager.removeItem(at: workingDirectory) }

        // Pi no longer bundles an Ollama provider. Configure the one selected
        // model in this disposable agent directory; never read or modify the
        // user's Pi models.json or auth.json.
        let modelsConfiguration: [String: Any] = [
            "$schema": "https://pi.dev/schemas/models.schema.json",
            "providers": [
                "ollama": [
                    "baseUrl": "http://127.0.0.1:11434/v1",
                    "api": "openai-completions",
                    "apiKey": "ollama",
                    "models": [[
                        "id": model,
                        "name": model,
                        "contextWindow": 8_192,
                        "maxTokens": 768,
                        "samplingParams": ["temperature": 0.0]
                    ]]
                ]
            ]
        ]
        let modelsConfigurationURL = isolatedAgent.appending(path: "models.json")
        let modelsData = try JSONSerialization.data(withJSONObject: modelsConfiguration, options: [.sortedKeys])
        try modelsData.write(to: modelsConfigurationURL, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: modelsConfigurationURL.path)

        let promptURL = workingDirectory.appending(path: "prompt.txt")
        let outputURL = workingDirectory.appending(path: "output.txt")
        let errorURL = workingDirectory.appending(path: "error.txt")
        try Data(prompt.utf8).write(to: promptURL, options: .atomic)
        guard fileManager.createFile(atPath: outputURL.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              fileManager.createFile(atPath: errorURL.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw LocalTaskDraftRunnerError.couldNotStart
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: piPath)
        process.arguments = [
            "--print", "--mode", "text",
            "--provider", "ollama", "--model", model,
            "--no-session", "--no-tools", "--no-mcp", "--no-extensions",
            "--no-skills", "--no-context-files", "--no-approve",
            "@\(promptURL.path)"
        ]
        let executableDirectory = URL(fileURLWithPath: piPath).deletingLastPathComponent().path
        process.environment = [
            "HOME": isolatedHome.path,
            "PATH": [executableDirectory, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"].joined(separator: ":"),
            "TMPDIR": workingDirectory.path,
            "PI_CODING_AGENT_DIR": isolatedAgent.path,
            "OLLAMA_HOST": "http://127.0.0.1:11434",
            "NO_COLOR": "1",
            "CI": "1"
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = try FileHandle(forWritingTo: outputURL)
        process.standardError = try FileHandle(forWritingTo: errorURL)
        do { try process.run() }
        catch { throw LocalTaskDraftRunnerError.couldNotStart }

        let startedAt = Date()
        var exceededOutputLimit = false
        while process.isRunning && Date().timeIntervalSince(startedAt) < timeout {
            if let attributes = try? fileManager.attributesOfItem(atPath: outputURL.path),
               (attributes[.size] as? NSNumber)?.intValue ?? 0 > 64_000 {
                exceededOutputLimit = true
                _ = Darwin.kill(process.processIdentifier, SIGTERM)
                break
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        if process.isRunning && !exceededOutputLimit {
            _ = Darwin.kill(process.processIdentifier, SIGTERM)
            let terminationStart = Date()
            while process.isRunning && Date().timeIntervalSince(terminationStart) < 2 {
                Thread.sleep(forTimeInterval: 0.1)
            }
            if process.isRunning { _ = Darwin.kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            throw LocalTaskDraftRunnerError.timedOut
        }
        if process.isRunning {
            let terminationStart = Date()
            while process.isRunning && Date().timeIntervalSince(terminationStart) < 2 {
                Thread.sleep(forTimeInterval: 0.1)
            }
            if process.isRunning { _ = Darwin.kill(process.processIdentifier, SIGKILL) }
        }
        process.waitUntilExit()
        if exceededOutputLimit { throw LocalTaskDraftRunnerError.outputTooLarge }

        let attributes = try fileManager.attributesOfItem(atPath: outputURL.path)
        guard (attributes[.size] as? NSNumber)?.intValue ?? 0 <= 64_000 else {
            throw LocalTaskDraftRunnerError.outputTooLarge
        }
        guard process.terminationStatus == 0 else { throw LocalTaskDraftRunnerError.localModelUnavailable(exitCode: process.terminationStatus) }
        let response = try String(contentsOf: outputURL, encoding: .utf8)
        let drafts = try DailyTaskDrafting.parse(response)
        guard !drafts.isEmpty else { throw LocalTaskDraftRunnerError.noTasksSuggested }
        return drafts
    }

    private static func isSafeModelName(_ model: String) -> Bool {
        guard !model.isEmpty, model.count <= 100, !model.hasPrefix("-"),
              !LocalOllamaModelCatalog.isCloudModelName(model) else { return false }
        return model.utf8.allSatisfy { byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || [43, 45, 46, 47, 58, 95].contains(byte)
        }
    }
}

public enum LocalTaskDraftRunnerError: LocalizedError {
    case invalidModel
    case couldNotStart
    case timedOut
    case outputTooLarge
    case localModelUnavailable(exitCode: Int32)
    case noTasksSuggested

    public var errorDescription: String? {
        switch self {
        case .invalidModel: "Choose an installed local Ollama model. Work Hub does not send task context to cloud models."
        case .couldNotStart: "Work Hub could not start the Pi task-drafting command."
        case .timedOut: "The local model did not finish within 90 seconds."
        case .outputTooLarge: "The local model returned too much text to review safely."
        case .localModelUnavailable(_): "Pi could not complete a request to the local Ollama service. Check that Ollama is running and the model is installed."
        case .noTasksSuggested: "No tasks were suggested. Add a specific focus or select work items to plan."
        }
    }
}

public enum LocalTaskDraftRunnerErrorMessage: LocalizedError {
    case runnerMissing
    case noContext

    public var errorDescription: String? {
        switch self {
        case .runnerMissing: "Install Pi CLI with local Ollama before drafting tasks. Work Hub does not install or configure CLIs automatically."
        case .noContext: "Add a non-email Today task or enter a focus. Gmail-linked task text stays out of local AI drafts."
        }
    }
}
