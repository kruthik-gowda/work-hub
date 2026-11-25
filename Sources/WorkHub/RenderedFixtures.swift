import AppKit
import SwiftUI
import WorkHubCore

private typealias FixtureState<Value> = SwiftUI.State<Value>

/// Constructed only by the explicit fixture entry or headless fixture checks.
/// No DashboardController, provider config, broker, scanner or capture singleton.
@MainActor
final class RenderedFixtureSession {
    let root: URL
    let suiteName: String
    let defaults: UserDefaults
    let model: NativeWorkflowModel
    private(set) var configuration: RenderedFixtureConfiguration
    private var closed = false
    private(set) var recoveryArchive: Data?
    var changePresentation: ((Bool, Bool) -> Void)?

    init(configuration: RenderedFixtureConfiguration, now: Date = .now) throws {
        self.configuration = configuration
        root = FileManager.default.temporaryDirectory.appendingPathComponent("workhub-rendered-"+UUID().uuidString, isDirectory: true)
        suiteName = "WorkHub.RenderedFixtures."+UUID().uuidString
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        guard let store = UserDefaults(suiteName: suiteName) else { try? FileManager.default.removeItem(at: root); throw FixtureFailure("Cannot create isolated preferences") }
        defaults = store
        model = NativeWorkflowModel(taskStore: .init(fileURL: root.appendingPathComponent("daily-tasks.json")), workflowStore: .init(fileURL: root.appendingPathComponent("daily-workflows.json")), organizationStore: .init(fileURL: root.appendingPathComponent("work-organization.json")), notesStore: .init(fileURL: root.appendingPathComponent("reviewed-meeting-notes.json")), meetingStore: .init(fileURL: root.appendingPathComponent("meeting-actions.json")), defaults: store, fixtureRoot: root)
        do { try seed(now: now); configureActions(); apply(configuration.state, now: now) }
        catch { close(); throw error }
    }
    func close() {
        guard !closed else { return }; closed = true
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: root)
    }
    func captureRecoveryFixture() {
        guard !closed else { return }
        do {
            recoveryArchive = try model.localWorkRecoveryStore().archiveData()
            model.notice = "Synthetic backup held in memory; no file picker or personal work accessed."
        } catch { model.workRecoveryError = error.localizedDescription }
    }
    func changeRecoveryFixture() {
        guard !closed, recoveryArchive != nil else { model.notice = "Capture a synthetic backup first."; return }
        do {
            if let first = try model.taskStore.load().first(where: { $0.state == .open }) {
                try model.taskStore.edit(first.id, title: "Synthetic · edited after backup", detail: first.detail, priority: first.priority)
            }
            _ = try model.taskStore.add(title: "Synthetic · new after backup", detail: "Disposable recovery QA only.", on: .now)
            model.reloadLocal(); model.notice = "Synthetic conflict and new record created in temporary stores only."
        } catch { model.workRecoveryError = error.localizedDescription }
    }
    func reviewRecoveryFixture() {
        guard !closed, let recoveryArchive else { model.notice = "Capture a synthetic backup first."; return }
        model.reviewWorkArchive(recoveryArchive)
    }
    private func seed(now: Date) throws {
        // Sources are invented. URLs use example domains or fixed Gmail routes with synthetic IDs; all opening is blocked.
        let first = try model.taskStore.add(title: "Synthetic · investigate a slow build", detail: "Inspect the queued stage and record a next step. This is invented fixture work.", priority: .high, on: now)
        let done = try model.taskStore.add(title: "Synthetic · reproduce the regression", on: now)
        try model.taskStore.complete(done.id)
        let waiting = try model.taskStore.add(title: "Synthetic · confirm the rollout owner", on: Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now)
        let project = WorkProject(name: "Synthetic rollout", outcome: "A reviewed and verified change", keywords: ["rollout", "build"], createdAt: now)
        _ = try model.organizationStore.change { document in
            document.projects = [project]
            var context = WorkContext(); context.projectID = project.id; context.resumeNote = "Synthetic resume note: inspect the test stage."
            context.plan = .init(steps: [.init(title: "Reproduce", completedAt: now), .init(title: "Inspect the slow stage"), .init(title: "Review and verify")], dependsOn: [done.id])
            document.contexts[NativeWorkflowModel.taskKey(first.id)] = context
            var wait = WorkContext(); wait.projectID = project.id; wait.waiting = .init(reason: "Synthetic owner confirmation", followUpAt: now)
            document.contexts[NativeWorkflowModel.taskKey(waiting.id)] = wait
        }
        let email = try GmailTaskCaptureSource(item: .init(id: "fixture-message", sender: "Synthetic teammate", subject: "Synthetic · rollout response", receivedAt: now.addingTimeInterval(-300), sourceURL: URL(string: "https://mail.google.com/")!, threadID: "fixture-thread"), accountScope: "fixture-mailbox", readScope: "fixture-read", lifetimeID: "fixture-choice", checkedAt: now, now: now)
        let draft = try EmailReplyDraft(source: email, text: "Synthetic unsent wording: I will inspect compatibility before the rollout.", now: now)
        _ = try model.organizationStore.context(id: draft.contextID, action: "Synthetic reviewed local draft") { $0.emailReplyDraft = draft; $0.projectID = project.id }
        let note = SavedMeetingNote(id: UUID(), title: "Synthetic design meeting", meetingOccurrenceID: nil, summary: "A synthetic compatibility check was requested. Ownership is still to be confirmed.", sectionNotes: ["Invented section: check compatibility before rollout."], captureWarnings: ["Synthetic text; no audio was recorded."], processingCoverage: "Fixture-only reviewed summary", acceptedTaskIDs: [first.id])
        try model.notesStore.save(note)
        try model.workflowStore.changeReview(id: "fixture-review", action: "Synthetic draft") { progress in progress.draft = "Synthetic unsent draft: please add a regression check."; progress.completedSteps = [0] }
        model.reloadLocal()
    }
    private func configureActions() {
        model.refresh = { [weak self] in guard let self else { return }; self.apply(self.configuration.state); self.model.notice = "Synthetic fixture refreshed; no provider contacted." }
        model.refreshOnCall = model.refresh; model.refreshRouter = model.refresh
        model.rescanUsage = { [weak model] in model?.notice = "Synthetic fixture · metadata scans are disabled." }
        model.rescanInventory = model.rescanUsage
        model.chooseRepository = { [weak model] in model?.notice = "Synthetic fixture · folder selection is disabled." }
        model.open = { [weak model] _ in model?.notice = "Synthetic fixture · browser/source navigation is disabled." }
        model.joinMeeting = { [weak model] _ in model?.notice = "Synthetic fixture · meeting links are not opened and attendance is unchanged." }
        model.sensei = { [weak model] _ in model?.notice = "Synthetic fixture · Sensei subprocess and import are disabled." }
        model.draftPlan = { [weak model] in model?.notice = "Synthetic fixture · model generation is disabled. Local task capture remains available." }
        model.ask = model.draftPlan
        model.showMeetingCapture = { [weak model] in model?.presentVoice(purpose: .meeting) }
        model.preferencesChanged = { [weak model] in guard let model else { return }; model.offlineOnly = model.defaults.bool(forKey: NetworkAccessPolicy.offlineOnlyDefaultsKey) }
        model.reviewCalendarIdentity = { [weak model] in model?.notice = "Synthetic fixture · real Calendar identity metadata is not accessed." }
        model.discardCalendarIdentityOriginal = model.reviewCalendarIdentity
        model.reviewTaskCleanup = { [weak model] in model?.notice = "Synthetic fixture · automatic cleanup is disabled; task edits affect temporary work only." }
        model.performAlertCommand = { [weak model] _ in model?.sourceAlertStatus = "Synthetic fixture · notification commands are not sent to macOS."; return "Synthetic fixture · no notification request." }
        model.sourceAlertStatus = "Synthetic fixture · notification delivery is disabled."
        model.calendarIdentityRepairStatus = "Synthetic fixture · no Calendar identity file or grant is accessed."
        model.recap = { [weak model] in model?.dailyUpdatePresented = true }
    }
    func apply(_ state: RenderedFixtureConfiguration.State, now: Date = .now) {
        guard !closed else { return }
        configuration = .init(state: state, compact: configuration.compact, dark: configuration.dark)
        let cached = state == .stale || state == .error, loaded = state == .sample || cached
        let checked = state == .stale ? now.addingTimeInterval(-7200) : now
        model.notice = nil; model.error = state == .error ? "Synthetic source failure · cached items remain available; refresh before relying on them." : nil
        model.isRefreshing = state == .loading; model.onCallRefreshing = state == .loading; model.routerRefreshing = state == .loading
        model.status = "Synthetic fixture · "+state.rawValue+" · no real accounts or source data"
        model.sources = ["GitLab", "GitHub", "Slack", "Gmail", "Google Calendar", "Rootly", "OpenRouter"].map { .init(name: $0, detail: "Synthetic · "+state.rawValue+(cached ? " · cached sample, not a current check" : " · invented data only")) }
        model.attention = loaded ? [
            .init(id: "fixture-slack", version: "fixture-message-v1", suggestion: .init(title: "Synthetic · review the rollout question", detail: "A synthetic teammate asks for an owner confirmation. No responsibility was inferred.", sourceLabel: "Slack", sourceKey: "fixture-slack", evidenceURL: URL(string: "https://slack.example/archives/fixture/p1"), priority: .normal), reason: "Synthetic direct mention", coverage: "Invented bounded message sample", legacyTaskKeys: [], replyReason: "Synthetic direct question", sourceFresh: !cached, signal: .mention),
            .init(id: "fixture-mail", version: "fixture-email-v1", suggestion: .init(title: "Synthetic · check the design email", detail: "Invented email header; reply state is unknown.", sourceLabel: "Gmail", sourceKey: "fixture-mail", evidenceURL: URL(string: "https://mail.example/fixture"), priority: .normal), reason: "Synthetic important/unread metadata", coverage: "Invented metadata only; body unavailable", legacyTaskKeys: [], sourceFresh: !cached)
        ] : []
        model.reviews = loaded ? [.init(id: "fixture-review", title: "Synthetic · harden empty-input handling", reference: "synthetic/repository!42", provider: "GitLab", authored: false, url: URL(string: "https://gitlab.example/synthetic/repository/-/merge_requests/42")!, version: "fixture-commit", activity: "Synthetic reviewer request · two comments; sample only", pipeline: "Synthetic running stage · duration unverified", coverage: "Invented bounded MR snapshot", updatedAt: checked, pipelineStatus: "running", sourceFresh: !cached)] : []
        model.calendarMeetings = loaded ? [.init(id: "fixture-meeting", title: "Synthetic · design review and ownership", startsAt: now.addingTimeInterval(900), endsAt: now.addingTimeInterval(4500), joinURL: URL(string: "https://meet.example/fixture")), .init(id: "fixture-overlap", title: "Synthetic · overlapping check-in", startsAt: now.addingTimeInterval(1800), endsAt: now.addingTimeInterval(3600), joinURL: nil)] : []
        model.meetings = model.calendarMeetings
        model.calendarSource = .init(connected: state != .disconnected, loaded: loaded, refreshing: state == .loading, partial: state == .sample, failed: state == .error, refreshedAt: loaded ? checked : nil, detail: "Synthetic primary Calendar · never an account check")
        var call = NativeOnCallSnapshot(); call.rootlyConnected = state != .disconnected; call.slackConnected = call.rootlyConnected
        call.schedule = loaded ? "Synthetic engineering schedule" : nil; call.selectedGroup = loaded ? "Synthetic on-call group" : nil; call.groupMatches = loaded ? true : nil; call.member = loaded ? true : nil
        call.shiftsLoaded = loaded; call.incidentsLoaded = loaded; call.incidentOptIn = loaded; call.incidentPartial = state == .sample
        if loaded {
            call.shifts = [.init(id: "fixture-shift", starts: now.addingTimeInterval(-3600), ends: now.addingTimeInterval(3600), override: false)]
            let record = SourceSyncLedgerRecord(source: "Rootly", attemptedAt: now, lastSuccessAt: checked, outcome: state == .error ? .unavailable : .success)
            call.rootlyRecord = record; call.slackRecord = record; call.incidentRecord = record
            call.incidents = RootlyIncidentParser.active([.init(id: "fixture-incident", number: 1, title: "Synthetic · elevated build latency", status: "investigating", severity: "Synthetic SEV3", updatedAt: ISO8601DateFormatter().string(from: checked), url: "https://rootly.example/fixture", slackChannelName: nil, slackChannelURL: nil)])
        }
        model.onCall = call
        model.routerConnected = state != .disconnected; model.routerUsage = loaded ? RenderedFixtureData.routerUsage(now: checked) : nil; model.routerError = state == .error ? "Synthetic provider unavailable; current balances unknown" : nil
        model.inventory = loaded ? RenderedFixtureData.inventory(root: root, now: checked) : nil
        model.piUsage = loaded ? RenderedFixtureData.piUsage(now: checked) : .empty; model.usageScannedAt = loaded ? checked : nil
        model.aiTools = model.inventory?.aiCommandLineTools ?? []; model.machineSummary = "Synthetic workstation · no metadata scanned"
        model.usageFeeds.snapshots = loaded ? ["codex": RenderedFixtureData.codexUsage(now: checked)] : [:]
    }
}

