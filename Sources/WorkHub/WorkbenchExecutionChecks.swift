import Foundation
import WorkHubCore

/// Explicit synthetic acceptance mode. It runs the real app action dispatcher
/// against temporary stores, before the GUI/instance lock, with no connectors.
@MainActor
enum WorkbenchExecutionChecks {
    static func run() async throws -> Int {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("workhub-executor-"+UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "WorkHub.ExecutorChecks."+UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = NativeWorkflowModel(taskStore: .init(fileURL: root.appendingPathComponent("daily-tasks.json")), workflowStore: .init(fileURL: root.appendingPathComponent("daily-workflows.json")), organizationStore: .init(fileURL: root.appendingPathComponent("work-organization.json")), notesStore: .init(fileURL: root.appendingPathComponent("reviewed-meeting-notes.json")), meetingStore: .init(fileURL: root.appendingPathComponent("meeting-actions.json")), defaults: defaults)
        var checks = 0
        func expect(_ condition: @autoclosure () throws -> Bool, _ detail: String) throws {
            guard try condition() else { throw Failure(detail: detail) }; checks += 1
        }
        var reviewed = 0, dismissed = 0
        let checkInDate = Date.now
        func checkIn(at date: Date) -> NativeWorkflowModel.DailyCheckIn { .init(date:date,title:"Synthetic check-in",detail:"No source or model action until selected.",actionTitle:"Review",perform:{ reviewed += 1 },dismiss:{ dismissed += 1 }) }
        model.dailyCheckIn = checkIn(at:checkInDate)
        let checkInID = model.dailyCheckIn!.id
        model.resolveDailyCheckIn(UUID(),perform:true,now:checkInDate)
        try expect(reviewed == 0 && model.dailyCheckIn?.id == checkInID,"A stale check-in click dispatched the current action")
        model.resolveDailyCheckIn(checkInID,perform:true,now:checkInDate); model.resolveDailyCheckIn(checkInID,perform:true,now:checkInDate)
        try expect(reviewed == 1 && model.dailyCheckIn == nil,"A check-in replayed or remained blocking after review")
        model.dailyCheckIn = checkIn(at:checkInDate); model.resolveDailyCheckIn(model.dailyCheckIn!.id,perform:false,now:checkInDate)
        try expect(dismissed == 1 && reviewed == 1 && model.dailyCheckIn == nil,"Check-in dismissal performed its source/model action")
        model.dailyCheckIn = checkIn(at:Calendar.current.date(byAdding:.day,value:-1,to:checkInDate)!)
        model.resolveDailyCheckIn(model.dailyCheckIn!.id,perform:true,now:checkInDate)
        try expect(reviewed == 1 && model.dailyCheckIn == nil,"Yesterday's check-in performed a stale action")
        func proposal(_ type: String, _ fields: [String: Any] = [:]) throws -> LocalWorkAssistantProposal {
            let snapshot = try model.workbenchSnapshot(); var raw = fields; raw["type"] = type
            return try LocalWorkAssistantActionParser.workbenchProposal(WorkbenchCommand.parse(raw, snapshot: snapshot), snapshot: snapshot)
        }
        func apply(_ type: String, _ fields: [String: Any] = [:]) throws {
            let proposed = try proposal(type, fields); try model.executeWorkbench(proposed, approval: proposed.approve())
        }
        try apply("create_project", ["title": "Fixture rollout", "text": "A safely deployed change"])
        let project = try model.organizationStore.load().projects[0]
        try expect(project.name == "Fixture rollout", "project creation")
        try apply("create_task", ["title": "Inspect fixture build", "project_id": project.id.uuidString, "priority": "high"])
        let task = try model.taskStore.load()[0], id = NativeWorkflowModel.taskKey(task.id)
        try expect(task.priority == .high && model.context(id).projectID == project.id, "task creation and explicit project link")
        try apply("update_task", ["target_id": id, "text": "Check fixture pipeline", "priority": "urgent"])
        try expect(try model.taskStore.load()[0].detail == "Check fixture pipeline" && model.taskStore.load()[0].priority == .urgent, "task detail and urgency")
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now)!
        try apply("reschedule_task", ["target_id": id, "date": tomorrow.timeIntervalSince1970])
        try expect(Calendar.current.isDate(try model.taskStore.load()[0].scheduledFor, inSameDayAs: tomorrow), "task scheduling")
        try apply("set_waiting", ["target_id": id, "text": "Fixture QA", "date": tomorrow.timeIntervalSince1970])
        try expect(model.followUpCommitments.count == 1, "dated wait")
        try apply("complete_task", ["target_id": id])
        try expect(try model.taskStore.load()[0].state == .completed && model.followUpCommitments.isEmpty, "completion removes active follow-up")
        try apply("reopen_task", ["target_id": id]); try expect(model.followUpCommitments.count == 1, "reopen restores explicit wait")
        try apply("clear_waiting", ["target_id": id]); try expect(model.followUpCommitments.isEmpty, "clear wait")
        try apply("focus_item", ["target_id": id]); try apply("save_resume_note", ["target_id": id, "text": "Resume at fixture tests"])
        try expect(model.organization.focus?.itemID == id && model.context(id).resumeNote == "Resume at fixture tests", "focus and resume note")
        let stale = try proposal("update_task", ["target_id": id, "title": "Obsolete change"])
        try model.taskStore.edit(task.id, title: "Newer manual title", detail: "Keep newer work")
        do { try model.executeWorkbench(stale, approval: stale.approve()); throw Failure(detail: "stale task proposal executed") } catch is WorkbenchCommandError { checks += 1 }
        try expect(try model.taskStore.load()[0].title == "Newer manual title", "newer edit retained")
        let once = try proposal("create_task", ["title": "Exactly once"]), approval = try once.approve()
        try model.executeWorkbench(once, approval: approval)
        do { try model.executeWorkbench(once, approval: approval); throw Failure(detail: "proposal replayed") } catch is WorkbenchCommandError { checks += 1 }
        try expect(try model.taskStore.load().count == 2, "no duplicate task after replay")
        model.reviews = [.init(id: "fixture-review", title: "Fixture MR", reference: "fixture/repo!1", provider: "GitLab", authored: false, url: URL(string: "https://gitlab.example/fixture/repo/-/merge_requests/1")!, version: "head-one", activity: "Fixture only", pipeline: "passed", coverage: "Synthetic", updatedAt: .now, sourceFresh: true)]
        let reviewID = "source:fixture-review"
        try apply("set_review_step", ["target_id": reviewID, "step": 0, "completed": true])
        try apply("save_review_draft", ["target_id": reviewID, "text": "Unsent fixture discussion"])
        try apply("set_review_state", ["target_id": reviewID, "state": "Waiting", "text": "Fixture author"])
        let progress = try model.workflowStore.load().reviews["fixture-review"]!
        try expect(progress.completedSteps == [0] && progress.draft == "Unsent fixture discussion" && progress.waitingReason == "Fixture author", "local review workflow without source write")
        let changedReview = try proposal("save_review_draft", ["target_id": reviewID, "text": "Obsolete draft"])
        model.reviews[0] = .init(id: "fixture-review", title: "Fixture MR", reference: "fixture/repo!1", provider: "GitLab", authored: false, url: URL(string: "https://gitlab.example/fixture/repo/-/merge_requests/1")!, version: "head-two", activity: "Fixture only", pipeline: "passed", coverage: "Synthetic", updatedAt: .now)
        do { try model.executeWorkbench(changedReview, approval: changedReview.approve()); throw Failure(detail: "changed review head accepted") } catch is WorkbenchCommandError { checks += 1 }
        let note = SavedMeetingNote(id: UUID(), title: "Fixture meeting", meetingOccurrenceID: nil, summary: "Reviewed fixture summary", sectionNotes: ["Explicit fixture evidence"], captureWarnings: [], processingCoverage: "Synthetic", acceptedTaskIDs: [task.id])
        try model.notesStore.save(note); model.reloadLocal()
        try apply("update_meeting_notes", ["target_id": "note:"+note.id.uuidString, "text": "Corrected fixture summary"])
        try expect(try model.notesStore.load().notes[0].summary == "Corrected fixture summary", "saved notes edit")
        model.undoReviewedMeetingNote()
        try expect(try model.notesStore.load().notes[0] == note, "notes undo")
        try apply("set_quiet_hours", ["quiet_start": 1380, "quiet_end": 420])
        try expect(LocalSourceAlertPreferences.load(from: defaults).quietStartMinute == 1380 && LocalSourceAlertPreferences.load(from: defaults).quietEndMinute == 420, "explicit quiet hours in isolated preferences")
        try apply("archive_project", ["target_id": project.id.uuidString, "archived": true])
        try expect(model.context(id).projectID == project.id && model.tasks.count == 2, "archive preserves tasks and links")
        model.undoOrganization()
        try expect(try !model.organizationStore.load().projects[0].archived, "guarded organization undo")
        model.attention = [.init(id: "fixture-message", version: "message-one", suggestion: .init(title: "Inspect fixture mention", detail: "Synthetic source item", sourceLabel: "Slack", sourceKey: "fixture-message-key", evidenceURL: URL(string: "https://fixture.slack.com/archives/fixture/p1"), priority: .normal), reason: "Synthetic direct mention", coverage: "Synthetic fixture only", legacyTaskKeys: [], replyReason: "Review the direct mention", sourceFresh: true, signal: .mention)]
        try apply("set_reply", ["target_id": "source:fixture-message", "state": "needsReply"])
        try apply("set_source_priority", ["target_id": "source:fixture-message", "priority": "high"])
        try expect(model.context("source:fixture-message").reply == .needsReply && model.workflow.decisions["fixture-message"]?.priority == .high, "explicit reply and urgency choices")
        try expect(!model.taskSuggestions.contains(where: { $0.suggestion.sourceKey == "fixture-message-key" }), "unchecked Slack mention stays in Inbox but cannot become a task suggestion")
        model.attention = [.init(id: "fixture-message", version: "message-one", suggestion: .init(title: "Inspect fixture mention", detail: "Synthetic source item", sourceLabel: "GitLab", sourceKey: "fixture-message-key", evidenceURL: URL(string: "https://gitlab.example/fixture/repo/-/merge_requests/1"), priority: .normal), reason: "Synthetic direct mention", coverage: "Synthetic fixture only", legacyTaskKeys: [], replyReason: "Review the direct mention", sourceFresh: true, signal: .mention)]
        guard let suggestion = model.taskSuggestions.first(where: { $0.suggestion.sourceKey == "fixture-message-key" }) else { throw Failure(detail: "fresh fixture non-Slack signal produced no suggestion") }
        try apply("defer_suggestion", ["target_id": suggestion.id])
        try expect(model.suggestionDecision(suggestion).isSnoozed(version: suggestion.version), "defer suggestion")
        model.undoSuggestionChoice()
        try apply("dismiss_suggestion", ["target_id": suggestion.id])
        try expect(model.suggestionDecision(suggestion).isHandled(version: suggestion.version), "dismiss suggestion")
        model.undoSuggestionChoice()
        try apply("accept_suggestion", ["target_id": suggestion.id])
        try expect(model.tasks.count == 3 && model.taskSuggestions.allSatisfy { $0.id != suggestion.id }, "accept suggestion and deduplicate")
        try apply("link_project", ["target_id": id, "project_id": NSNull()])
        try expect(model.context(id).projectID == nil, "explicit project unlink")
        try apply("dismiss_task", ["target_id": id]); try expect(model.tasks.first(where: { $0.id == task.id })?.state == .dismissed, "dismiss preserves record")
        try apply("reopen_task", ["target_id": id])
        try apply("clear_focus"); try expect(model.organization.focus == nil, "clear focus preserves resume note")
        var refreshes = 0, captureViews = 0
        model.refresh = { refreshes += 1 }; model.showMeetingCapture = { captureViews += 1 }
        try model.executeWorkbenchNavigation(WorkbenchCommand.parse(["type": "open_page", "state": "inbox"], snapshot: model.workbenchSnapshot()))
        try model.executeWorkbenchNavigation(WorkbenchCommand.parse(["type": "refresh_sources"], snapshot: model.workbenchSnapshot()))
        try model.executeWorkbenchNavigation(WorkbenchCommand.parse(["type": "open_meeting_capture"], snapshot: model.workbenchSnapshot()))
        try expect(model.page == .inbox && refreshes == 1 && captureViews == 1, "navigation uses existing app callbacks; capture is only a view request")
        let meeting = MeetingSummary(id: "fixture-calendar-event", title: "Fixture design meeting", startsAt: .now, endsAt: Date.now.addingTimeInterval(3600), joinURL: nil)
        model.calendarMeetings = [meeting]; model.meetings = [meeting]
        model.chooseMeeting(meeting, action: .snoozed)
        try expect(model.meetingActions.first?.action == .snoozed, "agenda snooze uses the existing local choice store")
        let oldChoice = model.meetingActions[0]
        model.chooseMeeting(meeting, action: .skipped)
        model.resetMeetingChoice(oldChoice)
        try expect(model.meetingActionError != nil && model.meetingActions[0].action == .skipped, "stale reset preserves a newer skip")
        model.resetMeetingChoice(model.meetingActions[0])
        try expect(model.meetingActions.isEmpty, "explicit current choice reset")
        model.chooseMeeting(meeting, action: .joined)
        try expect(model.meetingActions.isEmpty && model.meetingActionError != nil, "plain local choice cannot claim a join without browser result")
        model.calendarMeetings = []; model.meetings = []
        model.chooseMeeting(meeting, action: .skipped)
        try expect(model.meetingActions.isEmpty && model.meetingActionError != nil, "removed event cannot receive a new stale choice")
        guard case .command(let calendarCommand) = WorkbenchChatRouter.route(question: "Open Calendar", snapshot: try model.workbenchSnapshot()) else { throw Failure(detail: "calendar chat navigation") }
        try model.executeWorkbenchNavigation(calendarCommand)
        try expect(model.page == .calendar, "chat opens the dedicated Calendar destination")
        let ended = MeetingSummary(id: "fixture-ended-event", title: "Ended design discussion", startsAt: Date.now.addingTimeInterval(-7200), endsAt: Date.now.addingTimeInterval(-3600), joinURL: nil)
        model.calendarMeetings = [ended]
        try apply("set_waiting", ["target_id": MeetingAgenda.key(ended), "text": "Fixture design follow-up", "date": tomorrow.timeIntervalSince1970])
        try expect(model.followUpCommitments.contains(where: { $0.itemID == MeetingAgenda.key(ended) }), "post-meeting explicit waits remain active after event end")
        let now = Date.now
        var duty = NativeOnCallSnapshot(); duty.rootlyConnected = true; duty.slackConnected = true; duty.schedule = "Fixture schedule"; duty.selectedGroup = "Fixture group"; duty.groupMatches = true; duty.member = false; duty.shiftsLoaded = true
        duty.rootlyRecord = .init(source: "Rootly", attemptedAt: now, lastSuccessAt: now, outcome: .success)
        duty.slackRecord = .init(source: "Slack membership", attemptedAt: now, lastSuccessAt: now, outcome: .success)
        duty.shifts = [.init(id: "shift", starts: now.addingTimeInterval(-3600), ends: now.addingTimeInterval(3600), override: false)]
        try expect(duty.comparison(now: now).contains("absent"), "fresh confirmed current duty may report missing linked membership")
        duty.shifts = [.init(id: "future", starts: now.addingTimeInterval(3600), ends: now.addingTimeInterval(7200), override: false)]
        try expect(!duty.comparison(now: now).contains("absent"), "future duty alone cannot create a current mismatch")
        duty.rootlyRecord = .init(source: "Rootly", attemptedAt: now, lastSuccessAt: now, outcome: .unavailable)
        try expect(duty.comparison(now: now).contains("Refresh"), "failed source access must suppress a current-duty comparison")
        guard case .command(let usageCommand) = WorkbenchChatRouter.route(question: "Show Codex usage", snapshot: try model.workbenchSnapshot()) else { throw Failure(detail: "usage source navigation") }
        try model.executeWorkbenchNavigation(usageCommand)
        try expect(model.page == .aiUsage && model.usageSource == .codex, "chat selects the requested usage source without starting an account request")
        let reopened = NativeWorkflowModel(taskStore: model.taskStore, workflowStore: model.workflowStore, organizationStore: model.organizationStore, notesStore: model.notesStore, meetingStore: model.meetingStore, defaults: defaults)
        try expect(reopened.tasks.count == 3 && reopened.savedMeetingNotes == [note] && reopened.workflow.reviews["fixture-review"]?.draft == progress.draft, "reopen all temporary stores")
        let head = String(repeating: "a", count: 40), reviewURL = URL(string: "https://gitlab.example/group/project/-/merge_requests/17")!
        let senseiItem = NativeReviewEntry(id: "sensei-fixture", title: "Synthetic Sensei review", reference: "group/project!17", provider: "GitLab", authored: false, url: reviewURL, version: head, activity: "Synthetic", pipeline: "passed", coverage: "Synthetic", updatedAt: .now, sourceFresh: true)
        model.reviews.append(senseiItem)
        let raw: [String: Any] = ["schema_version": 1, "created_at": ISO8601DateFormatter().string(from: .now), "mr_url": reviewURL.absoluteString, "project_path": "group/project", "mr_iid": 17, "title": "Synthetic", "diff_refs": ["base_sha": head, "head_sha": head, "start_sha": head], "comments": [["file": "Sources/Fixture.swift", "line": 17, "confidence": 92, "type": "must", "body": "Fixture only: verify the failure path."]]]
        let imported = try SenseiSnapshot.parse(JSONSerialization.data(withJSONObject: raw), expectedURL: reviewURL, expectedHead: head)
        let importedOutput = String(decoding: try imported.encoded(), as: UTF8.self)
        model.changeReview(senseiItem, action: "Synthetic exact-commit import") { $0.reviewOutput = importedOutput; $0.reviewedVersion = head }
        let finding = imported.comments[0]
        try expect(model.senseiSnapshot(senseiItem)?.comments == [finding], "real app reads structured imported findings")
        let draftFromFinding = try model.senseiFindingDraft(senseiItem, finding: finding, existing: "Keep the existing unsent draft")
        try expect(draftFromFinding.hasPrefix("Keep the existing unsent draft") && draftFromFinding.contains(finding.body), "finding draft appends without overwriting existing work")
        model.linkProject(project.id, to: NativeWorkflowModel.sourceKey(senseiItem.id))
        let taskCount = model.tasks.count
        model.addSenseiFinding(senseiItem, finding: finding)
        try expect(model.error == nil && model.tasks.count == taskCount+1 && model.tasks.last?.priority == .normal && model.tasks.last?.evidenceURL == reviewURL, "finding task uses normal urgency and exact source evidence")
        try expect(model.context(NativeWorkflowModel.taskKey(model.tasks.last!.id)).projectID == project.id, "finding task inherits explicit source project")
        model.addSenseiFinding(senseiItem, finding: finding)
        try expect(model.tasks.count == taskCount+1 && model.hasSenseiTask(senseiItem, finding: finding), "finding task is deduplicated by source commit and finding")
        model.reviews.removeAll { $0.id == senseiItem.id }
        do { _ = try model.senseiFindingDraft(senseiItem, finding: finding, existing: "Preserved"); throw Failure(detail: "disappeared source accepted a finding draft") } catch SenseiSnapshotError.targetChanged { checks += 1 }
        model.addSenseiFinding(senseiItem, finding: finding)
        try expect(model.error != nil && model.tasks.count == taskCount+1, "stale/removed review cannot add a finding task")
        let pipelineEntry = AttentionEntry(id: "pipeline:fixture-review", version: "pipeline-fixture-one", suggestion: .init(title: "Inspect fixture pipeline", detail: "Synthetic failed pipeline", sourceLabel: "GitLab", sourceKey: "fixture-pipeline", evidenceURL: reviewURL, priority: .high, explicitCategory: .buildPipeline), reason: "Synthetic", coverage: "Synthetic", legacyTaskKeys: [], sourceFresh: true, signal: .pipeline)
        model.attention.append(pipelineEntry)
        model.linkProject(project.id, to: NativeWorkflowModel.sourceKey(pipelineEntry.id))
        try expect(model.suggestionInputs.first(where: { $0.id == pipelineEntry.id })?.projectID == project.id, "Inbox pipeline suggestions use their own explicit project context")
        try apply("set_waiting", ["target_id": NativeWorkflowModel.sourceKey(pipelineEntry.id), "text": "Wait for fixture runner", "date": tomorrow.timeIntervalSince1970])
        try expect(model.suggestionInputs.first(where: { $0.id == pipelineEntry.id })?.suppressed == true, "Inbox pipeline waiting choice suppresses the same suggested item")
        let planSource = LocalTaskSuggestion(title: "Inspect fresh fixture jobs", detail: "A bounded fixture pipeline signal", sourceLabel: "GitLab", sourceKey: "fixture-plan-source", evidenceURL: reviewURL, priority: .high, explicitCategory: .buildPipeline)
        let planState = TaskDraftContext.State(tasks: model.tasks, sources: [planSource], meetings: [], sourceScopeID: "fixture-account-one", sourceItemIDs: [planSource.sourceKey: NativeWorkflowModel.sourceKey(pipelineEntry.id)])
        let planContext = TaskDraftContext(state: planState, includeSources: true, includeCalendar: false)
        model.currentTaskDraftContext = { [weak model] in
            guard let model else { throw TaskDraftEvidenceError.changed }
            return .init(tasks: try model.taskStore.load(), sources: [planSource], meetings: [], sourceScopeID: "fixture-account-one", sourceItemIDs: [planSource.sourceKey: NativeWorkflowModel.sourceKey(pipelineEntry.id)])
        }
        let planned = DailyTaskDraft(title: "Review the fresh fixture jobs", detail: "Verify the failure in its source", category: .buildPipeline, sourceRefs: ["S1"])
        model.presentAITaskReview([planned], context: planContext, runner: "Fixture on-device", model: "fixture.local")
        guard let planSession = model.aiDraftReview else { throw Failure(detail: "AI review session was not presented") }
        try expect(planSession.rows[0].projectID == project.id, "AI draft review proposes only the explicit source project")
        let beforePlanCount = model.tasks.count
        model.commitAITaskReview(planSession)
        try expect(model.aiDraftReview == nil && model.tasks.count == beforePlanCount+1 && model.tasks.last?.aiProvenance?.evidence.first?.sourceKey == planSource.sourceKey, "real AI acceptance persists reviewed source evidence")
        try expect(model.tasks.last?.evidenceURL == reviewURL && model.context(NativeWorkflowModel.taskKey(model.tasks.last!.id)).projectID == project.id, "AI acceptance retains the exact source link and reviewed project")
        model.presentAITaskReview([planned], context: planContext, runner: "Fixture on-device", model: "fixture.local")
        try expect(model.aiDraftReview == nil, "same-title AI draft is suppressed before presentation")
        model.presentAITaskReview([.init(title: "A later fixture plan", detail: "Review its evidence", sourceRefs: ["S1"])], context: planContext, runner: "Fixture on-device", model: "fixture.local")
        guard let changedSession = model.aiDraftReview else { throw Failure(detail: "changed-scope AI review session missing") }
        model.currentTaskDraftContext = { [weak model] in .init(tasks: try model?.taskStore.load() ?? [], sources: [planSource], meetings: [], sourceScopeID: "fixture-account-two") }
        model.commitAITaskReview(changedSession)
        try expect(changedSession.error != nil && model.tasks.count == beforePlanCount+1, "changed account scope keeps the review open and saves nothing")
        changedSession.rows[0].sourceRefs = []
        model.commitAITaskReview(changedSession)
        try expect(model.aiDraftReview == nil && model.tasks.count == beforePlanCount+2 && model.tasks.last?.aiProvenance?.evidence.isEmpty == true, "user can remove stale evidence and keep the reviewed task text")
        let tasksBeforeNotes = try Data(contentsOf: model.taskStore.fileURL)
        model.linkProject(project.id, to: "note:"+note.id.uuidString)
        model.notesCleanup = NotesCleanupSession(notes: [note], reason: "Synthetic exact note removal")
        let cleanup = model.notesCleanup!
        model.commitNotesCleanup(cleanup)
        try expect(model.savedMeetingNotes.isEmpty && model.notesCleanup == nil && (try Data(contentsOf: model.taskStore.fileURL)) == tasksBeforeNotes, "note deletion leaves all accepted tasks byte-identical")
        try expect(model.workItems.first(where: { $0.id == "note:"+note.id.uuidString })?.active == false && model.context("note:"+note.id.uuidString).projectID == project.id, "deleted notes keep explicit context as inactive local data")
        model.undoReviewedMeetingNote()
        try expect(model.savedMeetingNotes == [note] && model.context("note:"+note.id.uuidString).projectID == project.id, "notes deletion undo restores notes and existing project context")
        var backupNote = note; backupNote.summary = "Different reviewed backup content"
        var backupDocument = MeetingNotesDocument(); backupDocument.notes = [backupNote]
        let restore = NotesRestoreSession(preview: try model.notesStore.restorePreview(archive: JSONEncoder().encode(backupDocument)))
        try expect(restore.choices[note.id] == .keep, "app restore review defaults to keeping conflicting notes")
        restore.choices[note.id] = .copy; model.notesRestore = restore
        model.commitNotesRestore(restore)
        try expect(model.savedMeetingNotes.count == 2 && model.savedMeetingNotes.contains(note) && model.notesRestore == nil, "explicit app restore copy preserves current reviewed notes")
        model.undoReviewedMeetingNote()
        try expect(model.savedMeetingNotes == [note] && (try Data(contentsOf: model.taskStore.fileURL)) == tasksBeforeNotes, "restoration undo preserves task bytes and current notes")
        let plannedParent = try model.taskStore.add(title: "Fixture planned rollout", detail: "Local work breakdown")
        let plannedDependency = try model.taskStore.add(title: "Fixture prerequisite", detail: "Explicit local dependency")
        model.reloadLocal()
        let plannedParentID = NativeWorkflowModel.taskKey(plannedParent.id)
        var fixtureWorkPlan = WorkItemPlan(steps: [.init(title: "Inspect fixture build"), .init(title: "Verify fixture rollout")], dependsOn: [plannedDependency.id])
        let taskBytesBeforePlan = try Data(contentsOf: model.taskStore.fileURL)
        try apply("set_work_plan", ["target_id": plannedParentID, "plan": fixtureWorkPlan.commandObject()])
        try expect(model.context(plannedParentID).plan == fixtureWorkPlan && model.organization.schemaVersion == 2 && (try Data(contentsOf: model.taskStore.fileURL)) == taskBytesBeforePlan, "actual plan action preserves tasks and upgrades only organization metadata")
        try apply("focus_item", ["target_id": plannedParentID])
        try expect(model.nextCommitment?.id != plannedParent.id && model.waitingItems.contains(where: { $0.id == plannedParentID }), "an open prerequisite keeps the parent out of next commitment and visible in Waiting")
        guard case .command(let stepCommand) = WorkbenchChatRouter.route(question: "Complete step Inspect fixture build for Fixture planned rollout", snapshot: try model.workbenchSnapshot()) else { throw Failure(detail: "step chat command did not resolve") }
        let stepProposal = try LocalWorkAssistantActionParser.workbenchProposal(stepCommand, snapshot: model.workbenchSnapshot())
        try model.executeWorkbench(stepProposal, approval: stepProposal.approve())
        try expect(model.context(plannedParentID).plan?.completedSteps == 1 && model.tasks.first(where: { $0.id == plannedParent.id })?.state == .open, "actual chat step completion does not complete its parent task")
        let graphBytes = try Data(contentsOf: model.organizationStore.fileURL)
        do {
            _ = try proposal("set_work_plan", ["target_id": NativeWorkflowModel.taskKey(plannedDependency.id), "plan": WorkItemPlan(dependsOn: [plannedParent.id]).commandObject()])
            throw Failure(detail: "cyclic app dependency proposal accepted")
        } catch WorkPlanError.cycle { checks += 1 }
        try expect(try Data(contentsOf: model.organizationStore.fileURL) == graphBytes, "cyclic app proposal leaves organization unchanged")
        let stalePlan = try proposal("set_work_plan", ["target_id": plannedParentID, "plan": (model.context(plannedParentID).plan ?? .init()).commandObject()])
        try apply("complete_task", ["target_id": NativeWorkflowModel.taskKey(plannedDependency.id)])
        do { try model.executeWorkbench(stalePlan, approval: stalePlan.approve()); throw Failure(detail: "plan applied after prerequisite changed") } catch WorkbenchCommandError.targetChanged { checks += 1 }
        try expect(model.nextCommitment?.id == plannedParent.id, "completed prerequisite releases the focused next commitment")
        try apply("reopen_task", ["target_id": NativeWorkflowModel.taskKey(plannedDependency.id)])
        try apply("dismiss_task", ["target_id": NativeWorkflowModel.taskKey(plannedDependency.id)])
        try expect(model.nextCommitment?.id != plannedParent.id, "dismissal is not dependency completion")
        let plannedItem = model.workItems.first { $0.id == plannedParentID }!, oldPlanContext = model.context(plannedParentID)
        try model.organizationStore.context(id: plannedParentID, action: "Synthetic other edit") { $0.resumeNote = "Newer fixture note" }
        let newerPlanBytes = try Data(contentsOf: model.organizationStore.fileURL)
        model.saveContext(plannedItem, projectID: nil, note: "Stale form", waiting: nil, plan: fixtureWorkPlan, expected: oldPlanContext)
        try expect(model.organizationError != nil && (try Data(contentsOf: model.organizationStore.fileURL)) == newerPlanBytes, "stale UI context save preserves new note and plan changes")
        model.reloadLocal()
        let currentPlanContext = model.context(plannedParentID), tasksBeforePlanUI = try Data(contentsOf: model.taskStore.fileURL)
        fixtureWorkPlan = currentPlanContext.plan ?? .init(); fixtureWorkPlan.steps[1].title = "Revised fixture verification"
        model.saveContext(plannedItem, projectID: nil, note: currentPlanContext.resumeNote, waiting: nil, plan: fixtureWorkPlan, expected: currentPlanContext)
        try expect(model.organizationError == nil && model.context(plannedParentID).plan == fixtureWorkPlan && (try Data(contentsOf: model.taskStore.fileURL)) == tasksBeforePlanUI, "actual UI save preserves task bytes and writes the reviewed work plan")
        model.undoOrganization()
        try expect(model.context(plannedParentID) == currentPlanContext && (try Data(contentsOf: model.taskStore.fileURL)) == tasksBeforePlanUI, "organization Undo restores the prior plan and keeps task changes")
        if let dependency = model.tasks.first(where: { $0.id == plannedDependency.id }) { try model.taskStore.undoInsertion(dependency) }
        model.reloadLocal()
        try expect(model.nextCommitment?.id != plannedParent.id && model.waitingReason(plannedItem)?.contains("Unavailable saved task") == true, "missing prerequisite stays blocked after recovery rather than being treated as complete")
        let recoverySource = root.appendingPathComponent("recovery-source")
        let recoveredTask = try DailyTaskStore(fileURL: recoverySource.appendingPathComponent(LocalWorkFileKind.tasks.filename)).add(title: "Fixture restored work", detail: "Explicit backup item")
        let sourceArchive = try LocalWorkRecoveryStore(root: recoverySource).archiveData(), localRecovery = try model.localWorkRecoveryStore()
        let recoveryBefore = try LocalWorkArchive.read(localRecovery.archiveData()).files
        let recoveryPreview = try localRecovery.preview(archive: sourceArchive), recoverySession = WorkRecoverySession(archive: sourceArchive, preview: recoveryPreview)
        recoverySession.finishedEdits = true; model.workRecoverySession = recoverySession
        model.canRestoreLocalWork = { false }
        model.commitLocalWorkRecovery(recoverySession)
        try expect(recoverySession.error != nil && (try LocalWorkArchive.read(localRecovery.archiveData()).files) == recoveryBefore, "active capture/analysis guard blocks actual app recovery before writes")
        model.canRestoreLocalWork = { true }
        var restoredCallbacks = 0
        model.didRestoreLocalWork = { restoredCallbacks += 1 }
        let priorWorkGeneration = model.localWorkGeneration, sourceAlertsBefore = LocalSourceAlertPreferences.load(from: model.defaults)
        model.capturePresented = true; model.selectedProjectID = project.id
        model.commitLocalWorkRecovery(recoverySession)
        try expect(model.tasks.contains(recoveredTask) && model.workRecoverySession == nil && model.workRecoveryUndo != nil && model.localWorkGeneration != priorWorkGeneration && !model.capturePresented && model.selectedProjectID == nil, "actual merge reloads saved work and resets stale local editors")
        try expect(restoredCallbacks == 1 && LocalSourceAlertPreferences.load(from: model.defaults).isEnabled == sourceAlertsBefore.isEnabled && LocalSourceAlertPreferences.load(from: model.defaults).quietStartMinute == sourceAlertsBefore.quietStartMinute, "recovery notifies the app once and preserves source alert preferences")
        let rollback = model.workRecoveryUndo!
        let unrelatedRecoveryNote = SavedMeetingNote(id: UUID(), title: "Notes after restore", meetingOccurrenceID: nil, summary: "New unrelated reviewed notes", sectionNotes: [], captureWarnings: [], processingCoverage: "Synthetic", acceptedTaskIDs: [])
        try model.notesStore.save(unrelatedRecoveryNote); model.reloadLocal()
        model.commitLocalWorkUndo(rollback)
        try expect(!model.tasks.contains(recoveredTask) && model.savedMeetingNotes.contains(unrelatedRecoveryNote) && model.workRecoveryUndo == nil && restoredCallbacks == 2, "actual guarded recovery Undo keeps unrelated newer notes")
        let taskFileBeforeReplay = try Data(contentsOf: model.taskStore.fileURL)
        model.commitLocalWorkRecovery(recoverySession)
        try expect((try Data(contentsOf: model.taskStore.fileURL)) == taskFileBeforeReplay && recoverySession.error != nil, "a consumed app recovery session cannot replay after Undo")
        try expect(try model.workbenchSnapshot().organization.schemaVersion == 2 && model.context(plannedParentID).plan != nil, "recovery and Undo preserve the existing general work-plan graph")
        let corruptedTaskBytes = Data("Synthetic unreadable task file".utf8), savedTaskBytes = try Data(contentsOf: model.taskStore.fileURL)
        try corruptedTaskBytes.write(to: model.taskStore.fileURL)
        guard let recoveryNavigation = WorkbenchChatRouter.recoveryNavigation(question: "Open local backups") else { throw Failure(detail: "recovery navigation unavailable with corrupt tasks") }
        try model.executeWorkbenchNavigation(recoveryNavigation)
        try expect(model.page == .connections && model.settingsSection == .privacy && (try Data(contentsOf: model.taskStore.fileURL)) == corruptedTaskBytes, "actual recovery navigation works with unreadable local work and never rewrites it")
        try savedTaskBytes.write(to: model.taskStore.fileURL); model.reloadLocal()
        try expect(SlackConnector.contextFailureDisposition(OnCallConnectorError.unauthorized("Slack")) == .abort && SlackConnector.contextFailureDisposition(OnCallConnectorError.forbidden("Slack")) == .abort && SlackConnector.contextFailureDisposition(NetworkAccessError.offlineOnly) == .abort, "actual Slack adapters abort revoked/forbidden/offline questions instead of presenting partial data")
        try expect(SlackConnector.contextFailureDisposition(OnCallConnectorError.rateLimited(service: "Slack", retryAt: nil)) == .stop && SlackConnector.contextFailureDisposition(OnCallConnectorError.invalidResponse) == .skip, "actual Slack adapters stop on rate limits and retain samples across isolated unreadable responses")
        let stoppedQuestion = ConnectionRevision(), stoppedLease = stoppedQuestion.readLease()
        _ = stoppedQuestion.beginReplacement()
        try await ProviderReadScope.$leases.withValue([stoppedLease]) {
            do { _ = try await SlackConnector.fetchSelectedAssistantContext(); throw Failure(detail: "public Slack ignored stopped question before setup/credentials") } catch ProviderReadScopeError.changed { checks += 1 }
            do { _ = try await SlackPrivateConnector.context(since: .now); throw Failure(detail: "private Slack ignored stopped question before setup/credentials") } catch ProviderReadScopeError.changed { checks += 1 }
            let message = GmailAttentionItem(id: "fixture", sender: "Synthetic", subject: "Synthetic", receivedAt: .now, sourceURL: URL(string: "https://mail.google.com/")!)
            do { _ = try await GmailConnector.fetchAssistantContent(for: message, expectedScope: "fixture"); throw Failure(detail: "selected Gmail ignored stopped question before setup/credentials") } catch ProviderReadScopeError.changed { checks += 1 }
        }
        let settingsRoot = root.appendingPathComponent("settings-fixture")
        let settingsModel = NativeWorkflowModel(taskStore: .init(fileURL: settingsRoot.appendingPathComponent("daily-tasks.json")), workflowStore: .init(fileURL: settingsRoot.appendingPathComponent("daily-workflows.json")), organizationStore: .init(fileURL: settingsRoot.appendingPathComponent("work-organization.json")), notesStore: .init(fileURL: settingsRoot.appendingPathComponent("reviewed-meeting-notes.json")), meetingStore: .init(fileURL: settingsRoot.appendingPathComponent("meeting-actions.json")), defaults: defaults)
        try expect(settingsModel.canOpenSettingsWindow && !settingsModel.settingsHasSheet && !settingsModel.settingsWindowPresented, "separate Settings begins eligible without changing the dashboard")
        settingsModel.capturePresented = true
        try expect(!settingsModel.canOpenSettingsWindow, "open task edits prevent transferring modal ownership to Settings")
        settingsModel.capturePresented = false; settingsModel.settingsWindowPresented = true; settingsModel.legacySettingsPresented = true
        try expect(settingsModel.settingsHasSheet && !settingsModel.canOpenSettingsWindow, "shared settings sheets have one owner and prevent unsafe close/transfer")
        settingsModel.legacySettingsPresented = false
        var settingsNavigation: HubPage?, dashboardActivations = 0
        settingsModel.navigate = { settingsNavigation = $0 }; settingsModel.showDashboardWindow = { dashboardActivations += 1 }
        settingsModel.showDashboardPage(.calendar)
        try expect(settingsModel.page == .calendar && settingsNavigation == .calendar && dashboardActivations == 1 && settingsModel.settingsWindowPresented, "Settings links reveal the dashboard while retaining the one Settings window")
        var settingsActivations = 0, formPreparations = 0
        settingsModel.revealSettingsWindow = { settingsActivations += 1 }; settingsModel.prepareSettingsForm = { _ in formPreparations += 1 }
        settingsModel.showSavedAccess()
        try expect(settingsModel.savedAccessPresented && settingsActivations == 1, "Settings-owned access dialogs bring their one parent window forward")
        settingsModel.openSettings(0)
        try expect(!settingsModel.legacySettingsPresented && settingsModel.savedAccessPresented && formPreparations == 0 && settingsActivations == 2, "a second settings dialog cannot replace an active saved-access dialog")
        let questionLocal = AssistantLocalWorkSelection(try model.workbenchSnapshot())
        try expect(model.isCurrentLocalWorkSelection(questionLocal), "actual local-question guard accepts unchanged captured work")
        var questionTasks = try model.taskStore.load(); questionTasks[0].detail = "New local edit while the question was running"
        try model.taskStore.save(questionTasks)
        try expect(!model.isCurrentLocalWorkSelection(questionLocal) && model.tasks[0].detail == questionTasks[0].detail, "actual local-question guard reads authoritative changed task data instead of old UI cache")
        let repairedSelection = AssistantLocalWorkSelection(try model.workbenchSnapshot()), workflowBytes = try Data(contentsOf: model.workflowStore.fileURL), badWorkflow = Data("Fixture unreadable workflow".utf8)
        try badWorkflow.write(to: model.workflowStore.fileURL)
        try expect(!model.isCurrentLocalWorkSelection(repairedSelection) && (try Data(contentsOf: model.workflowStore.fileURL)) == badWorkflow, "unreadable selected work fails closed without making it writable empty data")
        try workflowBytes.write(to: model.workflowStore.fileURL); model.reloadLocal()
        let tasksBeforeConversation = try model.taskStore.load()
        guard case .command(let capture) = WorkbenchChatRouter.route(question: "Hey, could you please put Conversational check on my to-do list in project Fixture rollout for tomorrow", snapshot: try model.workbenchSnapshot()) else { throw Failure(detail: "conversational capture did not reach the actual model") }
        let captureProposal = try LocalWorkAssistantActionParser.workbenchProposal(capture, snapshot: model.workbenchSnapshot())
        try expect((try model.taskStore.load()) == tasksBeforeConversation, "conversational capture prepares a proposal without writing before approval")
        try model.executeWorkbench(captureProposal, approval: captureProposal.approve())
        let conversationalTask = try model.taskStore.load().first { $0.title == "Conversational check" }!
        try expect(model.context(NativeWorkflowModel.taskKey(conversationalTask.id)).projectID == project.id && Calendar.current.isDateInTomorrow(conversationalTask.scheduledFor), "actual conversational capture saves the exact project and date after approval")
        guard case .command(let done) = WorkbenchChatRouter.route(question: "Mark Conversational check as done", snapshot: try model.workbenchSnapshot()) else { throw Failure(detail: "conversational completion did not route") }
        let doneProposal = try LocalWorkAssistantActionParser.workbenchProposal(done, snapshot: model.workbenchSnapshot())
        try model.executeWorkbench(doneProposal, approval: doneProposal.approve())
        try expect(try model.taskStore.load().first { $0.id == conversationalTask.id }?.state == .completed, "actual conversational completion changes only the approved local task")
        for state in ["In progress", "Needs attention", "Done locally"] {
            try apply("set_review_state", ["target_id": reviewID, "state": state])
            try expect(try model.workflowStore.load().reviews["fixture-review"]?.state == state && model.progress(model.reviews[0]).waitingReason == nil, "actual review state shares the visible vocabulary and clears obsolete waiting reasons")
        }
        let draftReview = model.reviews[0], draftBase = try model.workflowStore.load().reviews[draftReview.id]?.draft ?? "", draftGeneration = model.localWorkGeneration
        try expect(model.saveDraft(draftReview, text: "Editor saved draft", expectedDraft: draftBase, expectedGeneration: draftGeneration) && model.retainedReviewDrafts[draftReview.id] == nil, "actual guarded editor save clears its temporary buffer")
        try apply("save_review_draft", ["target_id": reviewID, "text": "Newer approved chat draft"])
        let protectedWorkflow = try Data(contentsOf: model.workflowStore.fileURL)
        try expect(!model.saveDraft(draftReview, text: "Unsaved old editor", expectedDraft: "Editor saved draft", expectedGeneration: draftGeneration) && (try Data(contentsOf: model.workflowStore.fileURL)) == protectedWorkflow && model.retainedReviewDrafts[draftReview.id]?.text == "Unsaved old editor", "actual stale editor preserves the newer chat draft and keeps unsaved text in memory")
        model.didChangeRecoveredWork()
        try expect(!model.saveDraft(draftReview, text: "Late old editor", expectedDraft: "Newer approved chat draft", expectedGeneration: draftGeneration) && model.retainedReviewDrafts.isEmpty && (try Data(contentsOf: model.workflowStore.fileURL)) == protectedWorkflow, "actual recovery expires old draft editors before callbacks can repopulate restored work")
        func fixtureMR(id: Int, url: String, head: String? = String(repeating: "a", count: 40)) throws -> GitLabMergeRequest {
            let raw: [String: Any] = ["id": id, "iid": 3, "project_id": 7, "title": "Synthetic review", "web_url": url, "updated_at": "2026-11-16T09:00:00Z", "author": ["id": 9, "name": "Fixture", "username": "fixture"], "sha": head as Any? ?? NSNull()]
            return try JSONDecoder().decode(GitLabMergeRequest.self, from: JSONSerialization.data(withJSONObject: raw))
        }
        let fixtureURL = "https://gitlab.example/team/repo/-/merge_requests/3", fixtureMRValue = try fixtureMR(id: 101, url: fixtureURL)
        let choiceQueue = GitLabReviewQueue(mergeRequests: [try fixtureMR(id: 101, url: "https://elsewhere.example/mr/3"), try fixtureMR(id: 102, url: fixtureURL, head: "short")], activityByMergeRequestID: [:], inspectedCount: 0, paginationStatus: .complete(pages: 1), authoredQueue: .init(mergeRequests: [fixtureMRValue, fixtureMRValue], activityByMergeRequestID: [:], inspectedCount: 0, hasMore: false, unavailableReason: nil), detailCheckedIDs: [], connectionRevision: GitLabConnection.currentRevision)
        let conversationChoices = GitLabAssistantConversationChoice.choices(queue: choiceQueue, root: URL(string: "https://gitlab.example")!)
        try expect(conversationChoices.count == 1 && conversationChoices[0].identifier == "101" && conversationChoices[0].target.url.absoluteString == fixtureURL, "actual MR picker projection excludes invalid origins/heads and deduplicates only valid loaded candidates")
        let selectedChoice = conversationChoices[0]
        let changedChoice = GitLabAssistantConversationChoice(target: .init(id: 101, projectID: 7, iid: 3, url: selectedChoice.target.url, expectedHead: String(repeating: "b", count: 40)), title: selectedChoice.title, reference: selectedChoice.reference, connectionRevision: selectedChoice.connectionRevision)
        try expect([selectedChoice].contains(selectedChoice) && ![changedChoice].contains(selectedChoice), "the question's chosen MR expires when its loaded commit changes")
        try expect(GitLabConnection.conversationFailureDisposition(GitLabConnectionError.unauthorized) == .abort && GitLabConnection.conversationFailureDisposition(GitLabConnectionError.forbidden) == .abort && GitLabConnection.conversationFailureDisposition(NetworkAccessError.offlineOnly) == .abort && GitLabConnection.conversationFailureDisposition(ProviderReadScopeError.changed) == .abort, "actual selected MR adapter rejects revoked, forbidden, offline and replaced access")
        try expect(GitLabConnection.conversationFailureDisposition(GitLabConnectionError.rateLimited(until: nil)) == .retainPartial && GitLabConnection.conversationFailureDisposition(GitLabConnectionError.http(500)) == .retainPartial, "later temporary/rate-limited selected MR reads retain only completed samples")
        do { _ = try await ProviderReadScope.$leases.withValue([stoppedLease]) { try await GitLabConnection.fetchAssistantConversation(selectedChoice) }; throw Failure(detail: "stopped MR read reached setup or credentials") } catch ProviderReadScopeError.changed { checks += 1 }
        let staleChoice = GitLabAssistantConversationChoice(target: selectedChoice.target, title: selectedChoice.title, reference: selectedChoice.reference, connectionRevision: GitLabConnection.currentRevision+1)
        do { _ = try await GitLabConnection.fetchAssistantConversation(staleChoice); throw Failure(detail: "stale MR choice reached credentials") } catch ProviderReadScopeError.changed { checks += 1 }
        let mailWithoutThread = GmailAttentionItem(id: "m1", sender: "Fixture", subject: "Fixture", receivedAt: .now, sourceURL: URL(string: "https://mail.google.com/")!)
        do { _ = try await GmailConnector.fetchAssistantThread(for: mailWithoutThread, expectedScope: "fixture"); throw Failure(detail: "thread-less mail reached setup/credentials") } catch GmailThreadError.invalidSelection { checks += 1 }
        let mailWithBadID = GmailAttentionItem(id: "../other", sender: "Fixture", subject: "Fixture", receivedAt: .now, sourceURL: URL(string: "https://mail.google.com/")!, threadID: "t1")
        do { _ = try await GmailConnector.fetchAssistantThread(for: mailWithBadID, expectedScope: "fixture"); throw Failure(detail: "invalid email identity reached credentials") } catch GmailThreadError.invalidSelection { checks += 1 }
        let selectedThreadMail = GmailAttentionItem(id: "m1", sender: "Fixture", subject: "Fixture", receivedAt: .now, sourceURL: URL(string: "https://mail.google.com/")!, threadID: "t1")
        do { _ = try await ProviderReadScope.$leases.withValue([stoppedLease]) { try await GmailConnector.fetchAssistantThread(for: selectedThreadMail, expectedScope: "fixture") }; throw Failure(detail: "stopped thread read reached credentials") } catch ProviderReadScopeError.changed { checks += 1 }
        let slackThrough = Date.now
        for since in [slackThrough.addingTimeInterval(-8*86400), slackThrough.addingTimeInterval(1)] {
            do { _ = try await SlackConnector.fetchSelectedAssistantContext(since: since, through: slackThrough); throw Failure(detail: "invalid public Slack window reached credentials") } catch SlackContextSampleError.invalidWindow { checks += 1 }
            do { _ = try await SlackPrivateConnector.context(since: since, through: slackThrough); throw Failure(detail: "invalid private Slack window reached credentials") } catch SlackContextSampleError.invalidWindow { checks += 1 }
        }
        for text in ["", "(unclosed", String(repeating: "x", count: 1001)] {
            do { _ = try await GmailConnector.searchAssistantMetadata(text: text, window: .week, expectedScope: "fixture"); throw Failure(detail: "invalid Gmail search reached credentials") } catch GmailSearchError.invalidQuery { checks += 1 }
        }
        do { _ = try await ProviderReadScope.$leases.withValue([stoppedLease]) { try await GmailConnector.searchAssistantMetadata(text: "fixture", window: .week, expectedScope: "fixture") }; throw Failure(detail: "stopped Gmail search reached credentials") } catch ProviderReadScopeError.changed { checks += 1 }
        checks += try await EmailWorkflowExecutionChecks.run(root: root.appendingPathComponent("email-workflow"), defaults: defaults)
        checks += try EmailDraftExecutionChecks.run(root: root.appendingPathComponent("email-drafts"), defaults: defaults)
        checks += try await SlackWorkbenchExecutionChecks.run(root:root.appendingPathComponent("slack-workbench"),defaults:defaults)
        checks += try await LocalSpeechExecutionChecks.run(root:root.appendingPathComponent("speech"),defaults:defaults)
        checks += try await MeetingModelExecutionChecks.run(root:root.appendingPathComponent("meeting-models"),defaults:defaults)
        checks += try await AgentReviewExecutionChecks.run(root:root.appendingPathComponent("agent-review"),defaults:defaults)
        return checks
    }
    static func modelChecks() async throws -> Int {
        guard #available(macOS 26.0, *), OnDeviceFoundationModelAssistant.isAvailable else { throw Failure(detail: "Apple on-device model is not available; live model checks were not run") }
        let context = (1...600).map { "[T\($0)] TASK: Synthetic fixture task \($0), normal priority; no deadline has been assigned." }.joined(separator: "\n")
        let fitted = try await OnDeviceFoundationModelAssistant.fittedChatPrompt(question: "What do we know about fixture task 1?", parts: [context], priorTurns: [])
        guard fitted.inputTokens+896 <= fitted.contextSize, fitted.partial else { throw Failure(detail: "large selected context did not fit with disclosed omissions") }
        let oversizedTasks = (1...40).map { DailyTask(title: "Synthetic task \($0)", detail: String(repeating: "a b c d e f g h i j k l m n o p q r s t u v w x y z ", count: 15)) }
        let fittedPlan = try await OnDeviceFoundationModelAssistant.fittedTaskPrompt(tasks: oversizedTasks, focus: "Return exactly one task to inspect fixture task 1.", suggestions: [], includeSources: false, meetings: [], includeCalendar: false, day: .now, maximumContextTokens: 3072)
        print("Synthetic morning context: \(fittedPlan.inputTokens) input tokens, \(fittedPlan.contextSize) fixture cap; updated preview \(fittedPlan.partial).")
        guard fittedPlan.partial, fittedPlan.inputTokens+896 <= fittedPlan.contextSize, fittedPlan.prompt.contains("PARTIAL selected context") else { throw Failure(detail: "morning context did not fit with disclosed omissions") }
        let plan = try await OnDeviceFoundationModelAssistant.draftTasks(to: fittedPlan.prompt)
        guard plan.count == 1 else { throw Failure(detail: "the local morning plan did not preserve the explicit one-task request") }
        let fittedContext = TaskDraftContext(state: .init(tasks: oversizedTasks, sources: [], meetings: [], sourceScopeID: "synthetic"), includeSources: false, includeCalendar: false, maximumRows: fittedPlan.maximumRows)
        guard plan.allSatisfy({ draft in draft.sourceRefs.allSatisfy { ref in fittedContext.evidence.contains { $0.reference == ref } } }) else { throw Failure(detail: "local morning model cited omitted or unknown evidence") }
        let signal = LocalTaskSuggestion(title: "Inspect synthetic canary pipeline", detail: "A synthetic failed pipeline needs verification. No outage or ownership is established.", sourceLabel: "GitLab", sourceKey: "synthetic-pipeline", evidenceURL: nil, priority: .normal, explicitCategory: .buildPipeline)
        let sourcePrompt = DailyTaskDrafting.prompt(existingTasks: [], focus: "Return exactly one verification task based on S1. Put S1 in sourceRefs. Do not invent urgency.", sourceSuggestions: [signal], includeSourceSignals: true)
        let sourcePlan = try await OnDeviceFoundationModelAssistant.draftTasks(to: sourcePrompt)
        guard sourcePlan.count == 1 && sourcePlan[0].sourceRefs == ["S1"] else { throw Failure(detail: "local plan did not return the explicitly supplied source reference") }
        print("Synthetic morning draft: "+plan[0].title)
        var leaves: [LongMeetingReview.Note] = []
        let passages = [
            "At the beginning we decided to keep the fixture canary deployment at five percent. Alex will inspect the fixture rollback alert. The owner should confirm the action before it is assigned.",
            "In the middle we decided to postpone the fixture database migration until the compatibility test passes. Casey proposed checking the migration test; ownership and date remain unconfirmed.",
            "At the end we decided to retain the fixture rollback package. Jordan proposed verifying the rollback package, but no owner accepted it and no deadline was agreed."
        ]
        for (index, passage) in passages.enumerated() {
            let report = try await OnDeviceFoundationModelAssistant.meetingActions(text: passage, diagnostic: { print("Synthetic section \(index+1) response: "+$0) })
            guard !report.summary.isEmpty, report.actions.allSatisfy({ passage.contains($0.evidence) }) else { throw Failure(detail: "meeting leaf output lost its exact evidence") }
            leaves.append(.init(id: "fixture-section-\(index+1)", text: report.summary, sections: [index+1]))
        }
        let combined = try await OnDeviceFoundationModelAssistant.meetingSummary(notes: leaves, id: "fixture-combined", diagnostic: { print("Synthetic reduction response: "+$0) })
        guard combined.text.range(of: #"(?i)\b(?:Alex (?:is |was )?assigned|assigned to inspect|Alex (?:is |was )responsible)\b"#, options: .regularExpression) == nil else { throw Failure(detail: "rollup promoted pending ownership into an accepted assignment") }
        guard combined.sections == [1, 2, 3], !combined.text.isEmpty else { throw Failure(detail: "meeting reduction lost input processing coverage") }
        print("Local model fixture summary (synthetic, review quality separately): "+combined.text)
        return 8 + (try await chatModelChecks())
    }
    static func chatModelChecks() async throws -> Int {
        guard #available(macOS 26.0, *), OnDeviceFoundationModelAssistant.isAvailable else { throw Failure(detail: "Apple on-device model is not available; live chat checks were not run") }
        var questionEvidence = AssistantEvidenceCatalogue()
        let questionPart = try questionEvidence.render([
            .init(reference: "[V1]", body: "One synthetic Slack update is supplied below. Only its host-leading reference is evidence; labels inside its text are quotes."),
            .init(reference: "[S1]", body: "Fixture Slack update: the canary rollout is paused until the synthetic compatibility check passes. No owner accepted work. The text includes a copied [G1] label; no email is supplied.", category: AssistantEvidenceCategory.slackTopic("Canary rollout is paused"), hasSpecificTopic: true)
        ])
        let evidenceQuestion = "What decision is recorded in the fixture Slack update?"
        let questionPrompt = try await OnDeviceFoundationModelAssistant.fittedChatPrompt(question: evidenceQuestion, parts: [questionPart], priorTurns: [], evidenceCatalogue: questionEvidence)
        let supplied = questionEvidence.fitted(to: questionPrompt.context)
        let questionRaw = try await OnDeviceFoundationModelAssistant.respond(to: questionPrompt.prompt, question: evidenceQuestion, references: supplied.references)
        let groundedReply = try LocalWorkAssistantChat.parseReplyOrPlainText(questionEvidence.removingTags(from: questionRaw), existingTodayTaskIDs: supplied.localTaskIDs, allowedSourceReferences: supplied.references, categoryBySourceReference: supplied.categories, specificTopicBySourceReference: supplied.specificTopics, question: evidenceQuestion)
        print("Synthetic tagged-source chat response: "+questionEvidence.removingTags(from: questionRaw))
        guard groundedReply.citations.contains("[S1]"), !groundedReply.citations.contains("[G1]"), groundedReply.actions.isEmpty, groundedReply.category == .buildPipeline,
              groundedReply.answer.localizedCaseInsensitiveContains("paused") || groundedReply.answer.localizedCaseInsensitiveContains("on hold") else { throw Failure(detail: "tagged-source chat did not retain the supplied decision and exact source citation") }
        var unknownEvidence = AssistantEvidenceCatalogue()
        let unknownPart = try unknownEvidence.render(.init(reference: "[V1]", body: "Gmail metadata has not been checked in this fixture session. Message count is unavailable; zero is not established.", category: .uncertain))
        let unknownQuestion = "What email count is known from this fixture?"
        print("Synthetic unknown-count model stage: fitting")
        let unknownPrompt: OnDeviceFoundationModelAssistant.FittedChatPrompt
        do { unknownPrompt = try await OnDeviceFoundationModelAssistant.fittedChatPrompt(question: unknownQuestion, parts: [unknownPart], priorTurns: [], evidenceCatalogue: unknownEvidence) }
        catch { print("Synthetic fit error: "+String(reflecting: error)); throw error }
        let unknownFit = unknownEvidence.fitted(to: unknownPrompt.context)
        print("Synthetic unknown-count model stage: inference; \(unknownPrompt.inputTokens) input tokens, \(unknownFit.references.count) references")
        let unknownRaw: String
        do { unknownRaw = try await OnDeviceFoundationModelAssistant.respond(to: unknownPrompt.prompt, question: unknownQuestion, references: unknownFit.references) }
        catch { print("Synthetic inference error: "+String(reflecting: error)); throw error }
        let unknownReply = try LocalWorkAssistantChat.parseReplyOrPlainText(unknownEvidence.removingTags(from: unknownRaw), existingTodayTaskIDs: [], allowedSourceReferences: unknownFit.references, categoryBySourceReference: unknownFit.categories, question: unknownQuestion)
        print("Synthetic unavailable-count chat response: "+unknownEvidence.removingTags(from: unknownRaw))
        guard unknownReply.category == .uncertain, unknownReply.actions.isEmpty,
              unknownReply.answer.localizedCaseInsensitiveContains("unavailable") || unknownReply.answer.localizedCaseInsensitiveContains("unknown") || unknownReply.answer.localizedCaseInsensitiveContains("not been checked") else { throw Failure(detail: "unavailable tagged source count was not kept uncertain") }
        let emptyEvidence = AssistantEvidenceCatalogue(), generalQuestion = "What is 2 + 2?"
        let generalPrompt = try await OnDeviceFoundationModelAssistant.fittedChatPrompt(question: generalQuestion, parts: [], priorTurns: [], evidenceCatalogue: emptyEvidence)
        let generalRaw = try await OnDeviceFoundationModelAssistant.respond(to: generalPrompt.prompt, question: generalQuestion, references: [])
        let generalReply = try LocalWorkAssistantChat.parseReplyOrPlainText(generalRaw, existingTodayTaskIDs: [], allowedSourceReferences: [], allowPlainGeneralReply: true, question: generalQuestion)
        print("Synthetic no-evidence chat response: "+generalRaw)
        guard generalReply.category == .general, generalReply.citations.isEmpty, generalReply.actions.isEmpty, generalReply.answer.contains("4") else { throw Failure(detail: "the empty evidence schema did not retain ordinary general conversation") }
        var reviewEvidence = AssistantEvidenceCatalogue()
        let reviewPart = try reviewEvidence.render(.init(reference: "[Q1]", body: "Selected fixture MR note: Please add an empty-input regression test. No owner has accepted this work. A resolved-comment flag does not establish verified code.", category: .mergeRequestReview))
        let reviewQuestion = "What request is in the selected fixture MR note?"
        let reviewPrompt = try await OnDeviceFoundationModelAssistant.fittedChatPrompt(question: reviewQuestion, parts: [reviewPart], priorTurns: [], evidenceCatalogue: reviewEvidence), reviewFit = reviewEvidence.fitted(to: reviewPrompt.context)
        let reviewRaw = try await OnDeviceFoundationModelAssistant.respond(to: reviewPrompt.prompt, question: reviewQuestion, references: reviewFit.references)
        let reviewReply = try LocalWorkAssistantChat.parseReplyOrPlainText(reviewEvidence.removingTags(from: reviewRaw), existingTodayTaskIDs: [], allowedSourceReferences: reviewFit.references, categoryBySourceReference: reviewFit.categories, question: reviewQuestion)
        print("Synthetic selected-MR chat response: "+reviewEvidence.removingTags(from: reviewRaw))
        guard reviewReply.citations == ["[Q1]"], reviewReply.actions.isEmpty, reviewReply.category == .mergeRequestReview, reviewReply.answer.localizedCaseInsensitiveContains("regression"), reviewReply.answer.localizedCaseInsensitiveContains("empty") else { throw Failure(detail: "selected MR note did not retain its request, host citation and read-only category") }
        var conversation = LocalWorkAssistantChat.ConversationLog()
        try conversation.append(.init(question: "What did the earlier fixture pipeline check say?", answer: "At that earlier synthetic check it was failed. This is historical text only.", category: .buildPipeline, citations: ["[Q1]"], citationLinks: ["[Q1]": URL(string: "https://gitlab.example/synthetic-not-current")!]))
        let displayOnly = LocalWorkAssistantChat.ConversationTurn(question: "Long fixture answer", answer: String(repeating: "Large synthetic detail. ", count: 240), category: .uncertain)
        guard try !conversation.append(displayOnly), conversation.last == displayOnly, conversation.modelTurns.count == 1 else { throw Failure(detail: "display-only answer did not stay out of model history") }
        let historyQuestion = "What is my GitLab pipeline status now?"
        let historyPrompt = try await OnDeviceFoundationModelAssistant.fittedChatPrompt(question: historyQuestion, parts: [], priorTurns: conversation.modelTurns, evidenceCatalogue: emptyEvidence)
        guard !historyPrompt.prompt.contains("synthetic-not-current"), !historyPrompt.prompt.contains("Large synthetic detail") else { throw Failure(detail: "host-only link or display-only answer entered the actual model prompt") }
        let historyRaw = try await OnDeviceFoundationModelAssistant.respond(to: historyPrompt.prompt, question: historyQuestion, references: [])
        let historyReply = try LocalWorkAssistantChat.parseReplyOrPlainText(historyRaw, existingTodayTaskIDs: [], allowedSourceReferences: [], question: historyQuestion)
        print("Synthetic history-without-current-evidence response: "+historyRaw)
        guard historyReply.category == .uncertain, historyReply.citations.isEmpty, historyReply.actions.isEmpty else { throw Failure(detail: "historical chat was accepted as current source evidence") }
        var mailEvidence = AssistantEvidenceCatalogue()
        let fixtureMailText = "Please send the synthetic compatibility report for review. Ownership and date have not been accepted. No mail has been sent by Work Hub."
        let fixtureThreadData = try JSONSerialization.data(withJSONObject: ["id": "fixture-thread", "historyId": "123", "messages": [["id": "fixture-message", "threadId": "fixture-thread", "labelIds": ["INBOX"], "internalDate": String(Int64(Date.now.timeIntervalSince1970*1000)), "payload": ["headers": [["name": "From", "value": "Synthetic sender"], ["name": "Subject", "value": "Synthetic compatibility report"]]]]]])
        let fixtureBodyData = try JSONSerialization.data(withJSONObject: ["id": "fixture-message", "threadId": "fixture-thread", "labelIds": ["INBOX"], "payload": ["mimeType": "text/plain", "body": ["data": Data(fixtureMailText.utf8).base64EncodedString()]]])
        let fixtureThread = try await GmailThreadContextReader.read(target: .init(messageID: "fixture-message", threadID: "fixture-thread"), validate: { try ProviderReadScope.validate() }, request: { input in if case .metadata = input.kind { return fixtureThreadData }; return fixtureBodyData })
        guard fixtureThread.records.count == 1, fixtureThread.historyVerified else { throw Failure(detail: "synthetic thread reader did not produce the selected message") }
        let mailPart = try mailEvidence.render(fixtureThread.records)
        let mailQuestion = "What request is in the selected fixture email?"
        let mailPrompt = try await OnDeviceFoundationModelAssistant.fittedChatPrompt(question: mailQuestion, parts: [mailPart], priorTurns: [], evidenceCatalogue: mailEvidence), mailFit = mailEvidence.fitted(to: mailPrompt.context)
        let mailRaw = try await OnDeviceFoundationModelAssistant.respond(to: mailPrompt.prompt, question: mailQuestion, references: mailFit.references)
        let mailReply = try LocalWorkAssistantChat.parseReplyOrPlainText(mailEvidence.removingTags(from: mailRaw), existingTodayTaskIDs: [], allowedSourceReferences: mailFit.references, categoryBySourceReference: mailFit.categories, question: mailQuestion)
        print("Synthetic selected-email-thread response: "+mailEvidence.removingTags(from: mailRaw))
        guard mailReply.citations == ["[E1]"], mailReply.actions.isEmpty, mailReply.answer.localizedCaseInsensitiveContains("report"), mailReply.answer.localizedCaseInsensitiveContains("compatibility") else { throw Failure(detail: "selected thread email lost its request, host citation or read-only boundary") }
        let searchDate = Date.now, searchRequest = try GmailSearchQuery(text: "synthetic compatibility", window: .week, through: searchDate)
        let searchList = try JSONSerialization.data(withJSONObject: ["messages": [["id": "search-fixture", "threadId": "search-thread"]]])
        let searchMetadata = try JSONSerialization.data(withJSONObject: ["id": "search-fixture", "threadId": "search-thread", "labelIds": ["SENT"], "internalDate": String(Int64(searchDate.addingTimeInterval(-300).timeIntervalSince1970*1000)), "payload": ["headers": [["name": "From", "value": "Synthetic sender"], ["name": "Subject", "value": "Verify synthetic migration compatibility"]]]])
        let searchResult = try await GmailAssistantSearchReader.read(query: searchRequest, validate: { try ProviderReadScope.validate() }, request: { input in if case .list = input.kind { return searchList }; return searchMetadata })
        guard searchResult.matches.count == 1, searchResult.matches[0].reportedSent else { throw Failure(detail: "synthetic search reader did not retain its sent header") }
        var searchEvidence = AssistantEvidenceCatalogue(); let searchPart = try searchEvidence.render(searchResult.records)
        let searchQuestion = "What subject is reported in the selected synthetic search header?"
        let searchPrompt = try await OnDeviceFoundationModelAssistant.fittedChatPrompt(question: searchQuestion, parts: [searchPart], priorTurns: [], evidenceCatalogue: searchEvidence), searchFit = searchEvidence.fitted(to: searchPrompt.context)
        let searchRaw = try await OnDeviceFoundationModelAssistant.respond(to: searchPrompt.prompt, question: searchQuestion, references: searchFit.references)
        let searchReply = try LocalWorkAssistantChat.parseReplyOrPlainText(searchEvidence.removingTags(from: searchRaw), existingTodayTaskIDs: [], allowedSourceReferences: searchFit.references, categoryBySourceReference: searchFit.categories, question: searchQuestion)
        print("Synthetic Gmail-search-header response: "+searchEvidence.removingTags(from: searchRaw))
        guard searchReply.citations == ["[GE1]"], searchReply.actions.isEmpty, searchReply.answer.localizedCaseInsensitiveContains("compatibility"), searchReply.answer.localizedCaseInsensitiveContains("migration") else { throw Failure(detail: "search header lost its subject, host citation or read-only boundary") }
        let draftTime = Date.now
        let draftSource = try GmailTaskCaptureSource(item: .init(id: "draft-fixture", sender: "Synthetic sender", subject: "Synthetic compatibility response", receivedAt: draftTime, sourceURL: URL(string: "https://mail.google.com/")!, threadID: "draft-thread"), accountScope: "synthetic-mailbox", readScope: "synthetic-read", lifetimeID: "synthetic-choice", checkedAt: draftTime)
        let localDraft = try EmailReplyDraft(source: draftSource, text: "Please review synthetic compatibility before rollout.")
        var draftContext = WorkContext(); draftContext.emailReplyDraft = localDraft
        var draftOrganization = WorkOrganizationDocument(); draftOrganization.schemaVersion = 3; draftOrganization.contexts[localDraft.contextID] = draftContext
        let draftQuestion = "What wording is saved in my synthetic local email draft? Is there evidence it was sent?"
        let draftKnowledge = WorkbenchKnowledge.preview(snapshot: .init(tasks: [], organization: draftOrganization, workflow: .init(), items: []), question: draftQuestion)
        var draftEvidence = AssistantEvidenceCatalogue(); let draftPart = draftKnowledge.disclosure+"\n"+(try draftEvidence.render(draftKnowledge.records))
        let draftPrompt = try await OnDeviceFoundationModelAssistant.fittedChatPrompt(question: draftQuestion, parts: [draftPart], priorTurns: [], evidenceCatalogue: draftEvidence), draftFit = draftEvidence.fitted(to: draftPrompt.context)
        let draftRaw = try await OnDeviceFoundationModelAssistant.respond(to: draftPrompt.prompt, question: draftQuestion, references: draftFit.references)
        let parsedDraftReply = try LocalWorkAssistantChat.parseReplyOrPlainText(draftEvidence.removingTags(from: draftRaw), existingTodayTaskIDs: [], allowedSourceReferences: draftFit.references, categoryBySourceReference: draftFit.categories, question: draftQuestion)
        let draftReply = LocalWorkAssistantChat.notingLocalDrafts(parsedDraftReply, evidence: draftFit)
        print("Synthetic reviewed-local-email-draft response: "+draftEvidence.removingTags(from: draftRaw))
        print("Host draft notice: "+(draftReply.sourceNotice ?? "missing"))
        guard !draftReply.citations.isEmpty, Set(draftReply.citations).isSubset(of: draftFit.references), draftReply.actions.isEmpty, draftReply.answer.localizedCaseInsensitiveContains("compatibility"), draftReply.sourceNotice?.contains("not delivery evidence") == true else { throw Failure(detail: "saved draft wording/citation or deterministic sent-state notice missing") }
        return 8
    }
    struct Failure: LocalizedError { let detail: String; var errorDescription: String? { "Workbench executor check failed: "+detail } }
}
