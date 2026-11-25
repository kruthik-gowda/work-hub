import Foundation
import WorkHubCore

extension NativeWorkflowModel {
    func workbenchSnapshot() throws -> WorkbenchSnapshot {
        try LocalWorkRecoveryGate.withAccess(to: taskStore.fileURL) {
        // A failed local read must not turn into an empty writable snapshot.
        tasks = try taskStore.load(); organization = try organizationStore.load(); workflow = try workflowStore.load()
        savedMeetingNotes = try notesStore.load().notes.sorted { $0.createdAt > $1.createdAt }
        let items = workItems.map { item in
            let kind: WorkbenchItem.Kind = switch item.kind { case .task: .task; case .update: .update; case .review: .review; case .meeting: .meeting; case .note: .note }
            let version = item.meeting.map(MeetingAgenda.version) ?? attention.first(where: { $0.id == item.sourceID })?.version ?? reviews.first(where: { $0.id == item.sourceID })?.version
            return WorkbenchItem(id: item.id, title: item.title, kind: kind, active: item.active, version: version)
        }
        let prefs = LocalSourceAlertPreferences.load(from: defaults)
        return WorkbenchSnapshot(tasks: tasks, organization: organization, workflow: workflow, items: items, suggestions: taskSuggestions, notes: savedMeetingNotes, alerts: .init(sourceEnabled: prefs.isEnabled, followUpEnabled: defaults.bool(forKey: "workHubFollowUpAlertsEnabledV1"), quietStart: prefs.quietStartMinute, quietEnd: prefs.quietEndMinute), emailSources: emailTaskSources().filter { $0.isUsable() }, slackSources: slackTaskSources().filter { $0.isUsable() })
        }
    }
    func isCurrentLocalWorkSelection(_ selection: AssistantLocalWorkSelection) -> Bool {
        guard let current = try? workbenchSnapshot() else { return false }
        return selection.isCurrent(current)
    }
    func workbenchPreview(_ command: WorkbenchCommand) -> String {
        let item = workItems.first { $0.id == command.targetID }, project = organization.projects.first { $0.id.uuidString == command.targetID }
        let task = tasks.first { Self.taskKey($0.id) == command.targetID }
        let target = item?.title ?? project?.name ?? "Local Work Hub"
        let chosenProject = self.project(command.projectID)?.name ?? "Unassigned"
        let priority = command.priority?.displayLabel ?? "Normal"
        switch command.kind {
        case .captureSlackTask:
            guard let source = slackTaskSources().first(where:{ $0.id == command.targetID && $0.isUsable() }) else { return "This Slack selection expired. Read and choose it again." }
            if let existing = source.existingTask(in:tasks) { return "Already tracked: "+existing.title+" · "+existing.state.rawValue+". Existing title/details/date/priority/completion/project stay unchanged; no duplicate." }
            return "Create reviewed local task from partial Slack message\nSource: "+(source.message.sourceURL?.absoluteString ?? "Unavailable")+"\nChecked: "+source.checkedAt.formatted()+"\nQuoted excerpt (untrusted source text):\n"+source.message.excerpt+"\n\nTitle: "+(command.title ?? source.defaultTitle)+"\nDetails: "+(command.text ?? source.defaultDetail)+"\nDate: "+(command.date?.formatted(date:.complete,time:.omitted) ?? "Unknown")+"\nPriority: "+priority+"\nProject: "+chosenProject+"\n\nOwnership/urgency are unverified. Only reviewed task fields and a scoped message link are saved. No Slack message, read flag or reply is sent."
        case .saveEmailDraft:
            guard let source = emailTaskSources().first(where: { $0.id == command.targetID && $0.isUsable() }) else { return "The selected email expired. Choose it again." }
            let existing = context("source:"+source.taskSourceKey).emailReplyDraft
            return "Save an unsent local email draft\nFrom: "+source.sender+"\nSubject: "+source.subject+"\nMetadata checked: "+source.checkedAt.formatted()+"\nOriginal: "+source.sourceURL.absoluteString+"\n\nPreviously saved for this conversation:\n"+(existing?.text ?? "No saved draft")+"\n\nNew text:\n"+(command.text ?? "")+"\n\nThis stores reviewed wording and source metadata locally. It may appear in the selected Local work prompt. It never creates a Gmail draft, sends, marks read or marks replied. Existing context/project/follow-ups are kept. Browser account routing remains unverified."
        case .updateEmailDraft, .deleteEmailDraft:
            let existing = context(command.targetID ?? "").emailReplyDraft
            return (command.kind == .deleteEmailDraft ? "Delete local email draft" : "Update local email draft")+"\nSubject: "+(existing?.subject ?? "Unavailable")+"\nBefore:\n"+(existing?.text ?? "")+"\n\nAfter:\n"+(command.kind == .deleteEmailDraft ? "No saved draft. Project/context/reply tracking are kept." : (command.text ?? ""))+"\nGmail is unchanged; sent/reply state remains unknown. Guarded organization Undo is available."
        case .captureEmailTask:
            guard let source = emailTaskSources().first(where: { $0.id == command.targetID && $0.isUsable() }) else { return "This email selection expired or changed. Choose it again before capturing work." }
            if let existing = source.existingTask(in: tasks) {
                return "Already tracked for this scoped conversation: "+existing.title+"\nState: "+existing.state.rawValue+"\nNo task title, details, priority, date, completion or project will be changed; no duplicate will be added."
            }
            return "Create a local task from this email metadata snapshot:\nFrom: "+source.sender+"\nSubject: "+source.subject+"\nReported message time: "+source.receivedAt.formatted()+"\nMetadata checked: "+source.checkedAt.formatted()+"\nSource: "+source.sourceURL.absoluteString+"\n\nTitle: "+(command.title ?? source.defaultTitle)+"\nDetails: "+(command.text ?? source.defaultDetail)+"\nPriority: "+priority+"\nScheduled: "+(command.date?.formatted(date: .complete, time: .omitted) ?? "Unknown")+"\nProject: "+chosenProject+"\n\nMetadata does not establish responsibility or urgency. This stores only the reviewed task, scoped conversation reference and link. It does not read more mail, send a reply, mark read or infer completion. Browser account routing remains unverified."
        case .workPlan:
            let plan = command.plan ?? .init()
            let steps = plan.steps.enumerated().map { String($0.offset+1)+". "+($0.element.completedAt == nil ? "Open · " : "Complete locally · ")+$0.element.title }
            let dependencies = plan.dependsOn.map { id in tasks.first(where: { $0.id == id })?.title ?? "Unavailable saved task" }
            return "Replace local plan for "+target+"\n\n"+(steps.isEmpty ? "No steps" : steps.joined(separator: "\n"))+"\n\nDepends on: "+(dependencies.isEmpty ? "None" : dependencies.joined(separator: ", "))+"\nMissing or dismissed dependencies still block. Completing steps does not complete the parent task or change a provider. Guarded organization Undo is available."
        case .sourceAlerts: return "Turn "+(command.completed == true ? "on" : "off")+" High/Urgent source update alerts. Existing freshness, deduplication and quiet-hour rules apply. macOS permission and Focus control delivery."
        case .followUpAlerts: return "Turn "+(command.completed == true ? "on" : "off")+" private alerts for follow-up dates you set. macOS permission may be requested once; source scopes stay unchanged."
        case .quietHours: return String(format: "Set local quiet hours to %02d:%02d–%02d:%02d for source and follow-up alerts.", (command.quietStart ?? 0)/60, (command.quietStart ?? 0)%60, (command.quietEnd ?? 0)/60, (command.quietEnd ?? 0)%60)
        case .snoozeFollowUp: return "Move the active reminder for "+target+" by one hour, respecting quiet hours. Its original follow-up date remains saved."
        case .createTask: return "Create task: "+(command.title ?? "")+"\nDetails: "+(command.text ?? "")+"\nPriority: "+priority+"\nDate: "+(command.date ?? .now).formatted(date: .complete, time: .omitted)+"\nProject: "+chosenProject
        case .updateTask: return "Update task: "+target+"\nBefore: "+(task?.detail ?? "")+"\n\nChanges:\n"+[command.title.map { "Title: "+$0 }, command.text.map { "Details: "+$0 }, command.priority.map { "Priority: "+($0.displayLabel ?? "Normal") }, command.category.map { "Category: "+$0.displayName }].compactMap { $0 }.joined(separator: "\n")
        case .completeTask: return "Complete local task: "+target
        case .reopenTask: return "Reopen local task: "+target
        case .dismissTask: return "Dismiss local task: "+target+"\nThe record remains in local history and can be reopened."
        case .rescheduleTask: return "Reschedule task: "+target+"\nFrom: "+(task?.scheduledFor.formatted(date: .complete, time: .omitted) ?? "Unknown")+"\nTo: "+(command.date?.formatted(date: .complete, time: .omitted) ?? "Unknown")
        case .createProject: return "Create project: "+(command.title ?? "")+"\nOutcome: "+(command.text ?? "")+"\nMatching terms: "+(command.keywords ?? []).joined(separator: ", ")
        case .updateProject: return "Update project: "+target+"\nBefore outcome: "+(project?.outcome ?? "")+"\n\n"+[command.title.map { "Name: "+$0 }, command.text.map { "Outcome: "+$0 }, command.keywords.map { "Matching terms: "+$0.joined(separator: ", ") }, command.color.map { "Color: "+$0 }].compactMap { $0 }.joined(separator: "\n")
        case .archiveProject: return (command.archived == true ? "Archive project: " : "Unarchive project: ")+target+"\nExisting tasks and links are retained."
        case .linkProject: return "Project for "+target+"\nFrom: "+(self.project(context(command.targetID ?? "").projectID)?.name ?? "Unassigned")+"\nTo: "+chosenProject
        case .focusItem: return "Make current focus: "+target
        case .clearFocus: return "Clear the saved current focus. Context notes remain."
        case .resumeNote: return "Resume note for "+target+"\nBefore: "+context(command.targetID ?? "").resumeNote+"\nAfter: "+(command.text ?? "")
        case .setWaiting: return "Track a dated wait for "+target+"\nReason: "+(command.text ?? "")+"\nFollow-up: "+(command.date?.formatted(date: .complete, time: .omitted) ?? "Unknown")+"\nYour enabled follow-up alert and quiet-hour preferences apply."
        case .clearWaiting: return "Clear the dated wait for "+target+". Its pending reminder is cancelled; no source reply is sent."
        case .setReply: return "Local reply tracking for "+target+"\nState: "+(command.state ?? "")+"\nThis does not send a reply or mark a provider message read."
        case .reviewState: return "Local review state for "+target+"\nState: "+(command.state ?? "")+"\nReason: "+(command.text ?? "")+"\nThis never approves or merges the MR."
        case .reviewStep: return "Local review step for "+target+"\n"+(command.step.map { ReviewProgress.steps[$0] } ?? "Unknown")+" → "+(command.completed == true ? "Complete" : "Open")
        case .reviewDraft: return "Save an unsent local review draft for "+target+"\n\n"+(command.text ?? "")
        case .addSuggestion: return "Add evidence-linked suggestion to Today:\n"+(taskSuggestions.first { $0.id == command.targetID }?.suggestion.title ?? "Suggestion changed")
        case .dismissSuggestion: return "Dismiss this suggestion version locally. Restore and Undo remain available."
        case .snoozeSuggestion: return "Defer this suggestion version for one hour."
        case .setSourcePriority: return "Local urgency for "+target+" → "+priority+"\nThis is your override, not a provider severity or inferred deadline."
        case .updateNotes: return "Update reviewed local notes: "+target+"\n"+[command.title.map { "Title: "+$0 }, command.text.map { "Summary:\n"+$0 }].compactMap { $0 }.joined(separator: "\n")
        default: return "Open the requested local workbench view."
        }
    }
    func executeWorkbenchNavigation(_ command: WorkbenchCommand) throws {
        guard command.kind.isNavigation else { throw WorkbenchCommandError.invalid }
        switch command.kind {
        case .openMeetingCapture: showMeetingCapture()
        case .openPage:
            let pages: [String: HubPage] = ["today": .overview, "calendar": .calendar, "inbox": .inbox, "email_drafts": .inbox, "reviews": .reviews, "projects": .projects, "on_call": .onCall, "ai_usage": .aiUsage, "codex_usage": .aiUsage, "claude_usage": .aiUsage, "pi_usage": .aiUsage, "openrouter_usage": .aiUsage, "connections": .connections, "workstation": .workstation]
            guard let next = command.state.flatMap({ pages[$0] }) else { throw WorkbenchCommandError.invalid }
            let sources: [String: NativeUsageSource] = ["codex_usage": .codex, "claude_usage": .claude, "pi_usage": .pi, "openrouter_usage": .openRouter]
            if let state = command.state, let source = sources[state] { usageSource = source }
            if command.state == "email_drafts" { inboxMode = "Drafts" }
            if next == .connections && settingsWindowPresented { revealSettingsWindow() }
            else { page = next; showDashboardWindow() }
        case .openRecovery:
            settingsSection = .privacy
            if settingsWindowPresented { revealSettingsWindow() } else { page = .connections; showDashboardWindow() }
        case .openProjects: page = .projects; showDashboardWindow()
        case .openSuggestions: showDashboardWindow(); suggestionsPresented = true
        case .openSavedNotes: showDashboardWindow(); reloadLocal(); meetingNotesPresented = true
        case .openDailyUpdate: showDashboardWindow(); dailyUpdatePresented = true
        case .openFollowUpSettings: showFollowUpSettings()
        case .refreshSources: refresh()
        case .openItem: guard let item = workItems.first(where: { $0.id == command.targetID }) else { throw WorkbenchCommandError.targetChanged }; reveal(item)
        default: throw WorkbenchCommandError.invalid
        }
    }
    func executeWorkbenchRead(_ command: WorkbenchReadCommand, expectedScope: String) async throws -> WorkbenchReadResult {
        try Task.checkCancellation(); try ProviderReadScope.validate()
        guard !isFixture else { throw WorkbenchReadError.fixture }
        guard !expectedScope.isEmpty else { throw WorkbenchReadError.unavailable }
        switch command {
        case .searchGmail(let query):
            let result = try await readGmailSearch(query, expectedScope)
            try Task.checkCancellation(); try ProviderReadScope.validate()
            guard result.query == query else { throw WorkbenchCommandError.targetChanged }
            return .gmailSearch(result)
        case .readSlack(let query):
            let result = try await readSlackMessages(query, expectedScope)
            try Task.checkCancellation(); try ProviderReadScope.validate()
            guard result.query == query, result.scopeID == expectedScope else { throw WorkbenchCommandError.targetChanged }
            return .slackRead(result)
        }
    }
    func openEmailTaskCapture(_ source: GmailTaskCaptureSource) {
        guard canOpenSettingsWindow, emailTaskSources().contains(source), source.isUsable() else { notice = "Finish the open editor, or refresh and choose the email again."; return }
        emailCaptureSource = source; slackCaptureSource = nil; editingTask = nil; captureProjectID = nil; error = nil
        showDashboardWindow(); capturePresented = true
    }
    func saveEmailTaskCapture(source: GmailTaskCaptureSource, generation: UUID, title: String, detail: String, date: Date, priority: DailyTaskPriority, projectID: UUID?) {
        guard capturePresented, editingTask == nil, emailCaptureSource == source, generation == localWorkGeneration else { error = "This capture was replaced. Reopen it before saving."; return }
        error = nil
        do {
            let snapshot = try workbenchSnapshot()
            guard snapshot.emailSources.contains(source) else { throw WorkbenchCommandError.targetChanged }
            var raw: [String: Any] = ["type": "capture_email_task", "target_id": source.id, "title": title.trimmingCharacters(in: .whitespacesAndNewlines), "text": detail.trimmingCharacters(in: .whitespacesAndNewlines), "date": date.timeIntervalSince1970, "priority": ["routine", "normal", "high", "urgent"][priority.rawValue]]
            if let projectID { raw["project_id"] = projectID.uuidString }
            let command = try WorkbenchCommand.parse(raw, snapshot: snapshot)
            let proposal = try LocalWorkAssistantActionParser.workbenchProposal(command, snapshot: snapshot)
            try executeWorkbench(proposal, approval: proposal.approve())
            emailCaptureSource = nil; capturePresented = false
        } catch { self.error = error.localizedDescription }
    }
    func executeWorkbench(_ proposal: LocalWorkAssistantProposal, approval: LocalWorkAssistantApproval) throws {
        guard !consumedWorkbenchProposals.contains(proposal.id), approval.authorizes(proposal), case .workbench(let command) = approval.action,
              proposal.targetFingerprint == (try workbenchSnapshot().fingerprint(for: command)) else { throw WorkbenchCommandError.targetChanged }
        if command.kind.isNavigation { try executeWorkbenchNavigation(command); return }
        consumedWorkbenchProposals.insert(proposal.id)
        let target = command.targetID ?? ""
        let task = tasks.first { Self.taskKey($0.id) == target }
        func organizationChange(_ mutation: () throws -> WorkOrganizationUndo) throws {
            organize(mutation)
            guard organizationError == nil else { throw WorkbenchCommandError.targetChanged }
        }
        switch command.kind {
        case .captureSlackTask:
            guard let source = slackTaskSources().first(where:{ $0.id == command.targetID && $0.isUsable() }) else { throw WorkbenchCommandError.targetChanged }
            let result = try taskStore.addSuggestion(source.suggestion(title:command.title,detail:command.text,priority:command.priority),on:command.date ?? .now)
            if result.inserted {
                do { if let projectID = command.projectID { try organizationChange { try organizationStore.context(id:Self.taskKey(result.task.id),action:"Linked reviewed Slack task") { $0.projectID = projectID } } } }
                catch { let linkError = error; do { try taskStore.undoInsertion(result.task) } catch { undoTask = result.task; reloadLocal(); throw LocalWorkbenchSaveError.partialCapture }; throw linkError }
                undoTask = result.task
            }
            reloadLocal(); onWorkbenchChanged(); page = .overview; lastSlackCaptureTaskID = result.task.id
            notice = result.inserted ? "Reviewed Slack task saved locally with its original message link." : "Already tracked: "+result.task.title+". Existing work and project were kept."
            return
        case .saveEmailDraft:
            guard let source = emailTaskSources().first(where: { $0.id == command.targetID && $0.isUsable() }), let text = command.text else { throw WorkbenchCommandError.targetChanged }
            let id = "source:"+source.taskSourceKey
            let draft = try EmailReplyDraft(source: source, text: text, previous: context(id).emailReplyDraft)
            try organizationChange { try organizationStore.context(id: id, action: "Saved reviewed unsent email draft locally") { $0.emailReplyDraft = draft } }
            lastEmailDraftContextID = id; inboxMode = "Drafts"; page = .inbox
        case .updateEmailDraft:
            guard let draft = context(target).emailReplyDraft, let text = command.text else { throw WorkbenchCommandError.targetChanged }
            let updated = try draft.replacingText(text)
            try organizationChange { try organizationStore.context(id: target, action: "Updated reviewed unsent email draft locally") { $0.emailReplyDraft = updated } }
        case .deleteEmailDraft:
            guard context(target).emailReplyDraft != nil else { throw WorkbenchCommandError.targetChanged }
            try organizationChange { try organizationStore.context(id: target, action: "Deleted local email draft; source unchanged") { $0.emailReplyDraft = nil } }
        case .captureEmailTask:
            guard let source = emailTaskSources().first(where: { $0.id == command.targetID && $0.isUsable() }) else { throw WorkbenchCommandError.targetChanged }
            let result: (task: DailyTask, inserted: Bool)
            if let existing = source.existingTask(in: try taskStore.load()) { result = (existing, false) }
            else { result = try taskStore.addSuggestion(source.suggestion(title: command.title, detail: command.text, priority: command.priority), on: command.date ?? .now) }
            if result.inserted {
                do {
                    if let projectID = command.projectID { try organizationChange { try organizationStore.context(id: Self.taskKey(result.task.id), action: "Linked email task after explicit review") { $0.projectID = projectID } } }
                } catch {
                    let linkError = error
                    do { try taskStore.undoInsertion(result.task) } catch { undoTask = result.task; reloadLocal(); throw LocalWorkbenchSaveError.partialCapture }
                    throw linkError
                }
                undoTask = result.task
            }
            reloadLocal(); onWorkbenchChanged(); page = .overview
            lastEmailCaptureTaskID = result.task.id
            notice = result.inserted ? "Reviewed email task saved locally with its source link." : "Already tracked: "+result.task.title+". Existing work, dates, completion and project were kept."
            return
        case .quietHours:
            let prefs = LocalSourceAlertPreferences.load(from: defaults)
            LocalSourceAlertPreferences(isEnabled: prefs.isEnabled, includeSourceBreakdown: prefs.includeSourceBreakdown, quietStartMinute: command.quietStart ?? prefs.quietStartMinute, quietEndMinute: command.quietEnd ?? prefs.quietEndMinute).save(to: defaults)
        case .sourceAlerts, .followUpAlerts, .snoozeFollowUp:
            notice = "Checking the approved notification change…"
            Task { do { notice = try await performAlertCommand(command) } catch { self.error = error.localizedDescription } }
            return
        case .workPlan:
            guard let plan = command.plan else { throw WorkbenchCommandError.invalid }
            try organizationChange { try organizationStore.context(id: target, action: "Work steps and dependencies approved in chat") { $0.plan = plan.isEmpty ? nil : plan } }
        case .createTask:
            let task = try taskStore.add(title: command.title ?? "", detail: command.text ?? "", priority: command.priority ?? .normal, category: command.category ?? .task, on: command.date ?? .now)
            do {
                if let projectID = command.projectID { try organizationChange { try organizationStore.context(id: Self.taskKey(task.id), action: "Linked task from your chat command") { $0.projectID = projectID } } }
            } catch {
                let linkError = error
                do { try taskStore.undoInsertion(task) }
                catch { undoTask = task; reloadLocal(); throw LocalWorkbenchSaveError.partialCapture }
                throw linkError
            }
            undoTask = task; page = .overview
        case .updateTask:
            guard let task else { throw WorkbenchCommandError.targetChanged }
            try taskStore.edit(task.id, title: command.title ?? task.title, detail: command.text ?? task.detail, priority: command.priority, category: command.category)
        case .completeTask, .reopenTask, .dismissTask:
            guard let task else { throw WorkbenchCommandError.targetChanged }
            changeTask(task, operation: command.kind == .completeTask ? "complete" : (command.kind == .reopenTask ? "reopen" : "dismiss"))
            if error != nil { throw WorkbenchCommandError.targetChanged }
        case .rescheduleTask:
            guard let task, let date = command.date else { throw WorkbenchCommandError.targetChanged }
            try taskStore.edit(task.id, title: task.title, detail: task.detail, scheduledFor: date)
        case .createProject:
            let project = WorkProject(name: command.title ?? "", outcome: command.text ?? "", keywords: command.keywords ?? [], color: command.color ?? "blue")
            try organizationChange { try organizationStore.change { $0.projects.append(project) } }
            selectedProjectID = project.id; page = .projects
        case .updateProject, .archiveProject:
            guard let expected = organization.projects.first(where: { $0.id.uuidString == target }) else { throw WorkbenchCommandError.targetChanged }
            try organizationChange { try organizationStore.change { doc in
                guard let index = doc.projects.firstIndex(where: { $0.id == expected.id }), doc.projects[index] == expected else { throw WorkbenchCommandError.targetChanged }
                if let title = command.title { doc.projects[index].name = title }
                if let text = command.text { doc.projects[index].outcome = text }
                if let keywords = command.keywords { doc.projects[index].keywords = keywords }
                if let color = command.color { doc.projects[index].color = color }
                if let archived = command.archived { doc.projects[index].archived = archived }
            } }
        case .linkProject: try organizationChange { try organizationStore.context(id: target, action: "Project chosen in your chat command") { $0.projectID = command.projectID } }
        case .focusItem: try organizationChange { try organizationStore.change { $0.focus = .init(itemID: target) } }
        case .clearFocus: try organizationChange { try organizationStore.change { $0.focus = nil } }
        case .resumeNote: try organizationChange { try organizationStore.context(id: target, action: "Resume note from your chat command") { $0.resumeNote = command.text ?? "" } }
        case .setWaiting:
            guard let date = command.date else { throw WorkbenchCommandError.invalid }
            try organizationChange { try organizationStore.context(id: target, action: "Dated follow-up from your chat command") { $0.waiting = .init(reason: command.text ?? "", followUpAt: Calendar.current.startOfDay(for: date)) } }
        case .clearWaiting: try organizationChange { try organizationStore.context(id: target, action: "Cleared dated wait in chat") { $0.waiting = nil } }
        case .setReply:
            try organizationChange { try organizationStore.context(id: target, action: "Reply tracking chosen in chat") { $0.reply = command.state.flatMap(ReplyTracking.init(rawValue:)); $0.replyVersion = command.expectedVersion } }
        case .reviewState, .reviewStep, .reviewDraft:
            guard let review = reviews.first(where: { Self.sourceKey($0.id) == target }) else { throw WorkbenchCommandError.targetChanged }
            try workflowStore.changeReview(id: review.id, action: "Local review change approved in chat") { progress in
                if command.kind == .reviewState, let state = command.state.flatMap(LocalReviewState.resolve) {
                    progress.setLocalState(state)
                    if state == .waiting { progress.waitingReason = command.text }
                }
                if command.kind == .reviewDraft { progress.draft = command.text ?? "" }
                if let step = command.step { if command.completed == true { progress.completedSteps.insert(step) } else { progress.completedSteps.remove(step) } }
            }
        case .addSuggestion, .dismissSuggestion, .snoozeSuggestion:
            guard let item = taskSuggestions.first(where: { $0.id == target && $0.version == command.expectedVersion }) else { throw WorkbenchCommandError.targetChanged }
            if command.kind == .addSuggestion { acceptSuggestion(item) } else { decideSuggestion(item, later: command.kind == .snoozeSuggestion) }
            if error != nil { throw WorkbenchCommandError.targetChanged }
        case .setSourcePriority:
            guard let priority = command.priority else { throw WorkbenchCommandError.invalid }
            try workflowStore.changeDecision(id: target.hasPrefix("source:") ? String(target.dropFirst(7)) : target, action: "Urgency explicitly chosen in chat") { $0.priority = priority }
        case .updateNotes:
            guard var note = savedMeetingNotes.first(where: { "note:"+$0.id.uuidString == target }) else { throw WorkbenchCommandError.targetChanged }
            let before = note
            if let title = command.title { note.title = title }
            if let text = command.text { note.summary = text }
            meetingNotesUndo = try notesStore.save(note, expected: before)
        default: throw WorkbenchCommandError.invalid
        }
        reloadLocal(); onWorkbenchChanged()
        notice = "Your approved local change was saved. Provider state was not changed."
    }
}

enum LocalWorkbenchSaveError: LocalizedError {
    case partialCapture
    var errorDescription: String? { "The task was captured, but its project link could not be saved and rollback could not remove it. Review the task in Today; guarded Undo capture is available." }
}