struct FixtureFailure: LocalizedError {
    let detail: String
    init(_ detail: String) { self.detail = detail }
    var errorDescription: String? { detail }
}

private struct RenderedFixtureRoot: View {
    let session: RenderedFixtureSession
    @ObservedObject var model: NativeWorkflowModel
    @FixtureState private var compact = true
    @FixtureState private var dark = false
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Label("SYNTHETIC FIXTURE", systemImage: "testtube.2").font(.caption).fontWeight(.bold)
                HStack(spacing: 16) {
                Picker("Fixture state", selection: Binding(get: { session.configuration.state }, set: { session.apply($0) })) {
                    ForEach(RenderedFixtureConfiguration.State.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }.frame(width: 210)
                Toggle("Compact window", isOn: $compact)
                Toggle("Dark appearance", isOn: $dark)
                Menu("Recovery QA") {
                    Button("Capture synthetic backup", action: session.captureRecoveryFixture)
                    Button("Change synthetic work", action: session.changeRecoveryFixture)
                    Button("Review synthetic backup", action: session.reviewRecoveryFixture)
                    Button("Review invalid synthetic archive") { model.reviewWorkArchive(Data("{\"invalid\":true}".utf8)) }
                }
                }
            }.padding(10).background(Color.orange.opacity(0.16))
            NativeWorkflowShell(model: model, legacyView: NSView())
        }.defaultAppStorage(session.defaults)
            .onAppear { compact = session.configuration.compact; dark = session.configuration.dark }
            .onChange(of: compact) { _, _ in session.changePresentation?(compact, dark) }
            .onChange(of: dark) { _, _ in session.changePresentation?(compact, dark) }
    }
}

