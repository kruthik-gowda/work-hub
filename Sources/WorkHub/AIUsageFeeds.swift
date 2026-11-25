import AppKit
import SwiftUI
import WorkHubCore

@MainActor
final class AIUsageFeeds: ObservableObject {
    static let shared = AIUsageFeeds()
    private let isolated: Bool
    init(isolated: Bool = false) { self.isolated = isolated; if isolated { status = "Synthetic fixture · usage files and signed-in CLIs are not read." } }
    @Published var snapshots: [String: AIUsageSnapshot] = [:]
    @Published var status = "No provider usage refresh requested in this session. Feed files are checked locally."
    @Published var errors: [String: String] = [:]
    @Published var busy = false
    func reload() {
        guard !isolated else { return }
        for provider in ["codex", "claude"] {
            let url = AIUsageSnapshot.fileURL(provider: provider)
            guard FileManager.default.fileExists(atPath: url.path) else { snapshots[provider] = nil; errors[provider] = nil; continue }
            do {
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                guard (attributes[.size] as? Int ?? 0) <= 32_768 else { throw AIUsageSnapshot.SnapshotError.invalid }
                snapshots[provider] = try AIUsageSnapshot.decode(PrivateLocalStorage.readData(at: url), expectedProvider: provider)
                errors[provider] = nil
            } catch { snapshots[provider] = nil; errors[provider] = error.localizedDescription }
        }
    }
    func readCodex() {
        guard !isolated else { return }
        guard !busy else { return }
        guard !NetworkAccessPolicy.isOfflineOnly else { status = "Offline mode is on. No Codex request was started."; return }
        let alert = NSAlert()
        alert.messageText = "Read usage from your signed-in Codex CLI?"
        alert.informativeText = "Work Hub will start the installed Codex app-server and call only account/rateLimits/read and account/usage/read. Codex uses its existing default account and makes its own provider requests. No thread, prompt, generation, login, account change or reset-credit action is started. Work Hub never reads Codex credentials or conversations. Only usage numbers and timestamps are saved locally."
        alert.addButton(withTitle: "Read usage"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let candidates = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/codex").path]
        guard let executable = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
              let script = Bundle.main.url(forResource: "workhub-usage-feed", withExtension: "py") else {
            status = "A supported Codex CLI and packaged usage helper are required. No credentials were read."; return
        }
        busy = true; status = "Reading the explicitly authorized Codex account metrics…"
        Task {
            let success = await Task.detached(priority: .utility) {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                process.arguments = [script.path, "--codex", executable]
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                let environment = ProcessInfo.processInfo.environment
                process.environment = environment.filter { ["HOME", "PATH", "USER", "TMPDIR", "LANG"].contains($0.key) }
                do {
                    try process.run()
                    let deadline = Date.now.addingTimeInterval(80)
                    while process.isRunning && Date.now < deadline { try await Task.sleep(for: .milliseconds(100)) }
                    if process.isRunning { process.terminate(); return false }
                    return process.terminationStatus == 0
                } catch { return false }
            }.value
            busy = false
            status = success ? "Codex metrics updated. Missing fields remain unavailable." : "Codex usage unavailable. Check the CLI's supported version and sign-in; no account was changed."
            reload()
        }
    }
    func showClaudeSetup() {
        guard !isolated else { return }
        let script = Bundle.main.url(forResource: "workhub-usage-feed", withExtension: "py")?.path ?? "<packaged helper unavailable>"
        let alert = NSAlert()
        alert.messageText = "Connect Claude Code's supported status-line feed"
        alert.informativeText = "Configure this command in Claude Code's statusLine settings yourself, or integrate it with your existing status-line script:\n\n/usr/bin/python3 \"\(script)\"\n\nThe helper reads Claude's status-line JSON on stdin and saves only allowance percentages/reset times and current-session input/output token counts to Work Hub. It does not read transcript paths, credentials, messages or browser storage. No network request is made by this helper. Existing status-line settings are not changed automatically. Values arrive after a Claude response; each limit may be absent. A session's token total is not your account-wide quota."
        alert.addButton(withTitle: "Done")
        alert.addButton(withTitle: "Copy setup command")
        if alert.runModal() == .alertSecondButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("/usr/bin/python3 \""+script+"\"", forType: .string)
        }
    }
}

struct AIUsageFeedsView: View {
    var provider: String? = nil
    private var providers: [String] { provider.map { [$0] } ?? ["codex", "claude"] }
    @ObservedObject private var feeds: AIUsageFeeds
    init(provider: String? = nil, feeds: AIUsageFeeds = .shared) { self.provider = provider; _feeds = ObservedObject(wrappedValue: feeds) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(provider == "codex" ? "Codex usage" : (provider == "claude" ? "Claude Code usage" : "Codex & Claude usage"), systemImage: "chart.bar.xaxis").font(.title3).fontWeight(.semibold)
            Text("Supported usage feeds only. Allowance percentages, recorded tokens and API billing stay separate.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(providers, id: \.self) { provider in
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(provider == "codex" ? "Codex" : "Claude Code").font(.headline)
                        Spacer()
                        if provider == "codex" { Button(feeds.busy ? "Reading…" : "Read Codex usage…", action: feeds.readCodex).disabled(feeds.busy) }
                        else { Button("Set up usage feed…", action: feeds.showClaudeSetup) }
                    }
                    if let value = feeds.snapshots[provider] {
                        Text(value.source+" · "+value.recordedAt.formatted(date: .abbreviated, time: .shortened)+(value.isStale() ? " · Stale; refresh the source" : "")).font(.caption).foregroundStyle(value.isStale() ? .orange : .secondary)
                        ForEach(Array(value.windows.enumerated()), id: \.offset) { _, window in
                            VStack(alignment: .leading, spacing: 3) {
                                let allowance = UsagePresentation.allowance(window, snapshot: value)
                                Text(window.label+" · "+allowance.label)
                                if let remaining = allowance.remainingPercent { Text(remaining.formatted(.number.precision(.fractionLength(0...1)))+"% reported remaining").fontWeight(.medium) }
                                else { Text("Last recorded used: "+allowance.usedPercent.formatted(.number.precision(.fractionLength(0...1)))+"% · not a current remaining value").font(.caption).foregroundStyle(.secondary) }
                                if allowance.state != .expired { ProgressView(value: allowance.usedPercent, total: 100).tint(allowance.state == .stale ? Color.gray : (allowance.usedPercent >= 90 ? .orange : .accentColor)) }
                                if let reset = window.resetsAt { Text("Reported reset: "+reset.formatted()).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        if value.windows.isEmpty { Text("Allowance remaining is unavailable from this feed.").foregroundStyle(.secondary) }
                        if let input = value.inputTokens { Text("Recorded session input tokens: "+WorkHubDisplayFormatting.count(input)).font(.caption) }
                        if let output = value.outputTokens { Text("Recorded session output tokens: "+WorkHubDisplayFormatting.count(output)).font(.caption) }
                        if let lifetime = value.lifetimeTokens { Text("Account-reported lifetime tokens: "+WorkHubDisplayFormatting.count(lifetime)+" · not a remaining-token budget").font(.caption) }
                    } else { Text("No valid feed · usage and remaining allowance unavailable").foregroundStyle(.secondary) }
                    if let error = feeds.errors[provider] { Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
                }.padding(12).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 9))
            }
            Button("Refresh local usage feeds", action: feeds.reload)
            Text(feeds.status).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true).onAppear(perform: feeds.reload)
    }
}
