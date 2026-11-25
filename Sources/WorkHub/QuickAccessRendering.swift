import AppKit
import SwiftUI
import WorkHubCore

/// Offscreen artifact rendering only. No ordered windows, event injection,
/// capture singleton, DashboardController, providers or personal stores.
@MainActor enum QuickAccessRendering {
    static func run(output: URL) throws {
        let fm = FileManager.default
        guard output.isFileURL, !fm.fileExists(atPath:output.path), output.standardizedFileURL.resolvingSymlinksInPath().path == output.standardizedFileURL.path else { throw LocalModelError.invalid }
        try fm.createDirectory(at:output,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let application = NSApplication.shared; application.setActivationPolicy(.prohibited)
        let suite = "WorkHub.QuickAccessRender."+UUID().uuidString, defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        defaults.set("/tmp/workhub-invented-model",forKey:"workHubWhisperFolderV1")
        let setup = LocalModelSetup(isolated:true,root:output.appendingPathComponent("unused-models"))
        let model = MeetingAssistant(defaults:defaults,modelSetup:setup,projectLoader:{ [] })
        let local = try LocalOllamaMeetingModel(name:"fixture:4b",digest:String(repeating:"a",count:64))
        setup.models = [local]; model.chooseSummaryModel(local.id)
        let actions = QuickAccessActions(ask:{},addTask:{},meetingNotes:{},savedNotes:{},settings:{})
        func save(_ view: NSView, name: String, width: CGFloat, height: CGFloat, dark: Bool = false) throws {
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:width,height:height),styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false; window.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
            window.contentView = view; view.frame = NSRect(x:0,y:0,width:width,height:height)
            view.wantsLayer = true
            window.appearance?.performAsCurrentDrawingAppearance { view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor }
            defer { window.contentView = nil; window.close() }
            for _ in 0..<4 { view.needsLayout = true; view.layoutSubtreeIfNeeded(); RunLoop.main.run(until:Date.now.addingTimeInterval(0.05)) }
            guard let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw LocalModelError.invalid }
            view.cacheDisplay(in:view.bounds,to:rep)
            guard let data = rep.representation(using:.png,properties:[:]), data.count > 1000 else { throw LocalModelError.invalid }
            let url = output.appendingPathComponent(name+".png"); try data.write(to:url,options:.withoutOverwriting); try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        }
        let delegate = WorkHubApplicationDelegate()
        WorkHubMain.configureMainMenu(for:application,delegate:delegate)
        guard let menus = application.mainMenu else { throw LocalModelError.invalid }
        var shortcuts = Set<String>()
        func check(_ menu: NSMenu) throws {
            for item in menu.items {
                if let target = item.target as? WorkHubApplicationDelegate, let action = item.action { guard target.responds(to:action) else { throw LocalModelError.invalid } }
                if !item.keyEquivalent.isEmpty { guard shortcuts.insert(String(item.keyEquivalentModifierMask.rawValue)+":"+item.keyEquivalent).inserted else { throw LocalModelError.invalid } }
                if let submenu = item.submenu { try check(submenu) }
            }
        }
        try check(menus)
        for (name,state) in [("menu-ready","Idle"),("menu-listening","Listening"),("menu-paused","Paused")] {
            model.state = state; model.elapsedSeconds = state == "Idle" ? 0 : 11_048
            let controller = QuickPanelController(openDashboard:{},refreshSources:{},openDesktopPanel:{},quickActions:actions,captureModel:model,synthetic:true)
            controller.loadView(); controller.refreshLocalSummary()
            try save(controller.view,name:name,width:340,height:600,dark:state == "Paused")
        }
        model.state = "Idle"; model.elapsedSeconds = 0
        model.status = "Nothing is listening. Choose your meeting app after confirming participant permission."
        try save(NSHostingView(rootView:MeetingAssistantView(model:model)),name:"meeting-minimum",width:560,height:540)
        try save(NSHostingView(rootView:MeetingAssistantView(model:model)),name:"meeting-large",width:900,height:850)
        model.state = "Listening"; model.elapsedSeconds = 11_048; model.compact = true
        model.status = "Listening locally. The transcript stays on this Mac; Pause and Stop remain available."
        try save(NSHostingView(rootView:MeetingAssistantView(model:model)),name:"meeting-compact",width:620,height:240,dark:true)
        let session = try RenderedFixtureSession(configuration:.init())
        defer { session.close() }
        session.model.dailyCheckIn = .init(date:.now,title:"Ready to wrap up?",detail:"Review local tasks, meeting choices and follow-ups when you're ready. Source snapshots may be stale.",actionTitle:"Review day",perform:{},dismiss:{})
        try save(NSHostingView(rootView:NativeWorkflowShell(model:session.model,legacyView:NSView())),name:"today-checkin-minimum",width:850,height:620)
    }
}