/// Separate delegate: never initializes the real application's status panel,
/// connection controller, notification delegate or credential session observers.
@MainActor
final class RenderedFixtureApplicationDelegate: NSObject, NSApplicationDelegate {
    let session: RenderedFixtureSession
    private var controller: NSWindowController?
    init(session: RenderedFixtureSession) { self.session = session }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let config = session.configuration
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: config.compact ? 850 : 1320, height: config.compact ? 620 : 860), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Work Hub — Synthetic Fixtures"; window.minSize = .init(width: 850, height: 620); window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: config.dark ? .darkAqua : .aqua)
        session.changePresentation = { [weak window] compact, dark in
            window?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            if let window {
                var frame = window.frame
                frame.size = .init(width: compact ? 850 : 1320, height: compact ? 620 : 860)
                window.setFrame(frame, display: true)
            }
            window?.center()
        }
        let host = NSHostingController(rootView: RenderedFixtureRoot(session: session, model: session.model)); host.sizingOptions = []
        window.contentViewController = host; window.center()
        controller = NSWindowController(window: window)
        session.model.showDashboardWindow = { [weak window] in window?.makeKeyAndOrderFront(nil) }
        let menu = NSMenu(), appItem = NSMenuItem(), appMenu = NSMenu(title: "Work Hub Fixtures")
        appMenu.addItem(withTitle: "Quit Fixtures", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); appItem.submenu = appMenu; menu.addItem(appItem)
        let file = NSMenuItem(), fileMenu = NSMenu(title: "File")
        let capture = NSMenuItem(title: "New Fixture Task", action: #selector(newTask), keyEquivalent: "n"); capture.target = self; fileMenu.addItem(capture); file.submenu = fileMenu; menu.addItem(file)
        let edit = NSMenuItem(), editMenu = NSMenu(title: "Edit")
        for (title, action, key) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] { editMenu.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key) }
        edit.submenu = editMenu; menu.addItem(edit)
        NSApp.mainMenu = menu; controller?.showWindow(nil)
        session.changePresentation?(config.compact, config.dark)
        window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func newTask() { session.model.editingTask = nil; session.model.captureProjectID = nil; session.model.capturePresented = true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { session.close() }
}
