import AppKit
import AVFoundation
import UserNotifications
import WorkHubCore
import Combine

enum WorkHubLaunchSignal {
    static let openDashboard = Notification.Name("com.local.workhub.openDashboard")

    static func requestDashboardOpen() {
        DistributedNotificationCenter.default().post(
            name: openDashboard,
            object: nil,
            userInfo: nil
        )
    }
}

@main
enum WorkHubMain {
    @MainActor
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--workbench-quick-access-render" {
            guard CommandLine.arguments.count == 3 else { exit(2) }
            do { try QuickAccessRendering.run(output:URL(fileURLWithPath:CommandLine.arguments[2])); print("Quick-access native fixture images rendered without an app window, device, account or personal store."); exit(0) }
            catch { fputs("Quick-access fixture rendering failed. No capture or account was opened.\n",stderr); exit(2) }
        }
        if CommandLine.arguments.dropFirst().first == "--workbench-install-local-bilingual-detector" {
            guard CommandLine.arguments.count == 4 else { exit(2) }
            do { try LocalMLXLanguageDetector.install(runtime:URL(fileURLWithPath:CommandLine.arguments[2]),model:URL(fileURLWithPath:CommandLine.arguments[3])); print("Local bilingual detector installed; no account, task or speech-model selection changed."); exit(0) }
            catch { fputs("Local bilingual setup failed; existing work and speech models were retained.\n",stderr); exit(2) }
        }
        if CommandLine.arguments.dropFirst().first == "--workbench-local-bilingual-probe" {
            guard CommandLine.arguments.count == 3 else { exit(2) }
            let audio = URL(fileURLWithPath:CommandLine.arguments[2])
            Task { @MainActor in
                do {
                    _ = try LocalSpeechRecordingInput(url:audio)
                    guard let detector = try LocalMLXLanguageDetector.configured() else { throw LocalModelError.unavailable }
                    let file = try AVAudioFile(forReading:audio), count = AVAudioFrameCount(min(file.length,480_000))
                    guard let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:count) else { throw LocalModelError.invalid }
                    try file.read(into:buffer,frameCount:count)
                    guard let values = buffer.floatChannelData?[0] else { throw LocalModelError.invalid }
                    let result = try await detector.detect(Array(UnsafeBufferPointer(start:values,count:Int(buffer.frameLength))))
                    print("Local bilingual probe: \(result.language), confidence \(result.confidence). PCM stayed in memory; no transcript or network request."); exit(0)
                } catch { fputs("Native bilingual probe failed without a cloud fallback.\n",stderr); exit(2) }
            }
            RunLoop.main.run(); return
        }
        if CommandLine.arguments.dropFirst().first == "--workbench-local-speech-tokenizer-check" {
            guard CommandLine.arguments.count == 3 else { exit(2) }
            let folder = URL(fileURLWithPath: CommandLine.arguments[2])
            Task { @MainActor in
                do { let result = try await OfflineWhisperSession.checkTokenizer(folder: folder); print(String(decoding: try JSONEncoder().encode(result),as:UTF8.self)); exit(result["englishAdapterRoundTrip"] == true && result["hindiAdapterRoundTrip"] == true ? 0 : 1) }
                catch { fputs("Local tokenizer language check failed.\n",stderr); exit(2) }
            }
            RunLoop.main.run(); return
        }
        if CommandLine.arguments.dropFirst().first == "--workbench-install-local-speech-comparison" {
            guard CommandLine.arguments.count == 3 else { exit(2) }
            let source = URL(fileURLWithPath: CommandLine.arguments[2])
            Task { @MainActor in
                do { let folder = try await LocalRecordingSpeechEvaluation.installComparison(folder: source); print(folder.path); exit(0) }
                catch { fputs("Pinned local model adoption failed. Existing models and settings were retained.\n", stderr); exit(2) }
            }
            RunLoop.main.run(); return
        }
        if CommandLine.arguments.dropFirst().first == "--workbench-local-speech-evaluate" {
            guard CommandLine.arguments.count == 6, let language = LocalWhisperLanguage(rawValue: CommandLine.arguments[5]) else { exit(2) }
            let folder = URL(fileURLWithPath: CommandLine.arguments[2]), audio = URL(fileURLWithPath: CommandLine.arguments[3]), output = URL(fileURLWithPath: CommandLine.arguments[4])
            Task { @MainActor in
                do {
                    let metrics = try await LocalRecordingSpeechEvaluation.run(folder: folder, audio: audio, output: output, language: language)
                    let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    print(String(decoding: try encoder.encode(metrics), as: UTF8.self)); exit(metrics.errors.isEmpty ? 0 : 1)
                } catch { fputs("Selected local recording evaluation failed; no account, device or cloud fallback was used.\n", stderr); exit(2) }
            }
            RunLoop.main.run(); return
        }
        if CommandLine.arguments.dropFirst().first == "--workbench-local-speech-summary" {
            guard CommandLine.arguments.count == 4 else { exit(2) }
            let source = URL(fileURLWithPath: CommandLine.arguments[2]), model = CommandLine.arguments[3]
            Task { @MainActor in
                do { let count = try await LocalRecordingSpeechEvaluation.summarize(evaluation: source, modelName: model); print("English-only local summary validated; \(count) source sections processed. No task or account was changed."); exit(0) }
                catch { fputs("Local English summary could not pass validation; no cloud fallback or task save.\n", stderr); exit(2) }
            }
            RunLoop.main.run(); return
        }
        if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--workbench-whisper-evaluate" {
            let folder = URL(fileURLWithPath: CommandLine.arguments[2]), manifest = URL(fileURLWithPath: CommandLine.arguments[3])
            Task { @MainActor in
                do {
                    let results = try await LocalSpeechEvaluation.run(folder: folder, manifest: manifest)
                    let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    print(String(decoding: try encoder.encode(results), as: UTF8.self)); exit(results.allSatisfy(\.passed) ? 0 : 1)
                } catch { fputs("Synthetic local speech evaluation failed: \(error.localizedDescription)\n", stderr); exit(2) }
            }
            RunLoop.main.run(); return
        }
        if CommandLine.arguments.count == 4, ["--workbench-whisper-smoke","--workbench-whisper-mixed-smoke","--workbench-whisper-mixed-hindi-smoke"].contains(CommandLine.arguments[1]) {
            let folder = URL(fileURLWithPath:CommandLine.arguments[2]), audio = URL(fileURLWithPath:CommandLine.arguments[3])
            let mixed = CommandLine.arguments[1] != "--workbench-whisper-smoke"
            let language: LocalWhisperLanguage = CommandLine.arguments[1] == "--workbench-whisper-mixed-hindi-smoke" ? .hindi : .automatic
            Task { @MainActor in
                do { print(try await LocalSpeechExecutionChecks.smoke(folder:folder,audio:audio,mixed:mixed,language:language)); exit(0) }
                catch { fputs("Offline Whisper fixture failed: \(error.localizedDescription)\n",stderr); exit(1) }
            }
            RunLoop.main.run(); return
        }
        if CommandLine.arguments == [CommandLine.arguments[0], "--workbench-model-checks"] {
            Task { @MainActor in
                do { let count = try await WorkbenchExecutionChecks.run(); print("\(count)/\(count) app action execution checks passed (temporary stores, no connectors or GUI)."); exit(0) }
                catch { fputs(error.localizedDescription+"\n", stderr); exit(1) }
            }
            RunLoop.main.run()
            return
        }
        if CommandLine.arguments == [CommandLine.arguments[0], "--workbench-chat-model-checks"] {
            Task { @MainActor in
                do { let count = try await WorkbenchExecutionChecks.chatModelChecks(); print("\(count)/\(count) live on-device chat checks passed (synthetic text; no capture or connectors)."); exit(0) }
                catch { fputs(error.localizedDescription+"\n", stderr); exit(1) }
            }
            RunLoop.main.run()
            return
        }
        if CommandLine.arguments == [CommandLine.arguments[0], "--workbench-local-model-checks"] {
            Task { @MainActor in
                do { let count = try await WorkbenchExecutionChecks.modelChecks(); print("\(count)/\(count) live on-device fixture checks passed (synthetic text; no capture or connectors)."); exit(0) }
                catch { fputs(error.localizedDescription+"\n", stderr); exit(1) }
            }
            RunLoop.main.run()
            return
        }
        if CommandLine.arguments == [CommandLine.arguments[0], "--workbench-fixture-checks"] {
            Task { @MainActor in
                do { let count = try await RenderedFixtureChecks.run(); print("\(count)/\(count) rendered-fixture isolation checks passed (no GUI or real accounts)."); exit(0) }
                catch { fputs(error.localizedDescription+"\n", stderr); exit(1) }
            }
            RunLoop.main.run(); return
        }
        let fixture: RenderedFixtureConfiguration?
        do { fixture = try RenderedFixtureConfiguration.parse(arguments: CommandLine.arguments, bundledFixture: Bundle.main.object(forInfoDictionaryKey: "WorkHubSyntheticFixtures") as? Bool == true) }
        catch { fputs(error.localizedDescription+"\n", stderr); exit(64) }
        let currentProcessID = ProcessInfo.processInfo.processIdentifier
        if let existingApp = NSWorkspace.shared.runningApplications.first(where: { app in
            app.processIdentifier != currentProcessID &&
            WorkHubLaunchPolicy.isWorkHubProcess(
                bundleURL: app.bundleURL,
                executableURL: app.executableURL,
                bundleIdentifier: app.bundleIdentifier
            )
        }) {
            if fixture != nil { fputs("Work Hub is already running. Fixture mode did not open or activate another copy.\n", stderr); return }
            WorkHubLaunchSignal.requestDashboardOpen()
            existingApp.activate(options: [.activateAllWindows])
            return
        }

        if let bundleID = Bundle.main.bundleIdentifier {
            let runningProcessIDs = NSRunningApplication
                .runningApplications(withBundleIdentifier: bundleID)
                .map(\.processIdentifier)
            if let existingProcessID = WorkHubLaunchPolicy.existingProcessID(
                currentProcessID: currentProcessID,
                runningProcessIDs: runningProcessIDs
            ), let existingApp = NSRunningApplication(processIdentifier: existingProcessID) {
                if fixture != nil { fputs("Work Hub is already running. Fixture mode did not open or activate another copy.\n", stderr); return }
                WorkHubLaunchSignal.requestDashboardOpen()
                existingApp.activate(options: [.activateAllWindows])
                return
            }
        }

        let instanceLock: WorkHubInstanceLock
        do {
            let lockURL = WorkHubInstanceLock.applicationLockURL()
            guard let acquiredLock = try WorkHubInstanceLock.acquire(at: lockURL) else {
                if fixture != nil { fputs("Work Hub's single-instance lock is in use. No fixture window was opened.\n", stderr); return }
                // Another copy may use a different bundle identifier, so it
                // is not discoverable by bundle ID. Use the lock owner's PID
                // only if it still identifies Work Hub; PIDs can be reused.
                if let processID = WorkHubInstanceLock.existingProcessID(at: lockURL),
                   let existingApp = NSRunningApplication(processIdentifier: processID),
                   WorkHubLaunchPolicy.isWorkHubProcess(
                    bundleURL: existingApp.bundleURL,
                    executableURL: existingApp.executableURL,
                    bundleIdentifier: existingApp.bundleIdentifier
                   ) {
                    WorkHubLaunchSignal.requestDashboardOpen()
                    existingApp.activate(options: [.activateAllWindows])
                }
                return
            }
            instanceLock = acquiredLock
        } catch {
            fputs("Work Hub could not acquire its single-instance lock: \(error)\n", stderr)
            return
        }

        if let fixture {
            do {
                let session = try RenderedFixtureSession(configuration: fixture)
                let app = NSApplication.shared, delegate = RenderedFixtureApplicationDelegate(session: session)
                app.delegate = delegate; app.setActivationPolicy(.regular)
                withExtendedLifetime((instanceLock, delegate)) { app.run() }
                session.close()
            } catch { fputs("Fixture setup failed: "+error.localizedDescription+"\n", stderr); exit(1) }
            return
        }

        let app = NSApplication.shared
        if let icon = WorkHubBranding.appIcon {
            app.applicationIconImage = icon
        }
        let delegate = WorkHubApplicationDelegate()
        app.delegate = delegate
        configureMainMenu(for: app, delegate: delegate)
        app.setActivationPolicy(.regular)
        withExtendedLifetime(instanceLock) {
            app.run()
        }
    }

    @MainActor
    static func configureMainMenu(for application: NSApplication, delegate: WorkHubApplicationDelegate) {
        let mainMenu = NSMenu()
        let applicationItem = NSMenuItem()
        let applicationMenu = NSMenu(title: "Work Hub")
        applicationMenu.addItem(withTitle: "About Work Hub", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        applicationMenu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(WorkHubApplicationDelegate.showSettingsWindow(_:)), keyEquivalent: ",")
        settings.tag = HubPage.connections.rawValue
        settings.target = delegate
        applicationMenu.addItem(settings)
        applicationMenu.addItem(withTitle: "Hide Work Hub", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        applicationMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        applicationMenu.items.last?.keyEquivalentModifierMask = [.command, .option]
        applicationMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(withTitle: "Quit Work Hub", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        applicationItem.submenu = applicationMenu
        mainMenu.addItem(applicationItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        let askWorkHub = NSMenuItem(
            title: "Ask Work Hub…",
            action: #selector(WorkHubApplicationDelegate.askWorkHubFromFileMenu(_:)),
            keyEquivalent: "k"
        )
        askWorkHub.keyEquivalentModifierMask = [.command]
        askWorkHub.target = delegate
        fileMenu.addItem(askWorkHub)
        fileMenu.addItem(.separator())
        let newTask = NSMenuItem(
            title: "New Today Task",
            action: #selector(WorkHubApplicationDelegate.newTodayTaskFromFileMenu(_:)),
            keyEquivalent: "n"
        )
        newTask.keyEquivalentModifierMask = [.command]
        newTask.target = delegate
        fileMenu.addItem(newTask)
        let speakTask = NSMenuItem(title:"Speak a Task…",action:#selector(WorkHubApplicationDelegate.speakTaskFromMenu(_:)),keyEquivalent:"d")
        speakTask.keyEquivalentModifierMask = [.command,.shift]; speakTask.target = delegate
        fileMenu.addItem(speakTask)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        // Standard first-responder editing actions make Command-V work in all
        // native text fields, including the secure provider-token fields.
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: NSSelectorFromString("redo:"), keyEquivalent: "z")
        editMenu.items.last?.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: NSSelectorFromString("cut:"), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: NSSelectorFromString("copy:"), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: NSSelectorFromString("paste:"), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: NSSelectorFromString("selectAll:"), keyEquivalent: "a")
        editMenu.addItem(.separator())
        let find = NSMenuItem(title: "Find in Loaded Items", action: #selector(WorkHubApplicationDelegate.findInLoadedItems(_:)), keyEquivalent: "f")
        find.target = delegate
        editMenu.addItem(find)
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let meetingsItem = NSMenuItem(), meetingsMenu = NSMenu(title:"Meetings")
        for (title,selector,key) in [
            ("Meeting Notes…",#selector(WorkHubApplicationDelegate.meetingNotesFromMenu(_:)),"m"),
            ("Return to Current Notes",#selector(WorkHubApplicationDelegate.currentNotesFromMenu(_:)),""),
            ("Saved Meeting Notes…",#selector(WorkHubApplicationDelegate.savedNotesFromMenu(_:)),"")
        ] {
            let item = NSMenuItem(title:title,action:selector,keyEquivalent:key)
            item.target = delegate; item.keyEquivalentModifierMask = [.command,.shift]; meetingsMenu.addItem(item)
        }
        meetingsMenu.addItem(.separator())
        let pause = NSMenuItem(title:"Pause Transcription",action:#selector(WorkHubApplicationDelegate.pauseCaptureFromMenu(_:)),keyEquivalent:"")
        pause.target = delegate; meetingsMenu.addItem(pause)
        let stop = NSMenuItem(title:"Stop Transcription",action:#selector(WorkHubApplicationDelegate.stopCaptureFromMenu(_:)),keyEquivalent:".")
        stop.target = delegate; meetingsMenu.addItem(stop)
        meetingsItem.submenu = meetingsMenu

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Show Work Hub", action: #selector(WorkHubApplicationDelegate.showDashboardFromWindowMenu(_:)), keyEquivalent: "0")
        windowMenu.items.forEach { $0.target = delegate }
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        for (index,page) in HubPage.navigationOrder.enumerated() {
            let item = NSMenuItem(
                title: page.title,
                action: #selector(WorkHubApplicationDelegate.showPageFromViewMenu(_:)),
                keyEquivalent: String(index + 1)
            )
            item.tag = page.rawValue
            item.keyEquivalentModifierMask = [.command]
            item.target = delegate
            viewMenu.addItem(item)
        }
        viewMenu.addItem(.separator())
        let refresh = NSMenuItem(
            title: "Refresh Connected Sources",
            action: #selector(WorkHubApplicationDelegate.refreshConnectedSourcesFromViewMenu(_:)),
            keyEquivalent: "r"
        )
        refresh.keyEquivalentModifierMask = [.command]
        refresh.target = delegate
        viewMenu.addItem(refresh)
        let desktopToday = NSMenuItem(
            title: "Show Today on Desktop",
            action: #selector(WorkHubApplicationDelegate.showDesktopTodayPanelFromWindowMenu(_:)),
            keyEquivalent: ""
        )
        desktopToday.target = delegate
        viewMenu.addItem(desktopToday)
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)
        mainMenu.addItem(meetingsItem)
        mainMenu.addItem(windowItem)
        let helpItem = NSMenuItem(), helpMenu = NSMenu(title:"Help")
        let guide = NSMenuItem(title:"Work Hub Guide",action:#selector(WorkHubApplicationDelegate.helpFromMenu(_:)),keyEquivalent:"")
        guide.target = delegate; helpMenu.addItem(guide); helpItem.submenu = helpMenu; mainMenu.addItem(helpItem)
        application.helpMenu = helpMenu
        application.windowsMenu = windowMenu
        application.mainMenu = mainMenu
    }
}

@MainActor
final class WorkHubApplicationDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, NSMenuItemValidation {
    @objc func findInLoadedItems(_ sender: Any?) { NotificationCenter.default.post(name: NativeWorkflowModel.focusSearch, object: nil) }
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var windowController: WorkHubWindowController?
    private var desktopTodayPanel: NSPanel?
    private var openDashboardObserver: NSObjectProtocol?
    private var credentialSessionObservers: [NSObjectProtocol] = []
    private var captureObservation: AnyCancellable?
    private var quickActions: QuickAccessActions {
        .init(ask:{ [weak self] in self?.openDashboard(askingAssistant:true) },addTask:{ [weak self] in self?.openDashboard(addingTodayTask:true) },meetingNotes:{ [weak self] in self?.meetingNotesFromMenu(nil) },savedNotes:{ [weak self] in self?.savedNotesFromMenu(nil) },settings:{ [weak self] in self?.showSettingsWindow(nil) })
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        observeCredentialSession()
        if let icon = WorkHubBranding.appIcon { NSApp.applicationIconImage = icon }
        openDashboardObserver = DistributedNotificationCenter.default().addObserver(
            forName: WorkHubLaunchSignal.openDashboard,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.openDashboard() }
        }
        if !WorkHubRuntimeMode.isSourceRun {
            UNUserNotificationCenter.current().delegate = self
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem?.button?.image = NSImage(systemSymbolName: "square.grid.2x2.fill", accessibilityDescription: "Work Hub")
        statusItem?.button?.target = self
        statusItem?.button?.action = #selector(togglePopover)
        statusItem?.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
        statusItem?.button?.toolTip = "Work Hub · Ask, tasks and meeting notes. Right-click for quick commands."
        popover.behavior = .transient
        popover.contentViewController = QuickPanelController(
            openDashboard: { [weak self] in self?.openDashboard() },
            refreshSources: { [weak self] in self?.refreshFromQuickAccess() },
            openDesktopPanel: { [weak self] in self?.openDesktopTodayPanel() },
            quickActions:quickActions
        )
        captureObservation = MeetingAssistant.shared.$state.combineLatest(MeetingAssistant.shared.$elapsedSeconds).sink { [weak self] _,_ in
            Task { @MainActor in self?.updateCaptureIndicator() }
        }
        DispatchQueue.main.async { [weak self] in self?.openDashboard() }
    }

    private func observeCredentialSession() {
        let distributed = DistributedNotificationCenter.default()
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            credentialSessionObservers.append(distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { _ in
                if name == "com.apple.screenIsLocked" { ConnectorCredentialStore.shared.suspend() }
                else { ConnectorCredentialStore.shared.resume() }
            })
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            credentialSessionObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { _ in
                if name == NSWorkspace.willSleepNotification { ConnectorCredentialStore.shared.discardCachedValues() }
                else { ConnectorCredentialStore.shared.suspend() }
            })
        }
        credentialSessionObservers.append(workspace.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { _ in
            ConnectorCredentialStore.shared.resume()
        })
    }

    func applicationWillTerminate(_ notification: Notification) {
        ConnectorCredentialStore.shared.clear()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openDashboard() }
        return true
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            popover.performClose(nil)
            NSMenu.popUpContextMenu(quickCommandMenu(),with:event,for:button)
            return
        }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            (popover.contentViewController as? QuickPanelController)?.refreshLocalSummary()
            let available = (button.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 700
            popover.contentSize = NSSize(width:340,height:min(600,max(320,available-50)))
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    private func openDashboard(
        refreshSources: Bool = false,
        page: HubPage? = nil,
        addingTodayTask: Bool = false,
        askingAssistant: Bool = false
    ) {
        popover.performClose(nil)
        if let windowController {
            activateAppAndBringForward(windowController)
            windowController.showWindow(nil)
            windowController.window?.makeKeyAndOrderFront(nil)
            if let page { windowController.showPage(page) }
            if refreshSources { windowController.refreshOverviewFromQuickPanel() }
            if addingTodayTask { windowController.addTodayTask() }
            if askingAssistant { windowController.askLocalAssistant() }
            return
        }
        let controller = WorkHubWindowController()
        windowController = controller
        activateAppAndBringForward(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        if let page { controller.showPage(page) }
        if refreshSources { controller.refreshOverviewFromQuickPanel() }
        if addingTodayTask { controller.addTodayTask() }
        if askingAssistant { controller.askLocalAssistant() }
    }

    private func openDesktopTodayPanel() {
        if let desktopTodayPanel {
            (desktopTodayPanel.contentViewController as? QuickPanelController)?.refreshLocalSummary()
            _ = NSRunningApplication.current.activate(options: [.activateAllWindows])
            desktopTodayPanel.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 500),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "Today · Work Hub"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.setFrameAutosaveName("WorkHubDesktopTodayPanel")
        if !panel.setFrameUsingName("WorkHubDesktopTodayPanel"), let screen = NSScreen.main {
            let visible = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: visible.maxX - panel.frame.width - 24, y: visible.maxY - panel.frame.height - 24))
        }
        panel.contentViewController = QuickPanelController(
            openDashboard: { [weak self] in self?.openDashboard() },
            refreshSources: { [weak self] in self?.refreshFromQuickAccess() },
            quickActions:quickActions
        )
        desktopTodayPanel = panel
        _ = NSRunningApplication.current.activate(options: [.activateAllWindows])
        panel.makeKeyAndOrderFront(nil)
    }

    @objc func showDashboardFromWindowMenu(_ sender: Any?) {
        openDashboard()
    }

    @objc func showSettingsWindow(_ sender: Any?) {
        popover.performClose(nil)
        if windowController == nil { windowController = WorkHubWindowController() }
        (windowController?.window?.contentViewController as? DashboardController)?.openSettingsWindow()
    }

    @objc func showPageFromViewMenu(_ sender: NSMenuItem) {
        guard let page = HubPage(rawValue: sender.tag) else { return }
        openDashboard(page: page)
    }

    @objc func refreshConnectedSourcesFromViewMenu(_ sender: Any?) {
        openDashboard(refreshSources: true)
    }

    @objc func newTodayTaskFromFileMenu(_ sender: Any?) {
        openDashboard(addingTodayTask: true)
    }

    @objc func askWorkHubFromFileMenu(_ sender: Any?) {
        openDashboard(askingAssistant: true)
    }

    @objc func showDesktopTodayPanelFromWindowMenu(_ sender: Any?) {
        openDesktopTodayPanel()
    }

    @objc func meetingNotesFromMenu(_ sender: Any?) { openDashboard(); windowController?.presentVoice(.meeting) }
    private func refreshFromQuickAccess() {
        if let windowController { windowController.refreshOverviewFromQuickPanel() }
        else { openDashboard(refreshSources:true) }
    }
    @objc func speakTaskFromMenu(_ sender: Any?) { openDashboard(); windowController?.presentVoice(.task) }
    @objc func currentNotesFromMenu(_ sender: Any?) { popover.performClose(nil); MeetingAssistant.shared.revealCurrentSession() }
    @objc func savedNotesFromMenu(_ sender: Any?) { openDashboard(); windowController?.showSavedNotes() }
    @objc func helpFromMenu(_ sender: Any?) { popover.performClose(nil); if windowController == nil { windowController = WorkHubWindowController() }; windowController?.showHelp() }
    @objc func pauseCaptureFromMenu(_ sender: Any?) { if CapturePresentation(state:MeetingAssistant.shared.state).canPause { MeetingAssistant.shared.stop(paused:true) } }
    @objc func stopCaptureFromMenu(_ sender: Any?) { if CapturePresentation(state:MeetingAssistant.shared.state).canStop { MeetingAssistant.shared.stop() } }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let presentation = CapturePresentation(state:MeetingAssistant.shared.state)
        if item.action == #selector(pauseCaptureFromMenu(_:)) { return presentation.canPause }
        if item.action == #selector(stopCaptureFromMenu(_:)) { return presentation.canStop }
        return true
    }
    private func updateCaptureIndicator() {
        guard let button = statusItem?.button else { return }
        let capture = MeetingAssistant.shared, presentation = CapturePresentation(state:capture.state)
        statusItem?.length = presentation.showsActivity ? NSStatusItem.variableLength : NSStatusItem.squareLength
        button.image = NSImage(systemSymbolName:presentation.symbol,accessibilityDescription:"Work Hub · "+presentation.label)
        button.image?.isTemplate = true
        button.title = presentation.showsActivity ? " "+(capture.state == "Paused" ? "Paused" : capture.elapsedLabel) : ""
        button.font = .monospacedDigitSystemFont(ofSize:11,weight:.medium)
        button.toolTip = "Work Hub · "+presentation.label+". Click for Today and notes; right-click for commands."
        button.setAccessibilityLabel("Work Hub · "+presentation.label+(presentation.showsActivity ? " · "+capture.elapsedLabel : ""))
    }
    private func quickCommandMenu() -> NSMenu {
        let menu = NSMenu(title:"Work Hub")
        for (title,symbol,selector) in [
            ("Ask Work Hub…","sparkles",#selector(askWorkHubFromFileMenu(_:))),
            ("Add Task…","plus",#selector(newTodayTaskFromFileMenu(_:))),
            ("Meeting Notes…","waveform",#selector(meetingNotesFromMenu(_:))),
            ("Speak a Task…","mic",#selector(speakTaskFromMenu(_:))),
            ("Saved Meeting Notes…","note.text",#selector(savedNotesFromMenu(_:))),
            ("Pause Transcription","pause",#selector(pauseCaptureFromMenu(_:))),
            ("Stop Transcription","stop",#selector(stopCaptureFromMenu(_:)))
        ] { let item = NSMenuItem(title:title,action:selector,keyEquivalent:""); item.target = self; item.image = NSImage(systemSymbolName:symbol,accessibilityDescription:nil); menu.addItem(item) }
        menu.addItem(.separator())
        let settings = NSMenuItem(title:"Settings…",action:#selector(showSettingsWindow(_:)),keyEquivalent:"");settings.target = self;menu.addItem(settings)
        menu.addItem(withTitle:"Quit Work Hub",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"")
        return menu
    }

    private func activateAppAndBringForward(_ controller: WorkHubWindowController) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        controller.window?.orderFrontRegardless()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let followUpVersion = response.notification.request.content.userInfo["followUpVersion"] as? String
        let sourceTokens = response.notification.request.content.userInfo[SourceEventNotifications.tokenKey] as? [String]
        let action = response.actionIdentifier
        let isTest = response.notification.request.identifier == FollowUpNotifications.testID && response.notification.request.content.categoryIdentifier == FollowUpNotifications.testCategory
        completionHandler()
        Task { @MainActor [weak self] in
            if isTest {
                await FollowUpNotifications.shared.respondToTest(action: action)
                if action != FollowUpNotifications.testSnoozeAction {
                    self?.openDashboard()
                    (self?.windowController?.window?.contentViewController as? DashboardController)?.showNotificationTest()
                }
                return
            }
            // Reminder actions are background operations; do not steal focus
            // from the app the user is working in when they choose Snooze.
            if let followUpVersion, followUpVersion.count == 64, action == FollowUpNotifications.snoozeAction {
                (self?.windowController?.window?.contentViewController as? DashboardController)?.handleFollowUp(version: followUpVersion, action: action)
                return
            }
            self?.openDashboard()
            if let sourceTokens, !sourceTokens.isEmpty, sourceTokens.count <= 50, sourceTokens.allSatisfy(SourceNotificationStateStore.validToken) {
                (self?.windowController?.window?.contentViewController as? DashboardController)?.handleSourceAlert(tokens: Set(sourceTokens))
            }
            if let followUpVersion, followUpVersion.count == 64 {
                (self?.windowController?.window?.contentViewController as? DashboardController)?.handleFollowUp(version: followUpVersion, action: action)
            }
        }
    }
}

final class WorkHubWindowController: NSWindowController {
    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Work Hub"
        window.toolbarStyle = .unified
        window.minSize = NSSize(width: 850, height: 620)
        window.isReleasedWhenClosed = false
        if WorkHubRuntimeMode.isSourceRun {
            // SwiftPM launches outside Launch Services, so AppKit can create
            // the window in a background Space. Put the one source-run window
            // in the user's current Space when it opens.
            window.collectionBehavior.insert(.moveToActiveSpace)
        }
        let uiQA = ProcessInfo.processInfo.arguments.contains("--ui-qa")
        if !uiQA {
            window.setFrameAutosaveName("WorkHubDashboard")
            if !window.setFrameUsingName("WorkHubDashboard") { window.center() }
        }
        window.contentViewController = DashboardController()
        super.init(window: window)
        if uiQA && ProcessInfo.processInfo.arguments.contains("--ui-qa-compact") {
            window.setFrame(NSRect(x: 30, y: 40, width: 850, height: 620), display: true)
        }
    }

    required init?(coder: NSCoder) { nil }

    func refreshOverviewFromQuickPanel() {
        (window?.contentViewController as? DashboardController)?.refreshOverviewFromQuickPanel()
    }

    func showPage(_ page: HubPage) {
        (window?.contentViewController as? DashboardController)?.showPage(page)
    }

    func addTodayTask() {
        (window?.contentViewController as? DashboardController)?.addTodayTaskFromMenu()
    }

    func askLocalAssistant() {
        (window?.contentViewController as? DashboardController)?.openLocalAssistantFromMenu()
    }
    func presentVoice(_ purpose: MeetingAssistant.Purpose) { (window?.contentViewController as? DashboardController)?.presentVoiceFromMenu(purpose) }
    func showSavedNotes() { (window?.contentViewController as? DashboardController)?.showSavedNotesFromMenu() }
    func showHelp() { (window?.contentViewController as? DashboardController)?.showHelpFromMenu() }
}
