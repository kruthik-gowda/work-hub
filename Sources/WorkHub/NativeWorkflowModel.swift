import SwiftUI
import WorkHubCore

struct AttentionEntry: Identifiable {
    let id: String
    let version: String
    let suggestion: LocalTaskSuggestion
    let reason: String
    let coverage: String
    let legacyTaskKeys: Set<String>
    var slackMessage: (channel: String, timestamp: String)? = nil
    var replyReason: String? = nil
    var sourceFresh = false
    var signal: TaskSuggestionSignal = .sourceRule
}

struct NativeReviewEntry: Identifiable {
    let id: String
    let title: String
    let reference: String
    let provider: String
    let authored: Bool
    let url: URL
    let version: String
    let activity: String
    let pipeline: String
    let coverage: String
    let updatedAt: Date?
    var pipelineStatus: String? = nil
    var sourceFresh = false
}

struct NativeSourceState: Identifiable {
    var id: String { name }
    let name: String
    let detail: String
}

@MainActor
final class NativeWorkflowModel: ObservableObject {
    struct DailyCheckIn: Identifiable {
        let id = UUID()
        let date: Date
        let title: String
        let detail: String
        let actionTitle: String
        let perform: () -> Void
        let dismiss: () -> Void
    }
    @Published var dailyCheckIn: DailyCheckIn?
    func resolveDailyCheckIn(_ id: UUID, perform: Bool, now: Date = .now) {
        guard let prompt = dailyCheckIn, prompt.id == id else { return }
        dailyCheckIn = nil
        guard Calendar.current.isDate(prompt.date,inSameDayAs:now) else { return }
        if perform { prompt.perform() } else { prompt.dismiss() }
    }
    @Published var localReviewSession: LocalReviewSession?
    @Published var localAgentSession: LocalAgentSession?
    var codeReviewChoice: (NativeReviewEntry) -> GitLabAssistantConversationChoice? = { _ in nil }
    var readGitHubCodeReview: (NativeReviewEntry,UInt64) async throws -> ReviewCodeContext = { _,_ in throw WorkbenchReadError.unavailable }
    var readCodeReview: (GitLabAssistantConversationChoice) async throws -> GitLabCodeContext = { _ in throw WorkbenchReadError.unavailable }
    let isFixture: Bool
    lazy var followUpNotifications = isFixture ? FollowUpNotifications(defaults: defaults, isolated: true) : FollowUpNotifications.shared
    lazy var usageFeeds = isFixture ? AIUsageFeeds(isolated: true) : AIUsageFeeds.shared
    /// External surfaces are deliberately unreachable in rendered fixtures.
    @discardableResult func allowExternalInteraction(_ action: String) -> Bool {
        guard !isFixture else { notice = "Synthetic fixture · \(action) is disabled. Your real setup is untouched."; return false }
        return true
    }
    func presentVoice(purpose: MeetingAssistant.Purpose, title: String? = nil, meetingID: String? = nil) {
        guard allowExternalInteraction("voice and meeting capture") else { return }
        MeetingAssistant.shared.present(purpose: purpose, title: title, meetingID: meetingID)
    }
    static let focusSearch = Notification.Name("com.local.workhub.focusLoadedSearch")
    @Published var page: HubPage? = .overview
    @Published var tasks: [DailyTask] = []
    @Published var attention: [AttentionEntry] = []
    @Published var reviews: [NativeReviewEntry] = []
    @Published var sources: [NativeSourceState] = []
    @Published var inventory: WorkstationSnapshot?
    @Published var onCall = NativeOnCallSnapshot()
    @Published var onCallRefreshing = false
    var refreshOnCall: () -> Void = {}
    var chooseRepository: () -> Void = {}
    @Published var usageSource = NativeUsageSource.pi
    @Published var piUsage = PiUsageSummary.empty
    @Published var usageScannedAt: Date?
    @Published var usageScanBusy = false
    @Published var inventoryScanBusy = false
    var rescanInventory: () -> Void = {}
    @Published var routerUsage: OpenRouterLiveUsage?
    @Published var routerConnected = false
    @Published var routerRefreshing = false
    @Published var routerError: String?
    @Published var offlineOnly = false
    @Published var settingsSection: NativeSettingsSection = .connections
    @Published var settingsWindowPresented = false
    @Published var jiraSetupPresented = false
    func showJiraSetup() {
        guard allowExternalInteraction("Jira setup"), canOpenSettingsWindow else { return }
        jiraSetupPresented = true
        if settingsWindowPresented { revealSettingsWindow() } else { showDashboardWindow() }
    }
    var showDashboardWindow: () -> Void = {}
    var revealSettingsWindow: () -> Void = {}
    var canOpenSettingsWindow: Bool {
        !jiraSetupPresented && !legacySettingsPresented && workRecoverySession == nil && !followUpSettingsPresented && !savedAccessPresented &&
        aiDraftReview == nil && emailDraftEditor == nil && !capturePresented && !projectEditorPresented && organizingItem == nil &&
        localReviewSession == nil && localAgentSession == nil && projectOrganizationReview == nil && !dailyUpdatePresented && preparationMeeting == nil && !suggestionsPresented && !meetingNotesPresented
    }
    var settingsHasSheet: Bool { jiraSetupPresented || legacySettingsPresented || workRecoverySession != nil || followUpSettingsPresented || savedAccessPresented }
    func showDashboardPage(_ page: HubPage) { self.page = page; navigate(page); showDashboardWindow() }
    @Published var legacySettingsPresented = false
    var prepareSettingsForm: (Int) -> Void = { _ in }
    var reviewCalendarIdentity: () -> Void = {}
    var discardCalendarIdentityOriginal: () -> Void = {}
    @Published var calendarIdentityRepairStatus = "Only repair invalid local Calendar identity metadata after review. Source access and saved work are kept."
    var preferencesChanged: () -> Void = {}
    var reviewTaskCleanup: () -> Void = {}
    @Published var aiTools: [DetectedAITool] = []
    @Published var machineSummary = "Local inventory has not loaded."
    var rescanUsage: () -> Void = {}
    var refreshRouter: () -> Void = {}
    private func canPresentSettingsSheet() -> Bool {
        if settingsWindowPresented { revealSettingsWindow() }
        guard !settingsHasSheet, settingsWindowPresented || canOpenSettingsWindow else {
            notice = "Finish or cancel the open dialog before opening another Settings dialog."; return false
        }
        return true
    }
    func openSettings(_ section: Int) { guard allowExternalInteraction("account and advanced forms"), canPresentSettingsSheet() else { return }; prepareSettingsForm(section); legacySettingsPresented = true }
    func showSavedAccess() { guard allowExternalInteraction("Keychain access"), canPresentSettingsSheet() else { return }; savedAccessPresented = true }
    func showFollowUpSettings() { guard canPresentSettingsSheet() else { return }; followUpSettingsPresented = true }
    @Published var meetings: [MeetingSummary] = []
    @Published var calendarMeetings: [MeetingSummary] = []
    @Published var calendarSource = AgendaSourceState()
    @Published var meetingActions: [MeetingActionRecord] = []
    @Published var meetingActionError: String?
    @Published var joiningMeetingID: String?
    var joinMeeting: (MeetingSummary) -> Void = { _ in }
    @Published var workflow = DailyWorkflowDocument()
    @Published var isRefreshing = false
    @Published var status = "Source data has not loaded this session."
    @Published var error: String?
    @Published var workflowError: String?
    @Published var notice: String?
    @Published var aiDraftReview: AITaskReviewSession?
    var currentTaskDraftContext: () throws -> TaskDraftContext.State = { .init(tasks: [], sources: [], meetings: [], sourceScopeID: "unavailable") }
    @Published var capturePresented = false
    @Published var editingTask: DailyTask?
    @Published var slackCaptureSource: SlackTaskCaptureSource?
    var slackTaskSources: () -> [SlackTaskCaptureSource] = { [] }
    var readSlackMessages: (SlackReadQuery, String) async throws -> SlackReadResult = { _, _ in throw WorkbenchReadError.unavailable }
    var lastSlackCaptureTaskID: UUID?
    @Published var emailDraftEditor: EmailDraftEditorSession?
    @Published var emailCaptureSource: GmailTaskCaptureSource?
    var lastEmailDraftContextID: String?
    var lastEmailCaptureTaskID: UUID?
    var emailTaskSources: () -> [GmailTaskCaptureSource] = { [] }
    var readGmailSearch: (GmailSearchQuery, String) async throws -> GmailSearchResult = { _, _ in throw WorkbenchReadError.unavailable }
    @Published var undoTask: DailyTask?
    @Published var senseiRunningID: String?
    @Published var openingSourceID: String?
    @Published var organization = WorkOrganizationDocument()
    @Published var organizationError: String?
    @Published var organizationUndo: WorkOrganizationUndo?
    var organizationUndoHistory: [WorkOrganizationUndo] = []
    @Published var organizingItem: WorkSurfaceItem?
    @Published var projectEditorPresented = false
    @Published var projectOrganizationReview: ProjectOrganizationReview?
    @Published var editingProject: WorkProject?
    @Published var captureProjectID: UUID?
    @Published var dailyUpdatePresented = false
    @Published var preparationMeeting: MeetingSummary?
    @Published var pendingInboxID: String?
    @Published var pendingReviewID: String?
    @Published var inboxMode = "Needs you"
    @Published var selectedProjectID: UUID?
    @Published var suggestionsPresented = false
    @Published var followUpSettingsPresented = false
    @Published var savedAccessPresented = false
    @Published var suggestionUndo: WorkflowDecisionUndo?
    @Published var savedMeetingNotes: [SavedMeetingNote] = []
    @Published var meetingNotesError: String?
    @Published var meetingNotesPresented = false
    @Published var notesCleanup: NotesCleanupSession?
    @Published var notesRestore: NotesRestoreSession?
    @Published var selectedMeetingNoteID: UUID?
    var pendingMeetingNoteTaskID: UUID?
    @Published var meetingNotesUndo: MeetingNotesUndo?
    @Published var workRecoverySession: WorkRecoverySession?
    @Published var workRecoveryUndo: LocalWorkRecoveryUndo?
    @Published var workRecoveryBusy = false
    @Published var workRecoveryError: String?
    @Published var localWorkGeneration = UUID()
    var consumedWorkRecoverySessions = Set<UUID>()
    var prepareRecoveryIdentity: () -> Void = {}
    var canRestoreLocalWork: () -> Bool = { true }
    var didRestoreLocalWork: () -> Void = {}

