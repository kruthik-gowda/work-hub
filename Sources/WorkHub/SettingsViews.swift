import AppKit
import SwiftUI
import WorkHubCore

private typealias SettingsState<Value> = SwiftUI.State<Value>

enum NativeSettingsSection: String, CaseIterable, Identifiable {
    case general = "General", connections = "Connections", models = "Local models", attention = "Attention", privacy = "Privacy & retention", tools = "Tools", help = "Help"
    var id: String { rawValue }
    var symbol: String {
        switch self { case .general: "slider.horizontal.3"; case .connections: "link"; case .models: "cpu"; case .attention: "bell"; case .privacy: "hand.raised"; case .tools: "hammer"; case .help: "questionmark.circle" }
    }
}

@MainActor
final class LocalModelReadiness: ObservableObject {
    private let isolated: Bool
    init(isolated: Bool = false) { self.isolated = isolated; if isolated { result = "Synthetic fixture · local model discovery and inference are disabled." } }
    @Published var busy = false
    @Published var result = "Choose Check Ollama to inspect installed local model names. No work context is sent."
    @Published var models: [String] = []
    func check() {
        guard !isolated else { return }
        guard !busy else { return }
        busy = true; result = "Checking the approved 127.0.0.1 Ollama endpoint…"
        Task {
            defer { busy = false }
            do { models = try await LocalOllamaModelCatalog.load(); result = "\(models.count) installed local model(s) available. Cloud-tagged entries are excluded." }
            catch { models = []; result = error.localizedDescription }
        }
    }
}

