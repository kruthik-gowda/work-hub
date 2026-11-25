import Foundation

public struct InstalledApplication: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let version: String?
    public let category: ApplicationCategory

    public enum ApplicationCategory: String, Sendable {
        case ai = "AI tools"
        case development = "Development"
        case communication = "Communication"
        case other = "Other apps"

        public static var allCases: [Self] { [.ai, .development, .communication, .other] }
    }
}

public struct RepositoryScanResult: Equatable, Sendable {
    public let count: Int?
    public let status: String

    public var isAvailable: Bool { count != nil }
}

public enum LocalInventoryScanner {
    public static var defaultApplicationRoots: [URL] {
        [URL(fileURLWithPath: "/Applications"),
         FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications")]
    }

    public static func installedApplications(in roots: [URL] = defaultApplicationRoots) -> [InstalledApplication] {
        roots
            .flatMap(appURLs(in:))
            .reduce(into: [String: InstalledApplication]()) { result, appURL in
                guard let bundle = Bundle(url: appURL) else { return }
                let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? appURL.deletingPathExtension().lastPathComponent
                let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                result[name] = result[name] ?? InstalledApplication(
                    id: appURL.path,
                    name: name,
                    version: version,
                    category: category(for: name)
                )
            }
            .values
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func repositories(in root: URL) -> RepositoryScanResult {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return RepositoryScanResult(count: nil, status: "Folder unavailable or unreadable")
        }

        let count = urls.reduce(into: 0) { total, url in
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return }
            if FileManager.default.fileExists(atPath: url.appending(path: ".git").path) { total += 1 }
        }
        return RepositoryScanResult(count: count, status: "Scanned first-level folders only")
    }

    public static func category(for name: String) -> InstalledApplication.ApplicationCategory {
        let value = name.lowercased()
        if ["chatgpt", "claude", "codex", "ollama", "lm studio"].contains(where: value.contains) { return .ai }
        if ["cursor", "visual studio code", "xcode", "docker", "terminal", "iterm"].contains(where: value.contains) { return .development }
        if ["slack", "teams", "discord", "zoom", "outlook"].contains(where: value.contains) { return .communication }
        return .other
    }

    private static func appURLs(in root: URL) -> [URL] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return urls.filter { $0.pathExtension == "app" }
    }
}

public struct WorkstationSnapshot: Sendable {
    public let operatingSystem: String
    public let architecture: String
    public let memory: String
    public let applications: [InstalledApplication]
    public let aiCommandLineTools: [DetectedAITool]
    public let piUsage: PiUsageSummary
    public let repositories: RepositoryScanResult
    public let repositoryRoot: URL
    public let refreshedAt: Date

    public static func load(repositoryRoot: URL, applicationRoots: [URL] = LocalInventoryScanner.defaultApplicationRoots) -> WorkstationSnapshot {
        WorkstationSnapshot(
            operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
            architecture: architectureName,
            memory: ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory),
            applications: LocalInventoryScanner.installedApplications(in: applicationRoots),
            aiCommandLineTools: AIToolScanner.installedTools(),
            piUsage: AIToolScanner.piUsage(),
            repositories: LocalInventoryScanner.repositories(in: repositoryRoot),
            repositoryRoot: repositoryRoot,
            refreshedAt: Date()
        )
    }

    private static var architectureName: String {
        #if arch(arm64)
        "Apple silicon"
        #elseif arch(x86_64)
        "Intel"
        #else
        "Unknown architecture"
        #endif
    }
}