    var navigate: (HubPage) -> Void = { _ in }
    var refresh: () -> Void = {}
    var draftPlan: () -> Void = {}
    var findSlackTasks: () -> Void = {}
    var recap: () -> Void = {}
    var ask: () -> Void = {}
    var sensei: (NativeReviewEntry) -> Void = { _ in }
    var open: (URL) -> Void = { _ in }
    let taskStore: DailyTaskStore
    let workflowStore: DailyWorkflowStore
    let organizationStore: WorkOrganizationStore
    let notesStore: MeetingNotesStore
    let meetingStore: MeetingActionStore
    let defaults: UserDefaults
    var consumedWorkbenchProposals = Set<UUID>()
    /// Unsaved conflicting editor text survives changing review selection in
    /// this process. It is not persisted or silently merged with saved work.
    var retainedReviewDrafts: [String: (base: String, text: String)] = [:]
    var showMeetingCapture: () -> Void = {}
    var onWorkbenchChanged: () -> Void = {}
    var sourceAlertReconcile: () -> Void = {}
    @Published var sourceAlertStatus = "Newly connected scopes are baselined. Alerts contain counts only; source details stay in Work Hub."
    var performAlertCommand: (WorkbenchCommand) async throws -> String = { _ in throw WorkbenchCommandError.invalid }

