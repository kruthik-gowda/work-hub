import Foundation
import CryptoKit
import CoreFoundation

public struct WorkbenchItem: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case task, update, review, meeting, note }
    public let id: String
    public let title: String
    public let kind: Kind
    public let active: Bool
    public let version: String?
    public init(id: String, title: String, kind: Kind, active: Bool, version: String?) { self.id = id; self.title = title; self.kind = kind; self.active = active; self.version = version }
}

public struct WorkbenchAlertSettings: Codable, Equatable, Sendable {
    public let sourceEnabled: Bool
    public let followUpEnabled: Bool
    public let quietStart: Int
    public let quietEnd: Int
    public init(sourceEnabled: Bool = false, followUpEnabled: Bool = false, quietStart: Int = 1320, quietEnd: Int = 480) {
        self.sourceEnabled = sourceEnabled; self.followUpEnabled = followUpEnabled; self.quietStart = quietStart; self.quietEnd = quietEnd
    }
}
public struct WorkbenchSnapshot: Sendable {
    public let alerts: WorkbenchAlertSettings
    public let tasks: [DailyTask]
    public let organization: WorkOrganizationDocument
    public let workflow: DailyWorkflowDocument
    public let items: [WorkbenchItem]
    public let suggestions: [TaskSuggestionEvidence]
    public let notes: [SavedMeetingNote]
    public let emailSources: [GmailTaskCaptureSource]
    public let slackSources: [SlackTaskCaptureSource]
    public init(tasks: [DailyTask], organization: WorkOrganizationDocument, workflow: DailyWorkflowDocument, items: [WorkbenchItem], suggestions: [TaskSuggestionEvidence] = [], notes: [SavedMeetingNote] = [], alerts: WorkbenchAlertSettings = .init(), emailSources: [GmailTaskCaptureSource] = [], slackSources: [SlackTaskCaptureSource] = []) {
        self.alerts = alerts; self.tasks = tasks; self.organization = organization; self.workflow = workflow; self.items = items; self.suggestions = suggestions; self.notes = notes
        self.emailSources = emailSources; self.slackSources = slackSources
    }
    public func fingerprint(for command: WorkbenchCommand) throws -> String {
        struct Target: Codable {
            var task: DailyTask?
            var project: WorkProject?
            var item: WorkbenchItem?
            var context: WorkContext?
            var decision: WorkflowDecision?
            var reviewState: String?
            var reviewSteps: [Int]?
            var reviewDraft: String?
            var reviewWait: String?
            var alerts: WorkbenchAlertSettings?
            var note: SavedMeetingNote?
            var focus: WorkFocus?
            var names: [String]?
            var suggestionVersion: String?
            var dependencyTargets: [DailyTask]?
            var dependencyPlans: [String: WorkItemPlan]?
            var slackSource: SlackTaskCaptureSource?
            var emailSource: GmailTaskCaptureSource?
        }
        var value = Target()
        if let targetID = command.targetID {
            value.item = items.first { $0.id == targetID }
            value.context = organization.contexts[targetID]
            value.decision = workflow.decisions[targetID.hasPrefix("source:") ? String(targetID.dropFirst(7)) : "suggestion:"+targetID]
            if let raw = targetID.split(separator: ":").last, let id = UUID(uuidString: String(raw)) {
                value.task = tasks.first { $0.id == id }; value.note = notes.first { $0.id == id }
            }
            if targetID.hasPrefix("source:"), let review = workflow.reviews[String(targetID.dropFirst(7))] {
                value.reviewState = review.state; value.reviewSteps = review.completedSteps.sorted(); value.reviewDraft = review.draft; value.reviewWait = review.waitingReason
            }
            if let id = UUID(uuidString: targetID) { value.project = organization.projects.first { $0.id == id } }
            if let suggestion = suggestions.first(where: { $0.id == targetID }) { value.suggestionVersion = suggestion.version+"|"+suggestion.suggestion.sourceKey; value.context = organization.contexts["source:"+suggestion.id] }
        }
        if let id = command.projectID { value.project = organization.projects.first { $0.id == id } }
        if command.kind == .captureSlackTask { value.slackSource = slackSources.first { $0.id == command.targetID }; if let source = value.slackSource { value.task = source.existingTask(in: tasks) } }
        if [.captureEmailTask, .saveEmailDraft].contains(command.kind) {
            value.emailSource = emailSources.first { $0.id == command.targetID }
            if let source = value.emailSource {
                if command.kind == .captureEmailTask { value.task = source.existingTask(in: tasks) }
                else { value.context = organization.contexts["source:"+source.taskSourceKey] }
            }
        }
        if command.kind == .createProject { value.names = organization.projects.map { $0.name.lowercased() }.sorted() }
        if command.kind == .focusItem || command.kind == .clearFocus { value.focus = organization.focus }
        if [.sourceAlerts, .followUpAlerts, .quietHours].contains(command.kind) { value.alerts = alerts }
        if command.kind == .workPlan {
            let ids = Set(command.plan?.dependsOn ?? [])
            value.dependencyTargets = tasks.filter { ids.contains($0.id) }.sorted { $0.id.uuidString < $1.id.uuidString }
            value.dependencyPlans = organization.contexts.compactMapValues(\.plan)
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try encoder.encode(value)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Shared local capabilities. None can post to a source, execute code, read a
/// credential, expand a connector scope or accept an arbitrary URL/path.
public struct WorkbenchCommand: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case createTask = "create_task", updateTask = "update_task", completeTask = "complete_task", reopenTask = "reopen_task", dismissTask = "dismiss_task", rescheduleTask = "reschedule_task"
        case captureSlackTask = "capture_slack_task"
        case captureEmailTask = "capture_email_task", saveEmailDraft = "save_email_draft", updateEmailDraft = "update_email_draft", deleteEmailDraft = "delete_email_draft"
        case createProject = "create_project", updateProject = "update_project", archiveProject = "archive_project", linkProject = "link_project"
        case focusItem = "focus_item", clearFocus = "clear_focus", resumeNote = "save_resume_note", setWaiting = "set_waiting", clearWaiting = "clear_waiting", setReply = "set_reply"
        case reviewState = "set_review_state", reviewStep = "set_review_step", reviewDraft = "save_review_draft"
        case addSuggestion = "accept_suggestion", dismissSuggestion = "dismiss_suggestion", snoozeSuggestion = "defer_suggestion", setSourcePriority = "set_source_priority"
        case updateNotes = "update_meeting_notes"
        case workPlan = "set_work_plan"
        case sourceAlerts = "set_source_alerts", followUpAlerts = "set_follow_up_alerts", quietHours = "set_quiet_hours", snoozeFollowUp = "snooze_follow_up"
        case openPage = "open_page", openMeetingCapture = "open_meeting_capture"
        case openItem = "open_item", openProjects = "open_projects", openSuggestions = "open_suggestions", openSavedNotes = "open_saved_notes", openDailyUpdate = "open_daily_update", openFollowUpSettings = "open_follow_up_settings", openRecovery = "open_recovery", refreshSources = "refresh_sources"
        public var isNavigation: Bool { [.openPage, .openMeetingCapture, .openItem, .openProjects, .openSuggestions, .openSavedNotes, .openDailyUpdate, .openFollowUpSettings, .openRecovery, .refreshSources].contains(self) }
    }
    public let kind: Kind
    public let targetID: String?
    public let projectID: UUID?
    public let title: String?
    public let text: String?
    public let keywords: [String]?
    public let color: String?
    public let date: Date?
    public let priority: DailyTaskPriority?
    public let category: DailyTaskCategory?
    public let state: String?
    public let step: Int?
    public let completed: Bool?
    public let archived: Bool?
    public let quietStart: Int?
    public let quietEnd: Int?
    public let expectedVersion: String?
    public internal(set) var plan: WorkItemPlan?

    public static func parse(_ raw: [String: Any], snapshot: WorkbenchSnapshot, now: Date = .now) throws -> Self {
        guard let type = raw["type"] as? String, let kind = Kind(rawValue: type) else { throw WorkbenchCommandError.invalid }
        let fields: Set<String>
        switch kind {
        case .saveEmailDraft, .updateEmailDraft: fields = ["target_id", "text"]
        case .deleteEmailDraft: fields = ["target_id"]
        case .captureEmailTask, .captureSlackTask: fields = ["target_id", "title", "text", "date", "priority", "project_id"]
        case .workPlan: fields = ["target_id", "plan"]
        case .createTask: fields = ["title", "text", "priority", "category", "date", "project_id"]
        case .updateTask: fields = ["target_id", "title", "text", "priority", "category"]
        case .completeTask, .reopenTask, .dismissTask, .focusItem, .clearWaiting, .openItem, .addSuggestion, .dismissSuggestion, .snoozeSuggestion: fields = ["target_id"]
        case .snoozeFollowUp: fields = ["target_id"]
        case .sourceAlerts, .followUpAlerts: fields = ["completed"]
        case .quietHours: fields = ["quiet_start", "quiet_end"]
        case .rescheduleTask: fields = ["target_id", "date"]
        case .createProject: fields = ["title", "text", "keywords", "color"]
        case .updateProject: fields = ["target_id", "title", "text", "keywords", "color"]
        case .archiveProject: fields = ["target_id", "archived"]
        case .linkProject: fields = ["target_id", "project_id"]
        case .resumeNote, .reviewDraft: fields = ["target_id", "text"]
        case .setWaiting: fields = ["target_id", "text", "date"]
        case .setReply, .reviewState: fields = ["target_id", "state", "text"]
        case .reviewStep: fields = ["target_id", "step", "completed"]
        case .setSourcePriority: fields = ["target_id", "priority"]
        case .updateNotes: fields = ["target_id", "title", "text"]
        case .openPage: fields = ["state"]
        case .clearFocus, .openMeetingCapture, .openProjects, .openSuggestions, .openSavedNotes, .openDailyUpdate, .openFollowUpSettings, .openRecovery, .refreshSources: fields = []
        }
        guard Set(raw.keys).isSubset(of: fields.union(["type"])) else { throw WorkbenchCommandError.invalid }
        func string(_ key: String, max: Int, multiline: Bool = false) throws -> String? {
            guard let value = raw[key] else { return nil }
            guard let text = value as? String, text == text.trimmingCharacters(in: .whitespacesAndNewlines), text.count <= max,
                  !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) && !(multiline && [10, 13, 9].contains($0.value)) }) else { throw WorkbenchCommandError.invalid }
            return text
        }
        let target = try string("target_id", max: 2000), title = try string("title", max: [.createProject, .updateProject].contains(kind) ? 100 : 120), text = try string("text", max: [.reviewDraft, .saveEmailDraft, .updateEmailDraft].contains(kind) ? 16_000 : ([.createProject, .updateProject, .setWaiting].contains(kind) ? 1000 : 4000), multiline: true)
        var state = try string("state", max: 40)
        let color = try string("color", max: 20)
        var projectID: UUID?
        if let value = raw["project_id"], !(value is NSNull) {
            guard let value = value as? String, let id = UUID(uuidString: value), snapshot.organization.projects.contains(where: { $0.id == id && !$0.archived }) else { throw WorkbenchCommandError.targetChanged }
            projectID = id
        }
        let priority: DailyTaskPriority?
        if let value = raw["priority"] { guard let value = value as? String, let parsed = ["routine": DailyTaskPriority.routine, "normal": .normal, "high": .high, "urgent": .urgent][value] else { throw WorkbenchCommandError.invalid }; priority = parsed } else { priority = nil }
        let category: DailyTaskCategory?
        if let value = raw["category"] { guard let value = value as? String, let parsed = DailyTaskCategory(rawValue: value) else { throw WorkbenchCommandError.invalid }; category = parsed } else { category = nil }
        var date: Date?
        if let value = raw["date"] {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite, abs(number.doubleValue-now.timeIntervalSince1970) < 366*86_400 else { throw WorkbenchCommandError.invalid }
            date = Date(timeIntervalSince1970: number.doubleValue)
        }
        var keywords: [String]?
        if let value = raw["keywords"] { guard let values = value as? [String], values.count <= 8, values.allSatisfy({ (3...60).contains($0.count) && $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines) && $0.rangeOfCharacter(from: .controlCharacters) == nil }) else { throw WorkbenchCommandError.invalid }; keywords = values }
        if let color, !["blue", "teal", "purple", "orange", "pink"].contains(color) { throw WorkbenchCommandError.invalid }
        func bool(_ key: String) throws -> Bool? {
            guard let value = raw[key] else { return nil }
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { throw WorkbenchCommandError.invalid }
            return number.boolValue
        }
        let archived = try bool("archived"), completed = try bool("completed")
        var step: Int?
        if let value = raw["step"] { guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue == Double(number.intValue), ReviewProgress.steps.indices.contains(number.intValue) else { throw WorkbenchCommandError.invalid }; step = number.intValue }
        func minute(_ key: String) throws -> Int? {
            guard let value = raw[key] else { return nil }
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue == Double(number.intValue), (0..<1440).contains(number.intValue), number.intValue % 30 == 0 else { throw WorkbenchCommandError.invalid }
            return number.intValue
        }
        let quietStart = try minute("quiet_start"), quietEnd = try minute("quiet_end")
        let item = snapshot.items.first { $0.id == target }, suggestion = snapshot.suggestions.first { $0.id == target }
        let plan: WorkItemPlan?
        if kind == .workPlan {
            guard let target, item != nil, let rawPlan = raw["plan"] else { throw WorkbenchCommandError.targetChanged }
            let proposed = try WorkItemPlan.parseCommandObject(rawPlan, now: now)
            let old = snapshot.organization.contexts[target]?.plan
            let newTargets = Set(proposed.dependsOn).subtracting(old?.dependsOn ?? [])
            guard newTargets.isSubset(of: Set(snapshot.tasks.map(\.id))) else { throw WorkbenchCommandError.targetChanged }
            var contexts = snapshot.organization.contexts
            var context = contexts[target] ?? .init(); context.plan = proposed.isEmpty ? nil : proposed; contexts[target] = context
            try WorkPlanGraph.validate(contexts: contexts)
            plan = proposed
        } else { plan = nil }
        let task = item.flatMap { item in snapshot.tasks.first { "task:"+$0.id.uuidString == item.id } }
        let project = snapshot.organization.projects.first { $0.id.uuidString == target }
        let emailSource = snapshot.emailSources.first { $0.id == target }
        switch kind {
        case .captureSlackTask: guard snapshot.slackSources.first(where:{ $0.id == target })?.isUsable(now:now) == true, date != nil, title == nil || title?.isEmpty == false else { throw WorkbenchCommandError.targetChanged }
        case .saveEmailDraft: guard emailSource?.isUsable(now: now) == true, let text, !text.isEmpty, text.utf8.count <= 16_000 else { throw WorkbenchCommandError.targetChanged }
        case .updateEmailDraft: guard let target, snapshot.organization.contexts[target]?.emailReplyDraft != nil, let text, !text.isEmpty, text.utf8.count <= 16_000 else { throw WorkbenchCommandError.targetChanged }
        case .deleteEmailDraft: guard let target, snapshot.organization.contexts[target]?.emailReplyDraft != nil else { throw WorkbenchCommandError.targetChanged }
        case .captureEmailTask: guard emailSource?.isUsable(now: now) == true, date != nil, title == nil || title?.isEmpty == false else { throw WorkbenchCommandError.targetChanged }
        case .workPlan: break // Exact item, plan, dependency and cycle checks above.
        case .sourceAlerts, .followUpAlerts: guard completed != nil else { throw WorkbenchCommandError.invalid }
        case .quietHours: guard quietStart != nil, quietEnd != nil, quietStart != quietEnd else { throw WorkbenchCommandError.invalid }
        case .snoozeFollowUp: guard let target, item?.active == true, snapshot.organization.contexts[target]?.waiting != nil else { throw WorkbenchCommandError.targetChanged }
        case .createTask: guard title?.isEmpty == false else { throw WorkbenchCommandError.invalid }
        case .updateTask: guard task?.state == .open, title != nil || text != nil || priority != nil || category != nil, title == nil || title?.isEmpty == false else { throw WorkbenchCommandError.targetChanged }
        case .completeTask, .dismissTask, .rescheduleTask: guard task?.state == .open, kind != .rescheduleTask || date != nil else { throw WorkbenchCommandError.targetChanged }
        case .reopenTask: guard task != nil else { throw WorkbenchCommandError.targetChanged }
        case .createProject: guard title?.isEmpty == false, !snapshot.organization.projects.contains(where: { $0.name.caseInsensitiveCompare(title ?? "") == .orderedSame }) else { throw WorkbenchCommandError.ambiguous }
        case .updateProject:
            if let title, snapshot.organization.projects.contains(where: { $0.id != project?.id && $0.name.caseInsensitiveCompare(title) == .orderedSame }) { throw WorkbenchCommandError.ambiguous }
            guard project != nil, title != nil || text != nil || keywords != nil || color != nil, title == nil || title?.isEmpty == false else { throw WorkbenchCommandError.targetChanged }
        case .archiveProject: guard project != nil, archived != nil else { throw WorkbenchCommandError.targetChanged }
        case .linkProject: guard item != nil, raw["project_id"] != nil else { throw WorkbenchCommandError.targetChanged }
        case .focusItem: guard item?.active == true else { throw WorkbenchCommandError.targetChanged }
        case .resumeNote: guard item != nil, text != nil else { throw WorkbenchCommandError.targetChanged }
        case .setWaiting: guard item != nil, item?.active == true || item?.kind == .meeting, text?.isEmpty == false, date != nil else { throw WorkbenchCommandError.targetChanged }
        case .clearWaiting: guard item != nil else { throw WorkbenchCommandError.targetChanged }
        case .setReply: guard item?.kind == .update || item?.kind == .review, item?.version != nil, ["needsReply", "waiting", "done", "none"].contains(state ?? "") else { throw WorkbenchCommandError.invalid }
        case .reviewState:
            guard item?.kind == .review, let resolved = state.flatMap(LocalReviewState.resolve), resolved != .waiting || text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { throw WorkbenchCommandError.invalid }
            state = resolved.rawValue
        case .reviewStep: guard item?.kind == .review, step != nil, completed != nil else { throw WorkbenchCommandError.invalid }
        case .reviewDraft: guard item?.kind == .review, text != nil else { throw WorkbenchCommandError.invalid }
        case .setSourcePriority: guard (item?.kind == .update || item?.kind == .review), priority != nil else { throw WorkbenchCommandError.invalid }
        case .addSuggestion, .dismissSuggestion, .snoozeSuggestion: guard suggestion?.fresh == true, suggestion?.suppressed == false else { throw WorkbenchCommandError.targetChanged }
        case .updateNotes: guard item?.kind == .note, title != nil || text != nil, title == nil || title?.isEmpty == false, text == nil || text?.isEmpty == false else { throw WorkbenchCommandError.invalid }
        case .openItem: guard item != nil else { throw WorkbenchCommandError.targetChanged }
        case .openPage: guard ["today", "calendar", "inbox", "email_drafts", "reviews", "projects", "on_call", "ai_usage", "codex_usage", "claude_usage", "pi_usage", "openrouter_usage", "connections", "workstation"].contains(state ?? "") else { throw WorkbenchCommandError.invalid }
        case .clearFocus, .openMeetingCapture, .openProjects, .openSuggestions, .openSavedNotes, .openDailyUpdate, .openFollowUpSettings, .openRecovery, .refreshSources: break
        }
        return Self(kind: kind, targetID: target, projectID: projectID, title: title, text: text, keywords: keywords, color: color, date: date, priority: priority, category: category, state: state, step: step, completed: completed, archived: archived, quietStart: quietStart, quietEnd: quietEnd, expectedVersion: item?.version ?? suggestion?.version, plan: plan)
    }
}

public enum WorkbenchCommandError: LocalizedError {
    case invalid, targetChanged, ambiguous
    public var errorDescription: String? {
        switch self {
        case .invalid: "This request needs a supported action and valid values. Nothing changed."
        case .targetChanged: "The chosen item is unavailable or changed. Review a fresh proposal first."
        case .ambiguous: "Name one exact item or choose a different project name. I need your choice before changing anything."
        }
    }
}