struct NativeSettingsView: View {
    @ObservedObject var model: NativeWorkflowModel
    @StateObject private var localModels: LocalModelReadiness
    @StateObject private var installation: LocalModelSetup
    @ObservedObject private var followUps: FollowUpNotifications
    @SettingsState private var sourceRequestBusy = false
    @SettingsState private var sourceResult = "Source alerts are optional and use generic notification text by default."
    @AppStorage(OverviewAutoRefreshPreferences.enabledKey) private var autoRefresh = OverviewAutoRefreshPreferences.defaultEnabled
    @AppStorage(OverviewAutoRefreshPreferences.intervalMinutesKey) private var interval = OverviewAutoRefreshPreferences.defaultIntervalMinutes
    @AppStorage("sourceRefreshInBackground") private var background = false
    @AppStorage(NetworkAccessPolicy.offlineOnlyDefaultsKey) private var offline = false
    @AppStorage(DailyMorningPlanPromptPreferences.enabledKey) private var morning = DailyMorningPlanPromptPreferences.defaultEnabled
    @AppStorage(DailyWrapUpPromptPreferences.enabledKey) private var evening = DailyWrapUpPromptPreferences.defaultEnabled
    @AppStorage(DailyWorkdayPreferences.key) private var wrapUpHour = DailyWorkdayPreferences.defaultWrapUpHour
    @AppStorage(MeetingOverlayPreferences.enabledKey) private var meetingOverlays = MeetingOverlayPreferences.defaultEnabled
    @AppStorage(MeetingAttentionPreferences.lateAfterMinutesKey) private var lateMinutes = MeetingAttentionPreferences.defaultLateAfterMinutes
    @AppStorage(MeetingAttentionPreferences.snoozeMinutesKey) private var snoozeMinutes = MeetingAttentionPreferences.defaultSnoozeMinutes
    @AppStorage(MeetingAttentionPreferences.quietHoursEnabledKey) private var meetingQuiet = false
    @AppStorage(MeetingAttentionPreferences.quietHoursStartMinuteKey) private var meetingQuietStart = MeetingAttentionPreferences.defaultQuietHoursStartMinute
    @AppStorage(MeetingAttentionPreferences.quietHoursEndMinuteKey) private var meetingQuietEnd = MeetingAttentionPreferences.defaultQuietHoursEndMinute
    @AppStorage(LocalSourceAlertPreferences.enabledKey) private var sourceAlerts = false
    @AppStorage(LocalSourceAlertPreferences.includeSourceBreakdownKey) private var sourceCounts = false
    @AppStorage(LocalSourceAlertPreferences.quietStartMinuteKey) private var quietStart = LocalSourceAlertPreferences.defaultQuietStartMinute
    @AppStorage(LocalSourceAlertPreferences.quietEndMinuteKey) private var quietEnd = LocalSourceAlertPreferences.defaultQuietEndMinute
    @AppStorage(DailyTaskRetentionPreferences.key) private var retention = 0
    init(model: NativeWorkflowModel) {
        self.model = model
        _localModels = StateObject(wrappedValue: LocalModelReadiness(isolated: model.isFixture))
        _installation = StateObject(wrappedValue:model.isFixture ? LocalModelSetup(isolated:true) : .shared)
        _followUps = ObservedObject(wrappedValue: model.followUpNotifications)
        // Explicit stores cover every wrapper, including first body evaluation.
        let store = model.defaults
        _autoRefresh = AppStorage(wrappedValue: OverviewAutoRefreshPreferences.defaultEnabled, OverviewAutoRefreshPreferences.enabledKey, store: store)
        _interval = AppStorage(wrappedValue: OverviewAutoRefreshPreferences.defaultIntervalMinutes, OverviewAutoRefreshPreferences.intervalMinutesKey, store: store)
        _background = AppStorage(wrappedValue: false, "sourceRefreshInBackground", store: store)
        _offline = AppStorage(wrappedValue: false, NetworkAccessPolicy.offlineOnlyDefaultsKey, store: store)
        _morning = AppStorage(wrappedValue: DailyMorningPlanPromptPreferences.defaultEnabled, DailyMorningPlanPromptPreferences.enabledKey, store: store)
        _evening = AppStorage(wrappedValue: DailyWrapUpPromptPreferences.defaultEnabled, DailyWrapUpPromptPreferences.enabledKey, store: store)
        _wrapUpHour = AppStorage(wrappedValue: DailyWorkdayPreferences.defaultWrapUpHour, DailyWorkdayPreferences.key, store: store)
        _meetingOverlays = AppStorage(wrappedValue: MeetingOverlayPreferences.defaultEnabled, MeetingOverlayPreferences.enabledKey, store: store)
        _lateMinutes = AppStorage(wrappedValue: MeetingAttentionPreferences.defaultLateAfterMinutes, MeetingAttentionPreferences.lateAfterMinutesKey, store: store)
        _snoozeMinutes = AppStorage(wrappedValue: MeetingAttentionPreferences.defaultSnoozeMinutes, MeetingAttentionPreferences.snoozeMinutesKey, store: store)
        _meetingQuiet = AppStorage(wrappedValue: false, MeetingAttentionPreferences.quietHoursEnabledKey, store: store)
        _meetingQuietStart = AppStorage(wrappedValue: MeetingAttentionPreferences.defaultQuietHoursStartMinute, MeetingAttentionPreferences.quietHoursStartMinuteKey, store: store)
        _meetingQuietEnd = AppStorage(wrappedValue: MeetingAttentionPreferences.defaultQuietHoursEndMinute, MeetingAttentionPreferences.quietHoursEndMinuteKey, store: store)
        _sourceAlerts = AppStorage(wrappedValue: false, LocalSourceAlertPreferences.enabledKey, store: store)
        _sourceCounts = AppStorage(wrappedValue: false, LocalSourceAlertPreferences.includeSourceBreakdownKey, store: store)
        _quietStart = AppStorage(wrappedValue: LocalSourceAlertPreferences.defaultQuietStartMinute, LocalSourceAlertPreferences.quietStartMinuteKey, store: store)
        _quietEnd = AppStorage(wrappedValue: LocalSourceAlertPreferences.defaultQuietEndMinute, LocalSourceAlertPreferences.quietEndMinuteKey, store: store)
        _retention = AppStorage(wrappedValue: 0, DailyTaskRetentionPreferences.key, store: store)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 24) { heading; Spacer(minLength: 12); sectionPicker }
                VStack(alignment: .leading, spacing: 14) { heading; sectionPicker }
            }.padding(24)
            Form {
                switch model.settingsSection {
                case .general: general
                case .connections: connections
                case .models: models
                case .attention: attention
                case .privacy: privacy
                case .tools: tools
                case .help: help
                }
            }.formStyle(.grouped)
        }
        .onChange(of: autoRefresh) { _, _ in model.preferencesChanged() }
        .onChange(of: interval) { _, _ in model.preferencesChanged() }
        .onChange(of: background) { _, _ in model.preferencesChanged() }
        .onChange(of: offline) { _, _ in model.preferencesChanged() }
        .onChange(of: meetingOverlays) { _, _ in model.preferencesChanged() }
        .onChange(of: lateMinutes) { _, _ in model.preferencesChanged() }
        .onChange(of: snoozeMinutes) { _, _ in model.preferencesChanged() }
        .onChange(of: meetingQuiet) { _, _ in model.preferencesChanged() }
        .onChange(of: meetingQuietStart) { _, _ in model.preferencesChanged() }
        .onChange(of: meetingQuietEnd) { _, _ in model.preferencesChanged() }
        .onChange(of: quietStart) { _, _ in model.preferencesChanged() }
        .onChange(of: quietEnd) { _, _ in model.preferencesChanged() }
    }
    private var heading: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Make Work Hub yours").font(.title2).fontWeight(.semibold)
            Text("Connections, daily rhythm and privacy in one place.").foregroundStyle(.secondary)
        }.fixedSize(horizontal: true, vertical: false)
    }
    private var sectionPicker: some View {
        Picker("Settings section", selection: $model.settingsSection) {
            ForEach(NativeSettingsSection.allCases) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
        }.labelsHidden().frame(width: 220).accessibilityLabel("Settings section")
    }
    @ViewBuilder private var general: some View {
        Section("Daily rhythm") {
            Toggle("Offer a morning plan before 11:00", isOn: $morning)
            Toggle("Offer a review of the day", isOn: $evening)
            Picker("Wrap-up starts", selection: $wrapUpHour) { ForEach(DailyWorkdayPreferences.availableHours, id: \.self) { hour in Text(String(format: "%02d:00", hour)).tag(hour) } }
            Text("Prompts are local, at most once per day, and do not create tasks or run a model until you choose to continue.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Read-only refresh") {
            Toggle("Refresh connected sources automatically", isOn: $autoRefresh)
            Picker("Refresh interval", selection: $interval) { ForEach(OverviewAutoRefreshPreferences.availableIntervalMinutes, id: \.self) { Text("\($0) minutes").tag($0) } }.disabled(!autoRefresh)
            Toggle("Continue source refresh with the window hidden", isOn: $background).disabled(!autoRefresh)
            Text("Work Hub must remain running. Refresh uses existing scopes; hidden-window refresh does not start private DM reads, audio capture, a model or outbound actions.").font(.caption).foregroundStyle(.secondary)
            Toggle("Offline · pause provider requests", isOn: $offline)
            Text("Offline blocks new provider reads, OAuth and refresh-token exchange. Already-started requests may finish. Local work and configured loopback models remain available.").font(.caption).foregroundStyle(.secondary)
        }
        Section("App behavior") { Button("Launch at login and advanced preferences…") { model.openSettings(1) }; Text("Login items use macOS's own approval. No LaunchAgent, administrator bypass or device policy change is installed.").font(.caption).foregroundStyle(.secondary) }
    }
    @ViewBuilder private var connections: some View {
        Section("Connect only what you need") {
            Text("1. Read the setup guide and choose a source.\n2. Enter credentials only in its secure native form.\n3. Refresh and inspect identity, scope and coverage before relying on the data.").fixedSize(horizontal: false, vertical: true)
            HStack { Button("Manage accounts…") { model.openSettings(0) }; Button("Setup guide & FAQs…") { model.openSettings(2) } }
            Button("Saved access & Keychain…") { model.showSavedAccess() }
            Text("One Google sign-in connects Gmail metadata and the primary Calendar. Read-only source scopes remain separate from selected email text, private DMs, incident metadata and optional Slack profile status.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Current source coverage") {
            ForEach(model.sources) { source in VStack(alignment: .leading, spacing: 5) { Text(source.name).font(.headline); Text(source.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }.padding(.vertical, 4) }
        }
        Section("Jira task verification") {
            Text(model.isFixture ? "Synthetic fixture · Jira access is disabled." : (JiraConnection.account == nil ? "Not connected · Jira-linked Slack work is held until its current status can be checked." : "Saved read-only Jira access · checked directly before Slack task suggestions and again before saving."))
            Button("Jira issue checks…") { model.showJiraSetup() }.disabled(model.isFixture)
            Text("A mention or project keyword alone never makes a request your responsibility. Unknown permissions, offline checks and expired status stay unavailable.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Calendar identity recovery") {
            Text(model.calendarIdentityRepairStatus).font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack { Button("Review identity repair…", action: model.reviewCalendarIdentity); Button("Discard preserved original…", action: model.discardCalendarIdentityOriginal) }
            Text("Invalid metadata can be reset to account-specific IDs after preserving its original. Old unscoped meeting choices stay stored and inactive. Newer formats require a compatible app. This does not reconnect Google or request Calendar permission.").font(.caption).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var models: some View {
        Section("Apple on-device model") {
            Text(appleStatus).fixedSize(horizontal: false, vertical: true)
            Text("Used only when macOS reports the on-device system model ready. No Private Cloud Compute or cloud LLM fallback is used. Speech assets are prepared separately when you choose voice or meeting notes.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Install free local models") { LocalModelInstallationView(setup:installation) }
        Section("Local Ollama") {
            HStack { Button(localModels.busy ? "Checking…" : "Check Ollama", action: localModels.check).disabled(localModels.busy); if localModels.busy { ProgressView().controlSize(.small) } }
            Text(localModels.result).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(localModels.models, id: \.self) { Label($0, systemImage: "cpu").textSelection(.enabled) }
            Text("Model discovery uses only 127.0.0.1:11434. Cloud-tagged models are rejected. Choose the local model in Assistant and review the exact selected context before inference.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Local meeting speech") {
            Text("Whisper is the free open-source speech option for English/Hindi. In Meeting Notes, choose a complete local multilingual Core ML folder and use Check model. Apple English speech remains an explicit proprietary alternative. No model downloads or listening start automatically.").font(.callout).fixedSize(horizontal:false,vertical:true)
            Button("Open meeting notes setup") { model.presentVoice(purpose:.meeting) }
            Text("Speech recognition is separate from AI summaries. Meeting Notes lets you select an installed local Ollama model or Apple on-device for running/final summaries. There is no automatic fallback. Manual reviewed summaries remain available.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Assistant") { Button("Open Assistant", action: model.ask); Text("Task and project commands work without a model. Natural-language work answers use selected snapshots; chat is temporary, and every proposed write is reviewed separately.").font(.caption).foregroundStyle(.secondary) }
    }
    @ViewBuilder private var attention: some View {
        Section("Source update notifications") {
            Toggle("Notify about new High/Urgent source updates", isOn: Binding(get: { sourceAlerts }, set: requestSourceAlerts)).disabled(sourceRequestBusy)
            Text(model.sourceAlertStatus).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(sourceResult).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Include source and category counts", isOn: $sourceCounts)
            Text("Generic text is the default. Counts never include task titles, message content, links or IDs. Fresh source signals are deduplicated after successful refresh.").font(.caption).foregroundStyle(.secondary)
            timePicker("Quiet hours start", selection: $quietStart)
            timePicker("Quiet hours end", selection: $quietEnd)
        }
        Section("Dated follow-ups") {
            Toggle("Notify for follow-up dates I choose", isOn: Binding(get: { followUps.enabled }, set: followUps.setEnabled)).disabled(followUps.busy)
            Text(followUps.status).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Review schedule and test…") { model.showFollowUpSettings() }
            Text("Uses the source-alert quiet hours above. At 09:00 local or the next non-quiet time; clearing a wait or completing its accepted task cancels the pending reminder. OS Focus controls banner delivery.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Meeting attention") {
            Toggle("Offer a visible late-meeting prompt", isOn: $meetingOverlays)
            Picker("Prompt after", selection: $lateMinutes) { ForEach(1...60, id: \.self) { Text("\($0) minutes").tag($0) } }
            Picker("Snooze duration", selection: $snoozeMinutes) { ForEach(1...60, id: \.self) { Text("\($0) minutes").tag($0) } }
            Toggle("Pause meeting prompts during quiet hours", isOn: $meetingQuiet)
            timePicker("Meeting quiet hours start", selection: $meetingQuietStart).disabled(!meetingQuiet)
            timePicker("Meeting quiet hours end", selection: $meetingQuietEnd).disabled(!meetingQuiet)
            Text("Only fresh complete timed-event coverage can prompt. All-day events, source uncertainty and your saved local choices are respected. This does not detect attendance or start recording.").font(.caption).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var privacy: some View {
        Section("Local work backup and recovery") {
            Text("Back up tasks, projects, work plans, source choices, unsent review drafts, reviewed notes and local meeting choices. Accounts, credentials, preferences, usage feeds, notification delivery history and raw audio/transcripts are excluded.").font(.callout)
            HStack {
                Button("Back up local work…", action: model.exportLocalWork)
                Button("Review a backup…", action: model.importLocalWork)
            }.disabled(model.workRecoveryBusy)
            Text("Merge keeps existing records by default. Complete restore replaces local work after a separate review. Finish unsaved edits first. Files are owner-only and not app-encrypted; choose a private destination.").font(.caption).foregroundStyle(.secondary)
            if model.workRecoveryBusy { ProgressView("Preparing local recovery…") }
            if let error = model.workRecoveryError { Text(error).font(.caption).foregroundStyle(.red) }
            if let undo = model.workRecoveryUndo {
                Text("Last restore: "+undo.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                HStack {
                    Button("Undo last restore…", action: model.undoLocalWorkRestore)
                    Button("Back up previous files…") { model.exportLocalWork(previous: true) }
                    Button("Discard saved rollback…", action: model.discardLocalWorkRollback)
                }.disabled(model.workRecoveryBusy)
            }
            Button("Check saved rollback") { model.refreshWorkRecoveryUndo() }.disabled(model.workRecoveryBusy)
            Button("Discard preserved interrupted journal…", action: model.discardPreservedWorkJournal).disabled(model.workRecoveryBusy)
        }
        Section("Local-first data") {
            Text("No Work Hub backend, telemetry, cloud LLM or automatic source writes. Provider reads go directly to configured HTTPS services. Secrets stay in macOS Keychain, not export files or chat.").fixedSize(horizontal: false, vertical: true)
            Button("Saved access & Keychain…") { model.showSavedAccess() }
            Text("The stable credential service is reused across app updates. Locked/revoked access can still require native authorization. Work Hub never asks for your Mac password in its own fields.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Resolved task retention") {
            Picker("Keep resolved tasks", selection: $retention) { Text("Forever").tag(0); ForEach(DailyTaskRetentionPreferences.availableDays, id: \.self) { Text("\($0) days").tag($0) } }
            Button("Review cleanup…", action: model.reviewTaskCleanup).disabled(retention == 0)
            Text("Tasks with saved work plans, and tasks required as dependencies, are kept. Clear those links explicitly before cleanup.").font(.caption).foregroundStyle(.secondary)
            Text("Changing this preference deletes nothing. Cleanup is explicit and confirmed; open and overdue tasks are kept. Projects, workflow decisions and saved meeting notes have separate storage and are not removed by task cleanup.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Meeting notes and chat") {
            Text("Raw meeting audio is not saved. Live transcript, intermediate notes and chat stay temporary until cleared or quit. Only reviewed notes/tasks you explicitly save persist. Closing a notes panel stops capture but retains temporary text in memory.").fixedSize(horizontal: false, vertical: true)
            Picker("Preview notes older than", selection: Binding(get: { MeetingNotesRetentionPreferences.load(from: model.defaults).days }, set: { model.defaults.set($0, forKey: MeetingNotesRetentionPreferences.key); model.objectWillChange.send() })) {
                Text("Keep until I delete").tag(0)
                ForEach(MeetingNotesRetentionPreferences.availableDays, id: \.self) { Text("\($0) days").tag($0) }
            }
            Text("This preference deletes nothing automatically. Open saved notes → Manage saved notes to preview exact cleanup, export a notes-only backup or review a restore with conflicts.").font(.caption).foregroundStyle(.secondary)
            Button("Review saved meeting notes") { model.showDashboardWindow(); model.reloadLocal(); model.meetingNotesPresented = true }
            Text("There is no transcript discovery, browser/app database scraping, shell-history read or silent credential reuse.").font(.caption).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var tools: some View {
        Section("Detected local tools") {
            if model.aiTools.isEmpty { Text("No supported CLI was detected in the scanned paths. Installation is separate from account access.").foregroundStyle(.secondary) }
            ForEach(model.aiTools) { tool in VStack(alignment: .leading, spacing: 4) { Text(tool.name).font(.headline); Text(tool.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) } }
            Button(model.inventoryScanBusy ? "Scanning…" : "Rescan local inventory", action: model.rescanInventory).disabled(model.inventoryScanBusy)
        }
        Section("Workstation") { Text(model.machineSummary).foregroundStyle(.secondary); Button("Open full workstation inventory") { model.showDashboardPage(.workstation) }; Text("Only app bundle metadata and first-level repository names/paths are inventoried. Editor contents and activity are not read.").font(.caption).foregroundStyle(.secondary) }
    }
    @ViewBuilder private var help: some View {
        Section("Getting connected") { Button("Setup guide & FAQs…") { model.openSettings(2) }; Text("The guide includes provider key/OAuth steps, read-only scopes, approval boundaries, revocation and stale/partial/offline troubleshooting.").foregroundStyle(.secondary) }
        Section("Daily flow") {
            Text("Today → Review suggestions → inspect evidence → Add individual commitments. Use Projects for outcomes, focus and dated waits. Inbox keeps source updates separate from tasks. Reviews tracks local steps and unsent drafts; original links open in Chrome.").fixedSize(horizontal: false, vertical: true)
            Button("Open Today") { model.showDashboardPage(.overview) }
        }
        Section("Meetings and Assistant") {
            Text("Calendar → Prepare or Notes. Capture starts only when you explicitly choose Start and the application. Review transcript/section notes, project and ownership before accepting tasks. Assistant examples prepare typed local changes with exact, expiring approval; questions use only selected context.").fixedSize(horizontal: false, vertical: true)
            HStack { Button("Open Calendar") { model.showDashboardPage(.calendar) }; Button("Open Assistant", action: model.ask) }
        }
        Section("Keyboard") { Text("⌘N New task · ⌘K Assistant · ⌘R Refresh · ⌘, Settings\n⌘1 Today · ⌘2 Reviews · ⌘7 Inbox · ⌘8 Projects · ⌘9 Calendar\nStandard ⌘C / ⌘V work in native text and secure credential fields.").textSelection(.enabled) }
    }
    private func requestSourceAlerts(_ enabled: Bool) {
        guard !sourceRequestBusy else { return }; sourceRequestBusy = true
        Task {
            defer { sourceRequestBusy = false }
            do {
                let snapshot = WorkbenchSnapshot(tasks: [], organization: .init(), workflow: .init(), items: [])
                let command = try WorkbenchCommand.parse(["type": "set_source_alerts", "completed": enabled], snapshot: snapshot)
                sourceResult = try await model.performAlertCommand(command)
            } catch { sourceResult = error.localizedDescription }
        }
    }
    private var appleStatus: String {
        if model.isFixture { return "Synthetic fixture · Apple model readiness is not queried and no model runs." }
        if #available(macOS 26.0, *) { return OnDeviceFoundationModelAssistant.availabilityDescription() }
        else { return "Apple's on-device Foundation Models require macOS 26 or later. Local Ollama and direct commands remain separate options." }
    }
    private func timePicker(_ title: String, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) { ForEach(Array(stride(from: 0, to: 1440, by: 30)), id: \.self) { minute in Text(String(format: "%02d:%02d", minute/60, minute%60)).tag(minute) } }
    }
}

struct NativeConnectionFormsSheet: View {
    @ObservedObject var model: NativeWorkflowModel
    let content: NSView
    var body: some View {
        VStack(spacing: 0) {
            HStack { Label("Connections and advanced preferences", systemImage: "link").font(.headline); Spacer(); Button("Done") { model.legacySettingsPresented = false }.keyboardShortcut(.cancelAction) }.padding(16)
            Divider()
            LegacyHubView(content: content).frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(minWidth: 650, idealWidth: 760, minHeight: 500, idealHeight: 560)
    }
}

/// The dashboard and Settings share one model and one modal owner, avoiding
/// duplicate secure forms or restoration sheets in two windows.
struct NativeSettingsSheetHost: ViewModifier {
    @ObservedObject var model: NativeWorkflowModel
    let legacyView: NSView
    let settingsOwner: Bool
    private var ownsSheets: Bool { model.settingsWindowPresented == settingsOwner }
    private func binding(_ key: ReferenceWritableKeyPath<NativeWorkflowModel, Bool>) -> Binding<Bool> {
        Binding(get: { ownsSheets && model[keyPath: key] }, set: { if ownsSheets { model[keyPath: key] = $0 } })
    }
    private var recovery: Binding<WorkRecoverySession?> {
        Binding(get: { ownsSheets ? model.workRecoverySession : nil }, set: { if ownsSheets { model.workRecoverySession = $0 } })
    }
    func body(content: Content) -> some View {
        content
            .sheet(item: recovery) { NativeWorkRecoveryView(model: model, session: $0) }
            .sheet(isPresented: binding(\.legacySettingsPresented)) { NativeConnectionFormsSheet(model: model, content: legacyView) }
            .sheet(isPresented: binding(\.followUpSettingsPresented)) { NativeFollowUpSettingsView(model: model) }
            .sheet(isPresented: binding(\.savedAccessPresented)) { NativeSavedAccessView(model: model) }
            .sheet(isPresented: binding(\.jiraSetupPresented)) { NativeJiraSetupView(isolated: model.isFixture) }
    }
}

private struct NativeSettingsWindowRoot: View {
    @ObservedObject var model: NativeWorkflowModel
    let legacyView: NSView
    var body: some View {
        Group {
            if model.settingsWindowPresented {
                VStack(spacing: 0) {
                    NativeSettingsView(model: model)
                    if let notice = model.notice { Text(notice).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(12).background(.bar) }
                }
            } else { Color.clear }
        }
            .background(Color(nsColor: .windowBackgroundColor))
            .id(model.localWorkGeneration)
            .modifier(NativeSettingsSheetHost(model: model, legacyView: legacyView, settingsOwner: true))
    }
}

struct NativeSettingsAlreadyOpenView: View {
    @ObservedObject var model: NativeWorkflowModel
    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "gearshape").font(.system(size: 32)).foregroundStyle(.secondary)
            Text("Settings is open").font(.title2).fontWeight(.semibold)
            Text("Manage connections and preferences in the Settings window.").foregroundStyle(.secondary)
            Button("Bring Settings forward", action: model.revealSettingsWindow).buttonStyle(.borderedProminent)
            Spacer()
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor
final class WorkHubSettingsWindowController: NSWindowController, NSWindowDelegate {
    private let model: NativeWorkflowModel
    init(model: NativeWorkflowModel, legacyView: NSView) {
        self.model = model
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 650), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Work Hub Settings"; window.minSize = .init(width: 700, height: 540); window.isReleasedWhenClosed = false
        let host = NSHostingController(rootView: NativeSettingsWindowRoot(model: model, legacyView: legacyView))
        host.sizingOptions = []; window.contentViewController = host
        window.setFrameAutosaveName("WorkHubSettings")
        if !window.setFrameUsingName("WorkHubSettings") { window.center() }
        super.init(window: window); window.delegate = self
    }
    required init?(coder: NSCoder) { nil }
    func present() {
        guard model.settingsWindowPresented || model.canOpenSettingsWindow else {
            model.notice = "Finish or cancel the open editor before opening a separate Settings window."
            model.showDashboardWindow(); return
        }
        model.settingsWindowPresented = true
        showWindow(nil); window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !model.settingsHasSheet && !model.workRecoveryBusy else {
            model.notice = "Finish the open Settings dialog or recovery operation before closing Settings."; return false
        }
        return true
    }
    func windowWillClose(_ notification: Notification) { model.settingsWindowPresented = false }
}