    init(taskStore: DailyTaskStore = .applicationStore(), workflowStore: DailyWorkflowStore = .applicationStore(), organizationStore: WorkOrganizationStore = .applicationStore(), notesStore: MeetingNotesStore = .applicationStore(), meetingStore: MeetingActionStore = .applicationStore(), defaults: UserDefaults = .standard, fixtureRoot: URL? = nil) {
        if let root = fixtureRoot {
            // A fixture flag must never be combined with default user stores.
            let files = [taskStore.fileURL, workflowStore.fileURL, organizationStore.fileURL, notesStore.fileURL, meetingStore.fileURL]
            precondition(root.lastPathComponent.hasPrefix("workhub-rendered-") && root.deletingLastPathComponent().standardizedFileURL == FileManager.default.temporaryDirectory.standardizedFileURL && files.allSatisfy { $0.deletingLastPathComponent() == root } && defaults !== UserDefaults.standard, "Fixtures require explicit private temporary stores and isolated preferences")
        }
        self.isFixture = fixtureRoot != nil
        self.taskStore = taskStore
        self.workflowStore = workflowStore
        self.organizationStore = organizationStore
        self.notesStore = notesStore; self.meetingStore = meetingStore; self.defaults = defaults
        reloadLocal()
    }
    func reloadLocal() {
        do { try LocalWorkRecoveryGate.withAccess(to: taskStore.fileURL) {
        reloadMeetingChoices()
        do { tasks = try taskStore.load() } catch { self.error = error.localizedDescription }
        do { workflow = try workflowStore.load(); workflowError = nil }
        catch { workflowError = error.localizedDescription }
        do { organization = try organizationStore.load(); organizationError = nil }
        catch { organizationError = error.localizedDescription }
        do { savedMeetingNotes = try notesStore.load().notes.sorted { $0.createdAt > $1.createdAt }; meetingNotesError = nil }
        catch { meetingNotesError = error.localizedDescription }
        } } catch {
            let message = error.localizedDescription
            self.error = message; workflowError = message; organizationError = message; meetingNotesError = message; meetingActionError = message
        }
    }
    func reloadMeetingChoices() {
        do { meetingActions = try meetingStore.records(); meetingActionError = nil }
        catch { meetingActionError = error.localizedDescription }
    }
    func chooseMeeting(_ meeting: MeetingSummary, action: MeetingActionRecord.Action, now: Date = .now) {
        guard calendarMeetings.contains(meeting) || meetings.contains(meeting), action != .joined else { meetingActionError = MeetingChoiceError.changed.localizedDescription; return }
        do {
            let until = action == .snoozed ? now.addingTimeInterval(Double(MeetingAttentionPreferences.load(from: defaults).snoozeMinutes)*60) : nil
            try meetingStore.set(action, for: meeting.id, at: now, snoozedUntil: until)
            reloadMeetingChoices(); notice = "Local meeting choice saved. The invitation was not changed."
        } catch { meetingActionError = error.localizedDescription }
    }
    func resetMeetingChoice(_ expected: MeetingActionRecord) {
        do { try meetingStore.clear(expected); reloadMeetingChoices(); notice = "Local choice reset. Eligible late prompts can appear again." }
        catch { meetingActionError = error.localizedDescription }
    }
    var todayTasks: [DailyTask] {
        tasks.filter { $0.state == .open && Calendar.current.startOfDay(for: $0.scheduledFor) <= Calendar.current.startOfDay(for: .now) }
            .sorted { ($0.priority ?? .normal) == ($1.priority ?? .normal) ? $0.createdAt < $1.createdAt : ($0.priority ?? .normal) > ($1.priority ?? .normal) }
    }
    var completedToday: [DailyTask] {
        tasks.filter { $0.state == .completed && $0.completedAt.map { Calendar.current.isDateInToday($0) } == true }
    }
    var upcomingTasks: [DailyTask] {
        tasks.filter { $0.state == .open && Calendar.current.startOfDay(for: $0.scheduledFor) > Calendar.current.startOfDay(for: .now) }.sorted { $0.scheduledFor < $1.scheduledFor }
    }
    var historicalTasks: [DailyTask] {
        tasks.filter { $0.state == .dismissed || ($0.state == .completed && $0.completedAt.map { !Calendar.current.isDateInToday($0) } != false) }.sorted { $0.createdAt > $1.createdAt }
    }
    func decision(_ entry: AttentionEntry) -> WorkflowDecision { workflow.decisions[entry.id] ?? .init() }
    func progress(_ entry: NativeReviewEntry) -> ReviewProgress { workflow.reviews[entry.id] ?? .init() }
    func relatedTask(_ entry: AttentionEntry) -> DailyTask? {
        var evidence = TaskSuggestionEvidence(id: entry.id, version: entry.version, suggestion: entry.suggestion, signal: entry.signal, reason: entry.reason, coverage: entry.coverage, fresh: entry.sourceFresh)
        evidence.legacyKeys = entry.legacyTaskKeys
        evidence.reference = reviews.first(where: { $0.id == entry.id })?.reference
        return tasks.first { SmartTaskSuggestionPolicy.isTracked(evidence, tasks: [$0]) }
    }
    func perform(_ change: () throws -> Void) {
        do { try change(); error = nil; reloadLocal() } catch { self.error = error.localizedDescription }
    }
    func saveTask(title: String, detail: String, date: Date, priority: DailyTaskPriority, editing: DailyTask?, projectID: UUID? = nil) {
        guard capturePresented else { return }
        perform {
            if let editing {
                try taskStore.edit(editing.id, title: title, detail: detail, priority: priority, scheduledFor: date)
            } else {
                undoTask = try taskStore.add(title: title, detail: detail, priority: priority, on: date)
            }
        }
        if error == nil {
            if let saved = editing ?? undoTask { linkProject(projectID, to: Self.taskKey(saved.id)) }
            capturePresented = false; editingTask = nil; captureProjectID = nil; notice = editing == nil ? "Task captured on this Mac." : "Task saved."
        }
    }
    func changeTask(_ task: DailyTask, operation: String) {
        perform {
            switch operation {
            case "complete": try taskStore.complete(task.id)
            case "reopen": try taskStore.reopen(task.id)
            case "defer": try taskStore.deferUntilTomorrow(task.id)
            case "dismiss": try taskStore.dismiss(task.id)
            default: break
            }
            if operation == "complete" || operation == "reopen" {
                for review in reviews {
                    for (index, step) in ReviewProgress.steps.enumerated() where task.sourceKey == "review-next:"+review.id+":"+step {
                        try workflowStore.changeReview(id: review.id, action: operation == "complete" ? "Completed linked Today step: "+step : "Reopened linked Today step: "+step) {
                            if operation == "complete" { $0.completedSteps.insert(index) } else { $0.completedSteps.remove(index) }
                        }
                    }
                }
            }
        }
    }
    func undoCapture() {
        guard let task = undoTask else { return }
        perform {
            try taskStore.undoInsertion(task)
            let contextID = Self.taskKey(task.id)
            let value = context(contextID)
            if organization.contexts[contextID] != nil && value.resumeNote.isEmpty && value.waiting == nil && value.reply == nil && value.history.count <= 1 {
                _ = try organizationStore.change { $0.contexts.removeValue(forKey: contextID) }
                organizationUndo = nil
                organizationUndoHistory = []
            }
            if let entry = attention.first(where: { $0.suggestion.sourceKey == task.sourceKey }) {
                try workflowStore.changeDecision(id: entry.id, action: "Undid linked task capture") { _ in }
            }
        }
        if error == nil { undoTask = nil; notice = "Capture undone."; if !isFixture { MeetingAssistant.shared.didUndo(task) } }
    }
    func addToToday(_ entry: AttentionEntry) {
        if let task = relatedTask(entry) {
            notice = "Already tracked: "+task.title+". Existing completion and dates were kept."
            page = .overview
            return
        }
        perform {
            let source = entry.suggestion
            let suggestion = LocalTaskSuggestion(title: source.title, detail: source.detail, sourceLabel: source.sourceLabel, sourceKey: source.sourceKey, evidenceURL: source.evidenceURL, priority: decision(entry).priority ?? source.priority, sourceFreshness: source.sourceFreshness, signalAt: source.signalAt, explicitCategory: source.explicitCategory)
            let result = try taskStore.addSuggestion(suggestion)
            if result.inserted { undoTask = result.task }
            if result.inserted, let projectID = context(Self.sourceKey(entry.id)).projectID { inheritProject(projectID, task: result.task) }
            try workflowStore.changeDecision(id: entry.id, action: "Added a linked next action to Today") { _ in }
        }
        if error == nil { notice = "Linked next action added to Today."; page = .overview }
    }
    func openAttention(_ entry: AttentionEntry) {
        guard let message = entry.slackMessage else { if let url = entry.suggestion.evidenceURL { open(url) }; return }
        openingSourceID = entry.id
        Task {
            defer { openingSourceID = nil }
            do { open(try await SlackConnector.messagePermalink(channel: message.channel, timestamp: message.timestamp)) }
            catch { self.error = error.localizedDescription }
        }
    }
    func openTask(_ task: DailyTask) {
        if let entry = attention.first(where: { $0.suggestion.sourceKey == task.sourceKey || $0.legacyTaskKeys.contains(task.sourceKey ?? "") }), entry.slackMessage != nil { openAttention(entry) }
        else if let url = task.evidenceURL { open(url) }
    }
    func decide(_ entry: AttentionEntry, action: String) {
        perform {
            try workflowStore.changeDecision(id: entry.id, action: action) { value in
                if action == "Handled locally" { value.handledVersion = entry.version }
                if action == "Snoozed for one hour" { value.snoozedVersion = entry.version; value.snoozedUntil = .now.addingTimeInterval(3600) }
                if action == "Reopened locally" { value.handledVersion = nil; value.snoozedUntil = nil }
            }
        }
    }
    func setPriority(_ entry: AttentionEntry, _ priority: DailyTaskPriority) {
        perform { try workflowStore.changeDecision(id: entry.id, action: "Urgency changed by you") { $0.priority = priority } }
    }
    func changeReview(_ entry: NativeReviewEntry, action: String, _ change: (inout ReviewProgress) -> Void) {
        perform { try workflowStore.changeReview(id: entry.id, action: action, change: change) }
    }
    @discardableResult
    func saveDraft(_ entry: NativeReviewEntry, text: String, expectedDraft: String, expectedGeneration: UUID) -> Bool {
        guard expectedGeneration == localWorkGeneration else { return false }
        guard text != expectedDraft else { retainedReviewDrafts.removeValue(forKey: entry.id); return true }
        retainedReviewDrafts[entry.id] = (expectedDraft, text)
        do {
            try workflowStore.changeReview(id: entry.id, action: "Saved an unsent local draft", expectedDraft: expectedDraft) { $0.draft = text }
            retainedReviewDrafts.removeValue(forKey: entry.id); error = nil; reloadLocal(); onWorkbenchChanged()
            return true
        } catch { self.error = error.localizedDescription; reloadLocal(); return false }
    }
    func addReviewStep(_ entry: NativeReviewEntry) {
        let next = ReviewProgress.steps.indices.first { !progress(entry).completedSteps.contains($0) }
        let step = next.map { ReviewProgress.steps[$0] } ?? "Verify follow-up"
        let key = "review-next:"+entry.id+":"+step
        let suggestion = LocalTaskSuggestion(title: step+": "+entry.title, detail: entry.reference+" · one step of the MR workflow", sourceLabel: entry.provider, sourceKey: key, evidenceURL: entry.url, priority: .normal)
        perform { let result = try taskStore.addSuggestion(suggestion); if result.inserted { undoTask = result.task } }
        if let task = undoTask, task.sourceKey == key, let projectID = context(Self.sourceKey(entry.id)).projectID { inheritProject(projectID, task: task) }
        if error == nil { notice = "MR next step is tracked in Today."; page = .overview }
    }

