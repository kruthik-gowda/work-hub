import SwiftUI
import WorkHubCore

struct WorkSurfaceItem: Identifiable {
    enum Kind: String { case task = "Task", update = "Update", review = "Review", meeting = "Meeting", note = "Meeting notes" }
    let id: String
    let title: String
    let detail: String
    let kind: Kind
    let status: String
    var taskID: UUID? = nil
    var sourceID: String? = nil
    var meeting: MeetingSummary? = nil
    var active = true
    var savedNoteID: UUID? = nil
    var reference: String = ""
    var matchingText: String { title+" "+detail+" "+reference }
}

extension NativeWorkflowModel {
    static func taskKey(_ id: UUID) -> String { "task:"+id.uuidString }
    static func sourceKey(_ id: String) -> String { "source:"+id }
    static func meetingKey(_ item: MeetingSummary) -> String { MeetingAgenda.key(item) }
    func context(_ id: String) -> WorkContext { organization.contexts[id] ?? .init() }
    var activeProjects: [WorkProject] { organization.projects.filter { !$0.archived } }
    func project(_ id: UUID?) -> WorkProject? { organization.projects.first { $0.id == id } }
    var workItems: [WorkSurfaceItem] {
        let taskItems = tasks.map { task in
            WorkSurfaceItem(id: Self.taskKey(task.id), title: task.title, detail: task.detail, kind: .task, status: task.state.rawValue.capitalized, taskID: task.id, active: task.state == .open, reference: task.evidenceURL?.absoluteString ?? "")
        }
        let reviewItems = reviews.map { item in
            WorkSurfaceItem(id: Self.sourceKey(item.id), title: item.title, detail: item.provider+" · "+item.reference, kind: .review, status: progress(item).state, sourceID: item.id, active: progress(item).state != "Done locally", reference: item.url.absoluteString)
        }
        let reviewIDs = Set(reviews.map(\.id))
        let updates = attention.filter { !reviewIDs.contains($0.id) }.map { item in
            WorkSurfaceItem(id: Self.sourceKey(item.id), title: item.suggestion.title, detail: item.suggestion.sourceLabel+" · "+item.reason, kind: .update, status: decision(item).isHandled(version: item.version) ? "Handled locally" : "Loaded update", sourceID: item.id, active: !decision(item).isHandled(version: item.version), reference: item.suggestion.evidenceURL?.absoluteString ?? "")
        }
        let meetingItems = (calendarMeetings.isEmpty ? meetings : calendarMeetings).map { item in
            WorkSurfaceItem(id: Self.meetingKey(item), title: item.title, detail: item.startsAt.formatted(date: .abbreviated, time: .shortened), kind: .meeting, status: item.endsAt > .now ? "Upcoming" : "Ended", meeting: item, active: item.endsAt > .now || context(Self.meetingKey(item)).waiting != nil)
        }
        let noteItems = savedMeetingNotes.map { note in WorkSurfaceItem(id: "note:"+note.id.uuidString, title: note.title, detail: "Reviewed notes · "+note.createdAt.formatted(date: .abbreviated, time: .shortened), kind: .note, status: "Saved locally", savedNoteID: note.id) }
        let loaded = taskItems + reviewItems + updates + meetingItems + noteItems
        let ids = Set(loaded.map(\.id))
        let unavailable = organization.contexts.compactMap { id, context -> WorkSurfaceItem? in
            guard !ids.contains(id), !id.hasPrefix("task:"), context.emailReplyDraft != nil || context.waiting != nil || context.reply == .waiting || context.projectID != nil || !context.resumeNote.isEmpty || context.plan != nil else { return nil }
            if let draft = context.emailReplyDraft {
                return .init(id: id, title: draft.subject, detail: "Saved unsent email draft · current source state unknown", kind: .update, status: "Unsent local draft", sourceID: draft.sourceKey)
            }
            if id.hasPrefix("note:") {
                return .init(id: id, title: "Reviewed notes no longer saved", detail: "Local project/context is kept. Restore the reviewed notes from backup to use it again, or clear the context explicitly.", kind: .note, status: "Notes unavailable", active: false, savedNoteID: UUID(uuidString: String(id.dropFirst(5))))
            }
            return .init(id: id, title: "Saved follow-up · source not loaded", detail: "Your local context is retained. Refresh the source to restore its title and open the original item.", kind: .update, status: "Source unavailable", sourceID: id.hasPrefix("source:") ? String(id.dropFirst(7)) : nil)
        }
        return loaded + unavailable
    }
    var waitingItems: [WorkSurfaceItem] {
        workItems.filter { $0.active && waitingReason($0) != nil }
            .sorted { (context($0.id).waiting?.followUpAt ?? .distantFuture) < (context($1.id).waiting?.followUpAt ?? .distantFuture) }
    }
    func waitingReason(_ item: WorkSurfaceItem) -> String? {
        if let waiting = context(item.id).waiting { return waiting.reason }
        if let plan = context(item.id).plan {
            let unresolved = WorkPlanGraph.unresolved(plan, tasks: tasks)
            if !unresolved.isEmpty {
                let names = unresolved.prefix(3).map { id in tasks.first(where: { $0.id == id }).map { $0.title+($0.state == .dismissed ? " (dismissed, not completed)" : "") } ?? "Unavailable saved task" }
                return "Depends on: "+names.joined(separator: ", ")+(unresolved.count > 3 ? " and more" : "")
            }
        }
        if context(item.id).reply == .waiting { return "Waiting for reply" }
        if let review = reviews.first(where: { Self.sourceKey($0.id) == item.id }), progress(review).state == "Waiting" { return progress(review).waitingReason?.isEmpty == false ? progress(review).waitingReason : "Waiting · reason not recorded" }
        return nil
    }
    var dueWaitingItems: [WorkSurfaceItem] { waitingItems.filter { context($0.id).waiting.map { $0.followUpAt <= .now } ?? false } }
    var focusedItem: WorkSurfaceItem? { workItems.first { $0.id == organization.focus?.itemID && $0.active } }
    var nextCommitment: DailyTask? {
        if let item = focusedItem, let task = tasks.first(where: { $0.id == item.taskID }), waitingReason(item) == nil { return task }
        let items = workItems
        return todayTasks.first { task in items.first(where: { $0.taskID == task.id }).map { waitingReason($0) == nil } ?? false }
    }
    func localPriorityAnswer() throws -> String {
        reloadLocal()
        if error != nil || organizationError != nil || workflowError != nil { throw WorkOrganizationError.changed }
        guard let task = nextCommitment else {
            return todayTasks.isEmpty ? "There are no open Today commitments in your saved work. Review Inbox or add a task when ready." : "Your open Today commitments have recorded waits or dependencies. Review Waiting in Projects before choosing a next step."
        }
        let id = Self.taskKey(task.id)
        let reason = organization.focus?.itemID == id ? "It is your saved focus and has no recorded wait or unfinished dependency." : "It has the highest saved priority ("+((task.priority ?? .normal).displayLabel ?? "Normal")+") among your available Today commitments; ties use the oldest created task."
        let project = project(context(id).projectID).map { "Project: "+$0.name+"." } ?? "No project link is saved yet; Organize projects can help review matches."
        return "Start with “"+task.title+"”.\n\n"+reason+" "+project+"\n\nUncertain: saved priority is not proof of live urgency. This local ranking does not read new Slack, email, MR or incident updates. Nothing was changed."
    }
    func replyReason(_ entry: AttentionEntry) -> String? {
        let state = context(Self.sourceKey(entry.id))
        if state.replyNeedsReview(version: entry.version) { return state.replyVersion == entry.version ? "You marked this to reply" : "New activity since your reply decision; review again" }
        if state.reply == .done || state.reply == .waiting { return nil }
        return entry.replyReason
    }
    var replyCount: Int { attention.filter { replyReason($0) != nil && !decision($0).isHandled(version: $0.version) && !decision($0).isSnoozed(version: $0.version) }.count }
    func organize(_ mutation: () throws -> WorkOrganizationUndo) {
        do {
            let operation = try mutation()
            if let previous = organizationUndo { organizationUndoHistory.append(previous); organizationUndoHistory = Array(organizationUndoHistory.suffix(19)) }
            organizationUndo = operation; organization = try organizationStore.load(); organizationError = nil
            onWorkbenchChanged()
        }
        catch { organizationError = error.localizedDescription }
    }
    func undoOrganization() {
        guard let undo = organizationUndo else { return }
        do { try organizationStore.undo(undo); organization = try organizationStore.load(); if !organization.projects.contains(where: { $0.id == selectedProjectID }) { selectedProjectID = nil }; organizationUndo = organizationUndoHistory.popLast(); organizationError = nil; notice = "Organization change undone." }
        catch { organizationError = error.localizedDescription }
    }
    func linkProject(_ projectID: UUID?, to id: String) {
        guard context(id).projectID != projectID else { return }
        organize { try organizationStore.context(id: id, action: projectID == nil ? "Unlinked project" : "Linked project by you") { $0.projectID = projectID } }
    }
    func inheritProject(_ projectID: UUID, task: DailyTask) {
        // Accepted new tasks inherit only the explicitly linked parent project.
        linkProject(projectID, to: Self.taskKey(task.id))
    }
    func saveContext(_ item: WorkSurfaceItem, projectID: UUID?, note: String, waiting: WorkWaiting?, plan: WorkItemPlan, expected: WorkContext) {
        do {
            tasks = try taskStore.load()
            let newTargets = Set(plan.dependsOn).subtracting(expected.plan?.dependsOn ?? [])
            guard newTargets.isSubset(of: Set(tasks.map(\.id))) else { throw WorkPlanError.changed }
            organize { try organizationStore.change { doc in
                guard (doc.contexts[item.id] ?? .init()) == expected else { throw WorkPlanError.changed }
                var value = expected
                value.projectID = projectID; value.resumeNote = note; value.waiting = waiting; value.plan = plan.isEmpty ? nil : plan
                value.recordChange("Saved context, steps, dependencies and follow-up")
                doc.contexts[item.id] = value
            } }
            if organizationError == nil { organizingItem = nil; notice = "Context and work plan saved on this Mac."; onWorkbenchChanged() }
        } catch { organizationError = error.localizedDescription }
    }
    func saveProject(_ value: WorkProject) {
        organize { try organizationStore.change { doc in
            if let index = doc.projects.firstIndex(where: { $0.id == value.id }) { doc.projects[index] = value }
            else { doc.projects.append(value) }
        } }
        if organizationError == nil { projectEditorPresented = false; selectedProjectID = value.id; notice = "Project saved. Suggested matches stay unlinked until you choose Link." }
    }
    func setReply(_ entry: AttentionEntry, _ state: ReplyTracking?) {
        organize { try organizationStore.context(id: Self.sourceKey(entry.id), action: state?.title ?? "Stopped tracking reply") { $0.reply = state; $0.replyVersion = entry.version } }
    }
    func clearWaiting(_ item: WorkSurfaceItem) {
        organize { try organizationStore.context(id: item.id, action: "No longer waiting") { $0.waiting = nil } }
    }
    func focus(_ item: WorkSurfaceItem) {
        organize { try organizationStore.change { $0.focus = .init(itemID: item.id) } }
        notice = "Focus saved. Resume context is available from Today."
    }
    func reveal(_ item: WorkSurfaceItem) {
        switch item.kind {
        case .task:
            if let task = tasks.first(where: { $0.id == item.taskID }) { editingTask = task; capturePresented = true }
        case .review: pendingReviewID = item.sourceID; page = .reviews
        case .update:
            if context(item.id).emailReplyDraft != nil { inboxMode = "Drafts"; page = .inbox; return }
            pendingInboxID = item.sourceID; inboxMode = "All updates"; page = .inbox
        case .meeting: preparationMeeting = item.meeting
        case .note: selectedMeetingNoteID = item.savedNoteID; meetingNotesPresented = true
        }
    }
    func showReplies() { inboxMode = "Replies"; page = .inbox }
    var dailyUpdateText: String {
        let projectNames = Dictionary(uniqueKeysWithValues: organization.projects.map { ($0.id, $0.name) })
        let projects = Dictionary(uniqueKeysWithValues: tasks.compactMap { task -> (UUID, UUID)? in context(Self.taskKey(task.id)).projectID.map { (task.id, $0) } })
        var text = LocalDailyUpdate.draft(tasks: tasks, waiting: waitingItems.compactMap { item in context(item.id).waiting.map { (item.title, $0.reason, $0.followUpAt) } }, projectNames: projectNames, taskProjects: projects)
        let undated = waitingItems.filter { context($0.id).waiting == nil }
        if !undated.isEmpty { text += "\n\nWaiting · follow-up date not set\n"+undated.prefix(8).map { "- "+$0.title+" — "+(waitingReason($0) ?? "Waiting") }.joined(separator: "\n") }
        return text
    }
}
