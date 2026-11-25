import Foundation
import WorkHubCore

/// Exercises the actual fixture factory, callbacks and service adapters without
/// NSApplication, an NSWindow, a provider, a broker or an audio session.
@MainActor
enum RenderedFixtureChecks {
    static func run() async throws -> Int {
        var count = 0
        func expect(_ condition: @autoclosure () throws -> Bool, _ detail: String) throws {
            guard try condition() else { throw FixtureFailure(detail) }; count += 1
        }
        let session = try RenderedFixtureSession(configuration: .init()), model = session.model
        defer { session.close() }
        let urls = [model.taskStore.fileURL, model.workflowStore.fileURL, model.organizationStore.fileURL, model.notesStore.fileURL, model.meetingStore.fileURL]
        try expect(model.isFixture && urls.allSatisfy { $0.deletingLastPathComponent() == session.root } && model.defaults === session.defaults, "Fixture stores/preferences were not injected")
        let permissions = try FileManager.default.attributesOfItem(atPath: session.root.path)[.posixPermissions] as? Int
        try expect(permissions == 0o700 && session.suiteName.hasPrefix("WorkHub.RenderedFixtures."), "Fixture directory/preferences are not private and unique")
        try expect(model.tasks.count == 3 && model.tasks.filter { $0.state == .completed }.count == 1 && model.organization.projects.count == 1 && model.savedMeetingNotes.count == 1, "Fixture local work is missing")
        try expect(model.attention.count == 2 && model.reviews.count == 1 && model.calendarMeetings.count == 2 && model.inventory?.applications.count == 2 && model.piUsage.totalTokens == 70_000, "Synthetic surface data missing")
        try expect(model.organization.contexts.values.contains { $0.plan?.steps.count == 3 } && !model.followUpCommitments.isEmpty, "Synthetic plan and waiting state missing")
        model.showSavedAccess(); try expect(!model.savedAccessPresented && model.notice?.contains("Keychain") == true, "Fixture opened saved access")
        model.openSettings(0); try expect(!model.legacySettingsPresented, "Fixture opened real account forms")
        model.openLocalAgent("Plan fixture work")
        model.openLocalCodeReview(model.reviews[0])
        try expect(model.localAgentSession == nil && model.localReviewSession == nil,"Fixture agent/code-review path reached real models or provider code")
        model.presentVoice(purpose: .meeting); try expect(model.notice?.contains("capture") == true, "Fixture voice gate missing")
        model.exportLocalWork(); model.importLocalWork(); model.chooseReviewedNotesRestore(); model.exportReviewedNotes(model.savedMeetingNotes, markdown: false)
        try expect(!model.workRecoveryBusy && model.workRecoverySession == nil && model.notesRestore == nil && model.notice?.contains("export") == true, "Fixture opened file import/export")
        let followUps = model.followUpNotifications
        followUps.configure(); followUps.reconcile(model.followUpCommitments); followUps.test()
        followUps.test(ignoreQuietHours: true); await followUps.inspectTest(); followUps.clearTest()
        await followUps.respondToTest(action: FollowUpNotifications.testSnoozeAction)
        _ = await followUps.applyEnabled(true)
        await followUps.respond(version: "fixture", action: FollowUpNotifications.snoozeAction)
        try expect(!followUps.busy && followUps.authorization == "Not requested in fixtures" && followUps.status.contains("Synthetic fixture") && session.defaults.bool(forKey: "workHubFollowUpAlertsEnabledV1"), "Fixture follow-ups escaped their isolated adapter")
        let feeds = model.usageFeeds, snapshot = feeds.snapshots
        feeds.reload(); feeds.readCodex(); feeds.showClaudeSetup()
        try expect(feeds.snapshots == snapshot && !feeds.busy && feeds.status.contains("Synthetic fixture"), "Fixture usage adapter performed an external action")
        let readiness = LocalModelReadiness(isolated: true); readiness.check()
        try expect(!readiness.busy && readiness.models.isEmpty && readiness.result.contains("disabled"), "Fixture probed local models")
        let installation = LocalModelSetup(isolated:true,root:session.root.appendingPathComponent("models"))
        installation.installSpeech(); installation.installOllama(.compact); installation.checkOllama(); installation.openOllama(); installation.cancel()
        try expect(!installation.busy && installation.models.isEmpty && installation.installedSpeech == nil && !FileManager.default.fileExists(atPath:session.root.appendingPathComponent("models").path),"Fixture model installation reached disk or services")
        model.open(URL(string: "https://example.com")!); try expect(model.notice?.contains("browser") == true, "Fixture opened a browser")
        model.joinMeeting(model.calendarMeetings[0]); try expect(model.meetingActions.isEmpty && model.notice?.contains("not opened") == true, "Fixture launched/joined a meeting")
        model.sensei(model.reviews[0]); model.ask(); try expect(model.notice?.contains("generation is disabled") == true, "Fixture launched an agent/model")
        var sourceReads = 0
        model.readGmailSearch = { _, _ in sourceReads += 1; throw WorkbenchReadError.unavailable }
        do { _ = try await model.executeWorkbenchRead(.searchGmail(try .init(text: "synthetic", window: .week)), expectedScope: "fixture"); throw FixtureFailure("Fixture provider read escaped") } catch WorkbenchReadError.fixture { count += 1 }
        try expect(sourceReads == 0, "Fixture read dispatcher reached a source callback")
        guard let fixtureDraft = model.emailDrafts.first else { throw FixtureFailure("Synthetic reviewed email draft missing") }
        model.openSavedEmailDraft(fixtureDraft.id)
        guard let editor = model.emailDraftEditor else { throw FixtureFailure("Fixture draft editor unavailable") }
        try expect(model.saveEmailDraft(editor, text: "Synthetic reviewed edited reply") && model.emailDrafts.first?.draft.text == "Synthetic reviewed edited reply", "Fixture draft edit escaped or failed actual local storage")
        model.undoOrganization()
        try expect(model.emailDrafts.first?.draft == fixtureDraft.draft && model.organization.schemaVersion == 3, "Fixture draft Undo did not preserve complete synthetic work")
        var slackReads = 0
        model.readSlackMessages = { _,_ in slackReads += 1; throw WorkbenchReadError.unavailable }
        do { _ = try await model.executeWorkbenchRead(.readSlack(try .init(feed:.privateDMs,window:.today)),expectedScope:"fixture"); throw FixtureFailure("Fixture Slack read escaped") } catch WorkbenchReadError.fixture { count += 1 }
        try expect(slackReads == 0,"Fixture Slack dispatcher reached source transport")
        let originalWork = try urls.map { FileManager.default.fileExists(atPath: $0.path) ? try Data(contentsOf: $0) : nil }
        for state in RenderedFixtureConfiguration.State.allCases {
            session.apply(state)
            try expect(model.status.contains(state.rawValue) && (try urls.map { FileManager.default.fileExists(atPath: $0.path) ? try Data(contentsOf: $0) : nil }) == originalWork, "Fixture source-state transition changed local work")
            switch state {
            case .disconnected: try expect(model.attention.isEmpty && model.calendarSource.status() == .disconnected && !model.routerConnected, "Disconnected fixture is ambiguous")
            case .loading: try expect(model.isRefreshing && model.calendarSource.status() == .loading, "Loading fixture missing")
            case .error: try expect(model.error != nil && !model.attention.isEmpty && model.calendarSource.status() == .error, "Error fixture lost cached work")
            case .stale: try expect(!model.reviews[0].sourceFresh && model.calendarSource.status() == .stale, "Stale fixture presented current evidence")
            case .sample: try expect(model.calendarSource.status() == .partial && model.inventory != nil, "Sample fixture lost partial disclosure")
            }
        }
        session.apply(.sample)
        model.capturePresented = true
        model.saveTask(title: "Temporary edited task", detail: "Synthetic", date: .now, priority: .high, editing: nil)
        try expect(model.tasks.count == 4 && !model.capturePresented, "Fixture task capture does not use the actual local workflow")
        model.undoCapture(); try expect(model.tasks.count == 3 && model.undoTask == nil, "Fixture Undo escaped or failed")
        session.captureRecoveryFixture()
        guard let archive = session.recoveryArchive else { throw FixtureFailure("Synthetic recovery backup failed") }
        let beforeRecovery = try urls.map { FileManager.default.fileExists(atPath: $0.path) ? try Data(contentsOf: $0) : nil }
        session.changeRecoveryFixture()
        let recovery = try model.localWorkRecoveryStore(), preview = try recovery.preview(archive: archive)
        try expect(model.tasks.count == 4 && preview.rows.contains(where: \.isConflict) && preview.removedRows.count == 1 && preview.defaultSelection.isEmpty, "Synthetic recovery does not expose conflict/removal safely")
        let merged = try recovery.restore(preview, mode: .merge, selected: Set(preview.rows.map(\.id)))
        model.reloadLocal()
        try expect(model.tasks.count == 4 && !model.tasks.contains(where: { $0.title == "Synthetic · edited after backup" }), "Synthetic merge did not restore chosen record while keeping new work")
        try recovery.undo(merged)
        let replacing = try recovery.preview(archive: archive)
        _ = try recovery.restore(replacing, mode: .replace, selected: [])
        try expect(try urls.map { FileManager.default.fileExists(atPath: $0.path) ? try Data(contentsOf: $0) : nil } == beforeRecovery, "Synthetic complete recovery changed original fixture bytes")
        model.reloadLocal()
        let second = try RenderedFixtureSession(configuration: .init(state: .disconnected))
        defer { second.close() }
        try expect(second.root != session.root && second.suiteName != session.suiteName && !second.defaults.bool(forKey: "workHubFollowUpAlertsEnabledV1") && second.model.tasks.count == 3, "Fixture sessions shared work/preferences")
        let root = session.root, suite = session.suiteName
        let organizing = try RenderedFixtureSession(configuration: .init())
        defer { organizing.close() }
        let organizer = organizing.model
        let project = WorkProject(name: "Synthetic", keywords: ["synthetic"])
        organizer.saveProject(project)
        let priorityBytes = try Data(contentsOf: organizer.taskStore.fileURL)
        let priorityAnswer = try organizer.localPriorityAnswer()
        try expect(priorityAnswer.contains("Synthetic · investigate a slow build") && priorityAnswer.contains("highest saved priority"), "Local priority check did not use saved available work")
        try expect(try Data(contentsOf: organizer.taskStore.fileURL) == priorityBytes, "Local priority answer changed work")
        let beforeLinks = try organizer.organizationStore.load()
        let beforeLinkTasks = try Data(contentsOf: organizer.taskStore.fileURL)
        organizer.reviewProjectOrganization()
        guard let linkReview = organizer.projectOrganizationReview, let candidate = linkReview.candidates.first else { throw FixtureFailure("Project organization has no synthetic candidate") }
        try expect(organizer.organization == beforeLinks && linkReview.candidates.allSatisfy { organizer.context($0.id).projectID == nil }, "Opening project review linked work automatically")
        try expect(!organizer.applyProjectOrganization(linkReview, assignments: [:]), "Empty project review changed work")
        try expect(organizer.applyProjectOrganization(linkReview, assignments: [candidate.id: project.id]) && organizer.context(candidate.id).projectID == project.id, "Reviewed project link did not use actual organization storage")
        try expect(try Data(contentsOf: organizer.taskStore.fileURL) == beforeLinkTasks, "Project linking changed saved task bytes")
        try expect(!organizer.applyProjectOrganization(linkReview, assignments: [candidate.id: project.id]), "Consumed organization review replayed")
        organizer.undoOrganization()
        try expect(organizer.organization == beforeLinks, "Project link Undo did not retain original organization")
        organizer.reviewProjectOrganization()
        guard let staleLinks = organizer.projectOrganizationReview else { throw FixtureFailure("Missing second review") }
        _ = try organizer.organizationStore.context(id: "source:synthetic-newer", action: "Newer work") { $0.resumeNote = "Keep newer context" }
        try expect(!organizer.applyProjectOrganization(staleLinks, assignments: [candidate.id: project.id]) && (try organizer.organizationStore.load()).contexts["source:synthetic-newer"]?.resumeNote == "Keep newer context", "Stale project approval overwrote newer work")
        session.close(); session.close()
        try expect(!FileManager.default.fileExists(atPath: root.path) && (session.defaults.persistentDomain(forName: suite)?.isEmpty ?? true), "Fixture cleanup did not remove its own stores/preferences")
        try expect(FileManager.default.fileExists(atPath: second.root.path), "Fixture cleanup removed another session")
        return count
    }
}