    func addMeetingPreparationTask(_ meeting: MeetingSummary) {
        let key = Self.meetingKey(meeting)
        let suggestion = LocalTaskSuggestion(title: "Prepare: "+meeting.title, detail: context(key).resumeNote, sourceLabel: "Meeting preparation", sourceKey: "prep:"+key, evidenceURL: meeting.joinURL, priority: .normal)
        perform {
            let result = try taskStore.addSuggestion(suggestion)
            if result.inserted { undoTask = result.task; if let projectID = context(key).projectID { inheritProject(projectID, task: result.task) } }
        }
        if error == nil { notice = "Meeting preparation is tracked in Today." }
    }
}

extension NativeWorkflowModel {
    func saveReviewedMeetingNote(_ note: SavedMeetingNote, expected: SavedMeetingNote?) {
        do { meetingNotesUndo = try notesStore.save(note, expected: expected); reloadLocal(); onWorkbenchChanged(); notice = "Reviewed meeting notes saved on this Mac." }
        catch { meetingNotesError = error.localizedDescription }
    }
    func undoReviewedMeetingNote() {
        guard let undo = meetingNotesUndo else { return }
        do { try notesStore.undo(undo); meetingNotesUndo = nil; reloadLocal(); onWorkbenchChanged(); notice = "Saved notes change undone." }
        catch { meetingNotesError = error.localizedDescription }
    }
}

extension NativeWorkflowModel {
    func suggestionDecision(_ item: TaskSuggestionEvidence) -> WorkflowDecision { workflow.decisions["suggestion:"+item.id] ?? .init() }
    func suggestionItemID(_ item: TaskSuggestionEvidence) -> String {
        if item.signal == .followUp { return String(item.id.dropFirst("followup:".count)) }
        if item.signal == .pipeline && !attention.contains(where: { $0.id == item.id }) { return Self.sourceKey(String(item.id.dropFirst("pipeline:".count))) }
        return Self.sourceKey(item.id)
    }
    var suggestionInputs: [TaskSuggestionEvidence] {
        var inputs = attention.map { item in
            let priority = decision(item).priority ?? item.suggestion.priority
            let source = item.suggestion
            let adjusted = LocalTaskSuggestion(title: source.title, detail: source.detail, sourceLabel: source.sourceLabel, sourceKey: source.sourceKey, evidenceURL: source.evidenceURL, priority: priority, sourceFreshness: source.sourceFreshness, signalAt: source.signalAt, explicitCategory: source.explicitCategory)
            let reason = item.reason+(decision(item).priority == nil ? "" : " You set its local urgency to "+(priority.displayLabel ?? "Normal")+".")
            var value = TaskSuggestionEvidence(id: item.id, version: item.version, suggestion: adjusted, signal: item.signal, reason: reason, coverage: item.coverage, fresh: item.sourceFresh)
            value.legacyKeys = item.legacyTaskKeys
            value.reference = reviews.first(where: { $0.id == item.id })?.reference
            let state = context(Self.sourceKey(item.id))
            value.explicitReply = state.replyNeedsReview(version: item.version)
            value.suppressed = decision(item).isHandled(version: item.version) || decision(item).isSnoozed(version: item.version) || state.waiting != nil || ((state.reply == .done || state.reply == .waiting) && state.replyVersion == item.version)
            return value
        }
        for review in reviews where !attention.contains(where: { $0.id == "pipeline:"+review.id }) && review.authored && ["failed", "failure", "canceled", "cancelled"].contains(review.pipelineStatus ?? "") {
            let suggestion = LocalTaskSuggestion(title: "Inspect failed pipeline: "+review.title, detail: review.reference+" · provider reports "+(review.pipelineStatus ?? "unknown"), sourceLabel: review.provider, sourceKey: "pipeline:"+review.id+":"+review.version, evidenceURL: review.url, priority: .high, signalAt: review.updatedAt, explicitCategory: .buildPipeline)
            var value = TaskSuggestionEvidence(id: "pipeline:"+review.id, version: review.version+"|"+(review.pipelineStatus ?? ""), suggestion: suggestion, signal: .pipeline, reason: "A failed/canceled check was returned for your authored change. Inspect the failure before deciding what to fix.", coverage: review.coverage, fresh: review.sourceFresh)
            value.suppressed = context(Self.sourceKey(review.id)).waiting != nil
            value.reference = review.reference
            inputs.append(value)
        }
        for item in waitingItems {
            guard let waiting = context(item.id).waiting, FollowUpPolicy.due(waiting.followUpAt) else { continue }
            let commitment = FollowUpCommitment(itemID: item.id, date: waiting.followUpAt, reason: waiting.reason)
            let url = tasks.first(where: { $0.id == item.taskID })?.evidenceURL ?? reviews.first(where: { $0.id == item.sourceID })?.url ?? attention.first(where: { $0.id == item.sourceID })?.suggestion.evidenceURL
            let suggestion = LocalTaskSuggestion(title: "Follow up: "+item.title, detail: waiting.reason+" · follow-up date "+waiting.followUpAt.formatted(date: .abbreviated, time: .omitted), sourceLabel: "Follow-up", sourceKey: "followup:"+commitment.version, evidenceURL: url, priority: .high, signalAt: waiting.followUpAt)
            inputs.append(TaskSuggestionEvidence(id: "followup:"+item.id, version: commitment.version, suggestion: suggestion, signal: .followUp, reason: "You set this follow-up date. It is due today or earlier.", coverage: item.status == "Source unavailable" ? "Saved local commitment · source not loaded; verify its current state." : "Your saved local commitment; provider completion is not inferred.", fresh: true))
        }
        return inputs.map { item in
            var value = item
            let itemID = suggestionItemID(item), state = context(itemID)
            value.projectID = state.projectID; value.projectName = project(state.projectID)?.name
            value.focused = organization.focus?.itemID == itemID
            let choice = suggestionDecision(item)
            value.suppressed = value.suppressed || state.waiting != nil || choice.isHandled(version: item.version) || choice.isSnoozed(version: item.version)
            return value
        }
    }
    var unverifiedSlackSuggestionCount: Int { suggestionInputs.filter { $0.suggestion.sourceLabel.lowercased().hasPrefix("slack") && !$0.suppressed }.count }
    var taskSuggestions: [TaskSuggestionEvidence] {
        // Inbox keeps source updates. New personal Slack tasks use the checked
        // discovery flow; a generic mention/keyword suggestion cannot bypass it.
        SmartTaskSuggestionPolicy.ordered(suggestionInputs.filter { !$0.suggestion.sourceLabel.lowercased().hasPrefix("slack") }, tasks: tasks)
    }
    func acceptSuggestion(_ item: TaskSuggestionEvidence) {
        // Revalidate against the current snapshot when the user acts.
        guard let current = taskSuggestions.first(where: { $0.id == item.id && $0.version == item.version }) else { notice = "This suggestion changed or is already tracked. Review the current list."; return }
        perform {
            let result = try taskStore.addSuggestion(current.suggestion)
            if result.inserted {
                undoTask = result.task
                if let projectID = current.projectID { inheritProject(projectID, task: result.task) }
            }
        }
        if error == nil { notice = "Added to Today. Nothing was changed at the source." }
    }
    func decideSuggestion(_ item: TaskSuggestionEvidence, later: Bool) {
        perform { suggestionUndo = try workflowStore.changeDecisionWithUndo(id: "suggestion:"+item.id, action: later ? "Suggestion deferred for one hour" : "Suggestion dismissed for this source version") { value in
            if later { value.snoozedVersion = item.version; value.snoozedUntil = .now.addingTimeInterval(3600) }
            else { value.handledVersion = item.version }
        } }
    }
    func restoreSuggestion(_ item: TaskSuggestionEvidence) {
        perform { suggestionUndo = try workflowStore.changeDecisionWithUndo(id: "suggestion:"+item.id, action: "Restored suggestion") { $0.handledVersion = nil; $0.snoozedVersion = nil; $0.snoozedUntil = nil } }
    }
    func undoSuggestionChoice() {
        guard let undo = suggestionUndo else { return }
        perform { try workflowStore.undoDecision(undo) }
        if error == nil { suggestionUndo = nil; notice = "Suggestion decision undone." }
    }
    func openSuggestion(_ item: TaskSuggestionEvidence) {
        if let entry = attention.first(where: { $0.id == item.id || Self.sourceKey($0.id) == suggestionItemID(item) }) { openAttention(entry) }
        else if let url = item.suggestion.evidenceURL { open(url) }
    }
    var followUpCommitments: [FollowUpCommitment] {
        waitingItems.compactMap { item in context(item.id).waiting.map { FollowUpCommitment(itemID: item.id, date: $0.followUpAt, reason: $0.reason) } }.filter { !FollowUpPolicy.isHandled($0, tasks: tasks) }
    }
    func revealFollowUp(version: String) {
        guard let commitment = followUpCommitments.first(where: { $0.version == version }), let item = workItems.first(where: { $0.id == commitment.itemID }) else { notice = "This follow-up is no longer active."; return }
        page = .projects; organizingItem = item
    }
}
