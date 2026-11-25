import AppKit
import SwiftUI
import WorkHubCore

// Select the property-wrapper API explicitly. The installed CLT SDK also exports
// a State macro whose compiler plugin is not bundled with Command Line Tools.
private typealias ViewState<Value> = SwiftUI.State<Value>

struct NativeWorkflowShell: View {
    @ObservedObject var model: NativeWorkflowModel
    let legacyView: NSView
    @ViewState private var visibility: NavigationSplitViewVisibility = .all
    @ViewState private var coveragePresented = false
    private let pages = HubPage.navigationOrder

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            List(selection: $model.page) {
                Section("Work") {
                    ForEach(Array(pages.prefix(6)), id: \.self) { page in Label(page.title, systemImage: page.symbol).tag(page) }
                }
                Section("Reference") {
                    ForEach(Array(pages.suffix(3)), id: \.self) { page in Label(page.title, systemImage: page.symbol).tag(page) }
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("Work Hub")
            .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 270)
        } detail: {
            VStack(spacing: 0) {
                if let error = model.error ?? model.workflowError ?? model.organizationError ?? model.meetingNotesError {
                    HStack { Label(error, systemImage: "exclamationmark.triangle"); Spacer(); Button("Dismiss") { model.error = nil; model.workflowError = nil; model.organizationError = nil; model.meetingNotesError = nil } }
                        .foregroundStyle(.red).padding(12).background(.background)
                }
                if let prompt = model.dailyCheckIn {
                    HStack(spacing:12) {
                        VStack(alignment:.leading,spacing:4) {
                            Text(prompt.title).font(.headline)
                            Text(prompt.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                        Button(prompt.actionTitle) { model.resolveDailyCheckIn(prompt.id,perform:true) }
                        Button("Not now") { model.resolveDailyCheckIn(prompt.id,perform:false) }
                    }.padding(.horizontal,20).padding(.vertical,12).background(.bar)
                    Divider()
                }
                Group {
                    switch model.page ?? .overview {
                    case .overview: NativeTodayView(model: model)
                    case .inbox: NativeInboxView(model: model)
                    case .reviews: NativeReviewsView(model: model)
                    case .projects: NativeProjectsView(model: model)
                    case .calendar: NativeCalendarView(model: model)
                    case .aiUsage: NativeAIUsageView(model: model)
                    case .connections:
                        if model.settingsWindowPresented { NativeSettingsAlreadyOpenView(model: model) }
                        else { NativeSettingsView(model: model) }
                    case .onCall: NativeOnCallView(model: model)
                    case .workstation: NativeWorkstationView(model: model)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(spacing: 12) {
                    if model.isRefreshing { ProgressView().controlSize(.small) }
                    Text(model.notice ?? model.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: 4)
                    if model.undoTask != nil { Button("Undo capture", action: model.undoCapture).font(.caption) }
                    if model.organizationUndo != nil { Button("Undo organization", action: model.undoOrganization).font(.caption) }
                }.padding(.horizontal, 20).padding(.vertical, 8).background(.bar)
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .navigationTitle((model.page ?? .overview).title)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { coveragePresented.toggle() } label: { Label("Source coverage", systemImage: "checkmark.shield") }
                        .popover(isPresented: $coveragePresented) { coverage }
                    Button(action: model.refresh) { Label("Refresh", systemImage: "arrow.clockwise") }.disabled(model.isRefreshing)
                    Button { model.editingTask = nil; model.captureProjectID = nil; model.capturePresented = true } label: { Label("Add task", systemImage: "plus") }
                    Button(action: model.ask) { Label("Ask Work Hub", systemImage: "sparkles") }
                    Menu {
                        Button("Speak a task…") { model.presentVoice(purpose: .task) }
                        Button("Meeting notes…") { model.presentVoice(purpose: .meeting) }
                    } label: { Label("Voice and meeting notes", systemImage: "mic") }
                }
            }
        }
        .id(model.localWorkGeneration)
        .modifier(NativeSettingsSheetHost(model: model, legacyView: legacyView, settingsOwner: false))
        .onChange(of: model.page) { _, page in if let page { model.navigate(page) } }
        .sheet(item:$model.localReviewSession) { NativeLocalCodeReview(session:$0) }
        .sheet(item:$model.localAgentSession) { NativeLocalAgentPlan(session:$0) }
        .sheet(item: $model.emailDraftEditor) { NativeEmailDraftEditor(model: model, session: $0) }
        .sheet(item: $model.aiDraftReview) { NativeAITaskReviewView(model: model, session: $0) }
        .sheet(isPresented: $model.capturePresented, onDismiss: { model.emailCaptureSource = nil; model.slackCaptureSource = nil }) { NativeTaskCapture(model: model, existing: model.editingTask, emailSource: model.emailCaptureSource, slackSource: model.slackCaptureSource) }
        .sheet(isPresented: $model.projectEditorPresented) { NativeProjectEditor(model: model, existing: model.editingProject) }
        .sheet(item: $model.projectOrganizationReview) { NativeProjectOrganizationReviewView(model: model, review: $0) }
        .sheet(item: $model.organizingItem) { NativeWorkContextEditor(model: model, item: $0) }
        .sheet(isPresented: $model.dailyUpdatePresented) { NativeDailyUpdateView(model: model) }
        .sheet(item: $model.preparationMeeting) { NativeMeetingPreparationView(model: model, meeting: $0) }
        .sheet(isPresented: $model.suggestionsPresented) { NativeTaskSuggestionsView(model: model) }
        .sheet(isPresented: $model.meetingNotesPresented, onDismiss: {
            if let id = model.pendingMeetingNoteTaskID {
                model.pendingMeetingNoteTaskID = nil
                if let task = model.tasks.first(where: { $0.id == id }) { model.editingTask = task; model.capturePresented = true }
                else { model.notice = "That accepted task is no longer in the local task store." }
            }
        }) { NativeSavedMeetingNotesView(model: model) }
        .task {
            model.followUpNotifications.configure()
            model.followUpNotifications.reconcile(model.followUpCommitments)
            model.followUpNotifications.openFollowUp = { model.revealFollowUp(version: $0) }
            if !model.isFixture { SavedAccessModel.shared.refreshSources = model.refresh }
        }
        .onChange(of: model.organization) { _, _ in model.followUpNotifications.reconcile(model.followUpCommitments); model.sourceAlertReconcile() }
        .onChange(of: model.workflow) { _, _ in model.sourceAlertReconcile() }
        .onChange(of: model.tasks) { _, _ in model.followUpNotifications.reconcile(model.followUpCommitments); model.sourceAlertReconcile() }
    }
    private var coverage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sources and coverage").font(.headline)
            Text("A successful check covers only its selected scope. Record age and missing context remain visible.").font(.caption).foregroundStyle(.secondary)
            ForEach(model.sources) { source in
                VStack(alignment: .leading, spacing: 3) { Text(source.name).fontWeight(.medium); Text(source.detail).font(.caption).foregroundStyle(.secondary) }
            }
            Button("Open Connections") { coveragePresented = false; model.page = .connections }
        }.padding(20).frame(width: 370)
    }
}

struct LegacyHubView: NSViewRepresentable {
    let content: NSView
    func makeNSView(context: Context) -> NSView { content }
    func updateNSView(_ view: NSView, context: Context) {}
}

struct NativeTodayView: View {
    @ObservedObject var model: NativeWorkflowModel
    private var remaining: [DailyTask] { model.todayTasks.filter { $0.id != model.nextCommitment?.id } }
    private var groups: [(id: String, title: String, tasks: [DailyTask])] {
        var result = model.organization.projects.compactMap { project -> (id: String, title: String, tasks: [DailyTask])? in
            let tasks = remaining.filter { model.context(NativeWorkflowModel.taskKey($0.id)).projectID == project.id }
            return tasks.isEmpty ? nil : (project.id.uuidString, project.name, tasks)
        }
        let unassigned = remaining.filter { model.context(NativeWorkflowModel.taskKey($0.id)).projectID == nil }
        if !unassigned.isEmpty { result.append(("unassigned", model.activeProjects.isEmpty ? "More for today" : "Not yet organized", unassigned)) }
        return result
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Today").font(.largeTitle).fontWeight(.bold)
                        Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide))+" · \(model.todayTasks.count) open commitments").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Ask Work Hub", systemImage: "bubble.left.and.text.bubble.right", action: model.ask)
                    Menu { dayActions } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Day actions")
                }
                if let focus = model.focusedItem, focus.taskID == nil {
                    HStack { Label("Resume: "+focus.title, systemImage: "bookmark"); Spacer(); Button("Resume") { model.reveal(focus) } }.font(.callout)
                }
                if !model.isFixture && CredentialBrokerClient.isInstalled && CredentialBrokerClient.savedCount == 0 {
                    HStack { Label("Finish the one-time move for saved access", systemImage: "key.horizontal"); Spacer(); Button("Saved access…") { model.showSavedAccess() } }.font(.callout)
                }
                if let task = model.nextCommitment {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("Up next", systemImage: "scope").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if let project = model.project(model.context(NativeWorkflowModel.taskKey(task.id)).projectID) { Label(project.name, systemImage: "folder").font(.caption).foregroundStyle(project.tint) }
                        }
                        Text(task.title).font(.title3).fontWeight(.semibold).textSelection(.enabled)
                        if !task.detail.isEmpty { DisclosureGroup("Details") { Text(task.detail).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) } }
                        HStack {
                            Button("Complete task") { model.changeTask(task, operation: "complete") }.buttonStyle(.borderedProminent)
                            if task.evidenceURL != nil { Button("Open source") { model.openTask(task) } }
                            Spacer()
                            Button("Context") { model.organizingItem = model.workItems.first { $0.taskID == task.id } }
                            Button("Edit") { model.editingTask = task; model.capturePresented = true }
                        }
                    }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                } else if model.todayTasks.isEmpty {
                    ContentUnavailableView("A clear day", systemImage: "checkmark.circle", description: Text("Add a commitment or review incoming work when you are ready."))
                    Button("Add task") { model.capturePresented = true }
                }
                ForEach(groups, id: \.id) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(group.title).font(.headline)
                        ForEach(group.tasks) { taskRow($0) }
                    }
                }
                if !model.activeProjects.isEmpty { projectOverview }
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "tray").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Incoming work").font(.headline)
                        Text("\(model.replyCount) possible replies · \(model.taskSuggestions.count) suggestions to review").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open Inbox") { model.page = .inbox }
                }
                if !model.dueWaitingItems.isEmpty {
                    Button("Review \(model.dueWaitingItems.count) due follow-ups") { model.page = .projects }.foregroundStyle(.orange)
                }
                meetings
                if !model.completedToday.isEmpty { DisclosureGroup("Completed today · "+String(model.completedToday.count)) { ForEach(model.completedToday) { taskRow($0) } } }
                if !model.upcomingTasks.isEmpty { DisclosureGroup("Upcoming and deferred · "+String(model.upcomingTasks.count)) { ForEach(model.upcomingTasks) { taskRow($0) } } }
                if !model.historicalTasks.isEmpty { DisclosureGroup("Local history · "+String(model.historicalTasks.count)) { ForEach(model.historicalTasks) { taskRow($0) } } }
            }.padding(24).frame(maxWidth: 960, alignment: .leading).frame(maxWidth: .infinity)
        }
    }
    @ViewBuilder private var dayActions: some View {
        Button("Review suggestions…") { model.suggestionsPresented = true }
        Button("Find tasks from Slack…", action: model.findSlackTasks)
        Button("Review project links…") { model.reviewProjectOrganization() }
        Button("Review morning plan", action: model.draftPlan)
        Button("Review day", action: model.recap)
        Button("Daily update…") { model.dailyUpdatePresented = true }
        Button("Follow-up notifications…") { model.showFollowUpSettings() }
        Button("Saved notes…") { model.reloadLocal(); model.meetingNotesPresented = true }
        if !model.emailDrafts.isEmpty { Button("Unsent email drafts") { model.inboxMode = "Drafts"; model.page = .inbox } }
    }
    private var projectOverview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Projects").font(.headline); Spacer(); Button("Organize…") { model.reviewProjectOrganization() } }
            ForEach(model.activeProjects) { project in
                let count = model.workItems.filter { $0.active && model.context($0.id).projectID == project.id }.count
                let suggested = model.projectSuggestions(for: project).count
                Button { model.selectedProjectID = project.id; model.page = .projects } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "folder.fill").foregroundStyle(project.tint)
                        Text(project.name).fontWeight(.medium)
                        Spacer()
                        Text("\(count) linked"+(suggested > 0 ? " · \(suggested) suggested" : "")).font(.caption).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 6).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
    private var meetings: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Meetings ahead").font(.headline); Spacer(); Button("Open Calendar") { model.page = .calendar } }
            if model.meetings.isEmpty { Text("No meetings loaded. Calendar coverage is available in the toolbar.").font(.callout).foregroundStyle(.secondary) }
            ForEach(Array(model.meetings.filter { !$0.isAllDay && $0.endsAt > .now }.prefix(3))) { meeting in
                HStack(alignment: .top, spacing: 12) {
                    Text(meeting.startsAt, style: .time).font(.callout).monospacedDigit().frame(width: 72, alignment: .leading)
                    Text(meeting.title).font(.callout).lineLimit(2)
                    Spacer(minLength: 4)
                    if meeting.joinURL != nil { Button("Join") { model.joinMeeting(meeting) } }
                    Menu("More") {
                        Button("Prepare") { model.preparationMeeting = meeting }
                        Button("Meeting notes…") { model.presentVoice(purpose: .meeting, title: meeting.title, meetingID: meeting.id+":"+String(meeting.startsAt.timeIntervalSince1970)) }
                    }.fixedSize()
                }.padding(.vertical, 6)
            }
        }
    }
    private func taskRow(_ task: DailyTask) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button { model.changeTask(task, operation: task.state == .open ? "complete" : "reopen") } label: {
                Image(systemName: task.state == .completed ? "checkmark.circle.fill" : "circle").font(.title3)
            }.buttonStyle(.plain).accessibilityLabel(task.state != .open ? "Reopen "+task.title : "Complete "+task.title)
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title).strikethrough(task.state == .completed).textSelection(.enabled)
                Text([task.sourceLabel ?? "Local task", task.scheduledFor.formatted(date: .abbreviated, time: .omitted), task.priority?.displayLabel].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                NativeTaskProvenanceView(model: model, task: task).font(.caption)
                if task.state == .open, task.origin == .aiCLI, SlackTaskDiscovery.isVagueTask(task.title) {
                    Text("Needs a source-based breakdown, rather than another broad to-do.").font(.caption).foregroundStyle(.secondary)
                    Button("Find concrete tasks from Slack…", action: model.findSlackTasks).font(.caption)
                }
                if let plan = model.context(NativeWorkflowModel.taskKey(task.id)).plan {
                    if !plan.steps.isEmpty { Label("\(plan.completedSteps)/\(plan.steps.count) work steps complete locally", systemImage: "checklist").font(.caption).foregroundStyle(.secondary) }
                    let unresolved = WorkPlanGraph.unresolved(plan, tasks: model.tasks)
                    if !unresolved.isEmpty { Label("Depends on \(unresolved.count) unfinished or unavailable local task(s)", systemImage: "arrow.triangle.branch").font(.caption).foregroundStyle(.secondary) }
                }
                if let project = model.project(model.context(NativeWorkflowModel.taskKey(task.id)).projectID) { Label(project.name, systemImage: "folder").font(.caption).foregroundStyle(project.tint) }
                if let waiting = model.context(NativeWorkflowModel.taskKey(task.id)).waiting { Label("Waiting: "+waiting.reason+" · follow up "+waiting.followUpAt.formatted(date: .abbreviated, time: .omitted), systemImage: "clock").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 4)
            Menu {
                Button("Edit") { model.editingTask = task; model.capturePresented = true }
                Button("Context & follow-up…") { model.organizingItem = model.workItems.first { $0.taskID == task.id } }
                Button("Make current focus") { if let item = model.workItems.first(where: { $0.taskID == task.id }) { model.focus(item) } }
                if task.state != .open { Button("Reopen locally") { model.changeTask(task, operation: "reopen") } }
                Button("Defer to tomorrow") { model.changeTask(task, operation: "defer") }
                if task.evidenceURL != nil { Button("Open source") { model.openTask(task) } }
                Button("Dismiss locally") { model.changeTask(task, operation: "dismiss") }
            } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).frame(width: 24).accessibilityLabel("Actions for "+task.title)
        }.padding(.vertical, 9).overlay(alignment: .bottom) { Divider() }
    }
}

struct NativeInboxView: View {
    @ObservedObject var model: NativeWorkflowModel
    @ViewState private var selection: String?
    @ViewState private var query = ""
    @FocusState private var searchFocused: Bool
    private var entries: [AttentionEntry] {
        model.attention.filter { entry in
            let decision = model.decision(entry)
            let matches = query.isEmpty || (entry.suggestion.title+" "+entry.suggestion.sourceLabel).localizedCaseInsensitiveContains(query)
            switch model.inboxMode {
            case "Handled": return matches && decision.isHandled(version: entry.version)
            case "Snoozed": return matches && decision.isSnoozed(version: entry.version)
            case "All updates": return matches
            case "Replies": return matches && model.replyReason(entry) != nil && !decision.isHandled(version: entry.version) && !decision.isSnoozed(version: entry.version)
            default: return matches && (decision.priority ?? entry.suggestion.priority) >= .high && !decision.isHandled(version: entry.version) && !decision.isSnoozed(version: entry.version)
            }
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack { inboxFilters; Spacer(minLength: 0); inboxSearch }
                VStack(alignment: .leading, spacing: 10) { inboxFilters; inboxSearch }
            }.padding(16)
            if model.inboxMode == "Drafts" { NativeEmailDraftList(model: model, query: query) }
            else { GeometryReader { geometry in
                let selected = entries.first { $0.id == selection }
                HStack(spacing: 0) {
                    if geometry.size.width > 820 || selected == nil {
                        List(selection: $selection) {
                            ForEach(entries) { entry in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(entry.suggestion.title).fontWeight(.medium).lineLimit(3)
                                    Text(entry.suggestion.sourceLabel+" · "+priorityLabel(model.decision(entry).priority ?? entry.suggestion.priority)+(entry.suggestion.signalAt.map { " · "+$0.formatted(date: .abbreviated, time: .omitted) } ?? "")).font(.caption).foregroundStyle(.secondary)
                                    if !entry.sourceFresh { Label("Cached update · refresh before relying on it", systemImage: "clock.arrow.circlepath").font(.caption).foregroundStyle(.orange) }
                                    Text(model.inboxMode == "Replies" ? (model.replyReason(entry) ?? entry.reason) : entry.reason).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }.padding(.vertical, 7).tag(entry.id)
                            }
                            if entries.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(model.isRefreshing ? "Loading connected updates… Your saved tasks and drafts remain available." : "No matching loaded updates. Check source coverage for unavailable or partial reads.").foregroundStyle(.secondary)
                                    if !model.isRefreshing { Button("Review source connections") { model.settingsSection = .connections; model.page = .connections } }
                                }.padding(.vertical, 16)
                            }
                        }.listStyle(.inset).frame(maxWidth: geometry.size.width > 820 ? 320 : .infinity)
                    }
                    if geometry.size.width > 820 { Divider() }
                    if let selected { detail(selected, narrow: geometry.size.width <= 820) }
                    else if geometry.size.width > 820 { ContentUnavailableView("Choose an update", systemImage: "inbox", description: Text("See its reason, coverage, source and local decisions.")) }
                }
                .onAppear { if geometry.size.width > 820 && selection == nil { selection = entries.first?.id } }
                .onChange(of: geometry.size.width) { _, width in if width > 820 && selection == nil { selection = entries.first?.id } }
                .onChange(of: entries.map(\.id)) { _, ids in if geometry.size.width > 820 && (selection == nil || !ids.contains(selection ?? "")) { selection = ids.first } }
            }
            }
        }.onReceive(NotificationCenter.default.publisher(for: NativeWorkflowModel.focusSearch)) { _ in searchFocused = true }
            .onAppear { if let pending = model.pendingInboxID { selection = pending; model.pendingInboxID = nil } }
            .onChange(of: model.pendingInboxID) { _, pending in if let pending { selection = pending; model.pendingInboxID = nil } }
    }
    private var inboxFilters: some View { Picker("Inbox", selection: $model.inboxMode) { ForEach(["Needs you", "Replies", "Drafts", "All updates", "Snoozed", "Handled"], id: \.self) { Text($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize() }
    private var inboxSearch: some View { TextField(model.inboxMode == "Drafts" ? "Search local drafts" : "Search loaded updates", text: $query).textFieldStyle(.roundedBorder).focused($searchFocused).frame(maxWidth: 210) }
    private func detail(_ entry: AttentionEntry, narrow: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if narrow { Button("Back to updates", systemImage: "chevron.left") { selection = nil } }
                Text(entry.suggestion.sourceLabel).font(.caption).foregroundStyle(.secondary)
                Text(entry.suggestion.title).font(.title2).fontWeight(.semibold).textSelection(.enabled)
                Text(entry.suggestion.detail).textSelection(.enabled)
                GroupBox("Why this appeared") { Text(entry.reason).frame(maxWidth: .infinity, alignment: .leading) }
                Text(entry.coverage).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                GroupBox("Reply tracking") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(model.replyReason(entry) ?? "Only you can confirm whether this needs a reply.").font(.callout)
                        if let state = model.context(NativeWorkflowModel.sourceKey(entry.id)).reply { Text(state.title).font(.caption).foregroundStyle(.secondary) }
                        Menu("Record reply state") {
                            ForEach(ReplyTracking.allCases, id: \.rawValue) { state in Button(state.title) { model.setReply(entry, state) } }
                            Button("Stop tracking") { model.setReply(entry, nil) }
                        }
                        Text("Local tracking does not send a reply or mark the source read. New source activity can bring it back.").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                }
                Picker("Urgency", selection: Binding(get: { model.decision(entry).priority ?? entry.suggestion.priority }, set: { model.setPriority(entry, $0) })) {
                    Text("FYI").tag(DailyTaskPriority.routine); Text("Can wait").tag(DailyTaskPriority.normal); Text("Needs you today").tag(DailyTaskPriority.high); Text("Now · verify urgency").tag(DailyTaskPriority.urgent)
                }
                if let task = model.relatedTask(entry) { Label("Tracked: "+task.title+" · "+task.state.rawValue, systemImage: "link").font(.callout) }
                HStack {
                    Button(model.relatedTask(entry) == nil ? "Add next action to Today" : "Show Today") { model.addToToday(entry) }.buttonStyle(.borderedProminent)
                    if entry.suggestion.evidenceURL != nil { Button(model.openingSourceID == entry.id ? "Opening…" : "Open source") { model.openAttention(entry) }.disabled(model.openingSourceID != nil) }
                    Button("Context") { model.organizingItem = model.workItems.first { $0.id == NativeWorkflowModel.sourceKey(entry.id) } }
                }
                HStack {
                    Button("Handle locally") { model.decide(entry, action: "Handled locally"); selection = nil }
                    Button("Snooze 1 hour") { model.decide(entry, action: "Snoozed for one hour"); selection = nil }
                    if model.decision(entry).handledVersion != nil || model.decision(entry).snoozedUntil != nil { Button("Reopen locally") { model.decide(entry, action: "Reopened locally") } }
                }
                Divider()
                Text("Activity on this Mac").font(.headline)
                Text("Local handling and completion do not change the source. New source activity can resurface this item.").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(model.decision(entry).history.reversed().enumerated()), id: \.offset) { _, event in
                    Text(event.at.formatted(date: .abbreviated, time: .shortened)+" · "+event.action).font(.caption)
                }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func priorityLabel(_ value: DailyTaskPriority) -> String {
        switch value { case .routine: "FYI"; case .normal: "Can wait"; case .high: "Needs you today"; case .urgent: "Verify now" }
    }
}

struct NativeReviewsView: View {
    @ObservedObject var model: NativeWorkflowModel
    @ViewState private var authored = false
    @ViewState private var selection: String?
    @ViewState private var query = ""
    @FocusState private var searchFocused: Bool
    private var entries: [NativeReviewEntry] { model.reviews.filter { $0.authored == authored && (query.isEmpty || ($0.title+" "+$0.reference).localizedCaseInsensitiveContains(query)) } }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Role", selection: $authored) {
                    Text("Requested · "+String(model.reviews.filter { !$0.authored }.count)).tag(false)
                    Text("My MRs · "+String(model.reviews.filter { $0.authored }.count)).tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(minLength: 0)
                TextField("Search loaded MRs", text: $query).textFieldStyle(.roundedBorder).focused($searchFocused).frame(maxWidth: 200)
            }.padding(16)
            GeometryReader { geometry in
                let selected = entries.first { $0.id == selection }
                HStack(spacing: 0) {
                    if geometry.size.width > 820 || selected == nil {
                        List(selection: $selection) {
                            ForEach(entries) { item in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.title).fontWeight(.medium).lineLimit(3)
                                    Text(item.provider+" · "+item.reference).font(.caption).foregroundStyle(.secondary)
                                    Text(model.progress(item).stateTitle+" · "+String(model.progress(item).completedSteps.count)+"/5 steps").font(.caption)
                                    if !item.sourceFresh { Label("Cached review · refresh before relying on it", systemImage: "clock.arrow.circlepath").font(.caption).foregroundStyle(.orange) }
                                }.padding(.vertical, 7).tag(item.id)
                            }
                            if entries.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(model.isRefreshing ? "Loading connected reviews… Local progress and drafts are kept." : "No matching MRs loaded. A missing connection or failed read is shown in Source coverage.").foregroundStyle(.secondary)
                                    if !model.isRefreshing { Button("Review source connections") { model.settingsSection = .connections; model.page = .connections } }
                                }.padding(.vertical, 16)
                            }
                        }.listStyle(.inset).frame(maxWidth: geometry.size.width > 820 ? 320 : .infinity)
                    }
                    if geometry.size.width > 820 { Divider() }
                    if let selected { NativeReviewDetail(model: model, item: selected, back: geometry.size.width <= 820 ? { selection = nil } : nil).id(selected.id) }
                    else if geometry.size.width > 820 { ContentUnavailableView("Choose a merge request", systemImage: "arrow.triangle.pull", description: Text("Track the next step, findings and unsent drafts together.")) }
                }
                .onAppear { if geometry.size.width > 820 && selection == nil { selection = entries.first?.id } }
                .onChange(of: geometry.size.width) { _, width in if width > 820 && selection == nil { selection = entries.first?.id } }
                .onChange(of: entries.map(\.id)) { _, ids in if geometry.size.width > 820 && (selection == nil || !ids.contains(selection ?? "")) { selection = ids.first } }
                .onChange(of: authored) { _, _ in selection = geometry.size.width > 820 ? entries.first?.id : nil }
            }
        }.onReceive(NotificationCenter.default.publisher(for: NativeWorkflowModel.focusSearch)) { _ in searchFocused = true }
            .onAppear { selectPendingReview() }
            .onChange(of: model.pendingReviewID) { _, _ in selectPendingReview() }
    }
    private func selectPendingReview() {
        guard let id = model.pendingReviewID, let item = model.reviews.first(where: { $0.id == id }) else { return }
        authored = item.authored
        DispatchQueue.main.async { selection = id; model.pendingReviewID = nil }
    }
}

private struct NativeReviewDetail: View {
    @ObservedObject var model: NativeWorkflowModel
    let item: NativeReviewEntry
    let back: (() -> Void)?
    @ViewState private var draft = ""
    @ViewState private var savedDraft: String?
    @ViewState private var draftNotSaved = false
    @ViewState private var draftGeneration: UUID?
    @ViewState private var waitingReason = ""
    @ViewState private var saveTask: Task<Void, Never>?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let back { Button("Back to MRs", systemImage: "chevron.left", action: back) }
                Text(item.provider+" · "+item.reference).font(.caption).foregroundStyle(.secondary)
                Text(item.title).font(.title2).fontWeight(.semibold).textSelection(.enabled)
                HStack {
                    Button("Review code locally…") { model.openLocalCodeReview(item) }
                    Button("Open MR") { model.open(item.url) }
                    Button("Put next step in Today") { model.addReviewStep(item) }.buttonStyle(.borderedProminent)
                    Button("Context") { model.organizingItem = model.workItems.first { $0.id == NativeWorkflowModel.sourceKey(item.id) } }
                }
                Picker("Local state", selection: Binding(get: { model.progress(item).stateTitle }, set: { state in
                    if let selected = LocalReviewState.resolve(state) { model.changeReview(item, action: "Local state: "+selected.rawValue) { $0.setLocalState(selected) } }
                })) {
                    ForEach(LocalReviewState.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
                    if model.progress(item).localState == nil { Text("Saved state: "+model.progress(item).state).tag(model.progress(item).state) }
                }
                Text("Local progress does not approve or merge the MR.").font(.caption).foregroundStyle(.secondary)
                NativeReviewPreparationView(model: model, item: item)
                if model.progress(item).state == "Waiting" {
                    HStack {
                        TextField("Waiting for whom or what?", text: $waitingReason).textFieldStyle(.roundedBorder)
                        Button("Save reason") { model.changeReview(item, action: "Saved waiting reason") { $0.waitingReason = waitingReason } }
                    }
                }
                ForEach(Array(ReviewProgress.steps.enumerated()), id: \.offset) { index, step in
                    Toggle(step, isOn: Binding(get: { model.progress(item).completedSteps.contains(index) }, set: { complete in
                        model.changeReview(item, action: (complete ? "Completed: " : "Reopened: ")+step) { if complete { $0.completedSteps.insert(index) } else { $0.completedSteps.remove(index) } }
                    })).toggleStyle(.checkbox)
                }
                Divider()
                Text("Conversation").font(.headline)
                Text(item.activity).textSelection(.enabled)
                Text(item.coverage).font(.caption).foregroundStyle(.secondary)
                Text("Pipeline and security").font(.headline)
                Text(item.pipeline).foregroundStyle(.secondary).textSelection(.enabled)
                DisclosureGroup("Sensei findings") { NativeSenseiFindings(model: model, item: item, draft: $draft) }
                Text("Unsent comment draft").font(.headline)
                if draftNotSaved {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Your draft was not saved", systemImage: "exclamationmark.triangle").font(.headline)
                        Text("The saved draft may have changed or become unavailable. Your text stays in memory for this app session. Copy it before loading the saved version.").font(.caption)
                        HStack {
                            Button("Copy my text") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(draft, forType: .string) }
                            Button("Load saved draft") { loadDraft(discardRetained: true) }
                        }
                    }.padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }
                TextEditor(text: $draft).font(.body).frame(minHeight: 140).border(.quaternary).disabled(savedDraft == nil)
                Text("Saved on this Mac. Copy a reviewed draft into the source; posting and MR approval remain separately scoped future actions.").font(.caption).foregroundStyle(.secondary)
                Text("Activity").font(.headline)
                ForEach(Array(model.progress(item).history.reversed().enumerated()), id: \.offset) { _, event in Text(event.at.formatted(date: .abbreviated, time: .shortened)+" · "+event.action).font(.caption) }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { loadDraft(); waitingReason = model.progress(item).waitingReason ?? "" }
        .onChange(of: draft) { _, value in
            saveTask?.cancel()
            guard draftGeneration == model.localWorkGeneration, let savedDraft else { return }
            if value == savedDraft && !draftNotSaved { model.retainedReviewDrafts.removeValue(forKey: item.id); return }
            model.retainedReviewDrafts[item.id] = (savedDraft, value)
            guard !draftNotSaved else { return }
            saveTask = Task { try? await Task.sleep(for: .milliseconds(500)); if !Task.isCancelled { saveDraftIfNeeded() } }
        }
        .onChange(of: model.progress(item).draft) { _, value in
            guard draftGeneration == model.localWorkGeneration, let savedDraft else { return }
            if value == draft { self.savedDraft = value; draftNotSaved = false; model.retainedReviewDrafts.removeValue(forKey: item.id) }
            else if draft == savedDraft { self.savedDraft = value; draft = value }
            else if value != savedDraft { saveTask?.cancel(); draftNotSaved = true; model.retainedReviewDrafts[item.id] = (savedDraft, draft) }
        }
        .onDisappear { saveTask?.cancel(); if !draftNotSaved { saveDraftIfNeeded() } }
    }
    private func loadDraft(discardRetained: Bool = false) {
        saveTask?.cancel()
        draftGeneration = model.localWorkGeneration
        do {
            let current = try model.workflowStore.load().reviews[item.id]?.draft ?? ""
            if !discardRetained, let retained = model.retainedReviewDrafts[item.id] {
                savedDraft = retained.base; draft = retained.text; draftNotSaved = retained.base != current
            } else {
                model.retainedReviewDrafts.removeValue(forKey: item.id)
                savedDraft = current; draft = current; draftNotSaved = false
            }
        } catch {
            if savedDraft == nil, let retained = model.retainedReviewDrafts[item.id] { draft = retained.text }
            draftNotSaved = true; model.error = error.localizedDescription
        }
    }
    private func saveDraftIfNeeded() {
        guard let draftGeneration, draftGeneration == model.localWorkGeneration, let savedDraft else { return }
        if draft == savedDraft { if !draftNotSaved { model.retainedReviewDrafts.removeValue(forKey: item.id) }; return }
        if model.saveDraft(item, text: draft, expectedDraft: savedDraft, expectedGeneration: draftGeneration) { self.savedDraft = draft; draftNotSaved = false }
        else { draftNotSaved = true }
    }
}

private struct NativeTaskCapture: View {
    @ObservedObject var model: NativeWorkflowModel
    let existing: DailyTask?
    var emailSource: GmailTaskCaptureSource? = nil
    var slackSource: SlackTaskCaptureSource? = nil
    @ViewState private var title = ""
    @ViewState private var detail = ""
    @ViewState private var date = Date.now
    @ViewState private var priority = DailyTaskPriority.normal
    @ViewState private var projectID: UUID?
    @FocusState private var titleFocused: Bool
    @ViewState private var captureGeneration: UUID?
    var body: some View {
        Group {
            if let slackSource, existing == nil { slackCapture(slackSource) }
            else if let emailSource, existing == nil { emailCapture(emailSource) }
            else { manualCapture }
        }
        .onAppear {
            captureGeneration = model.localWorkGeneration
            title = existing?.title ?? emailSource?.defaultTitle ?? slackSource?.defaultTitle ?? ""
            detail = existing?.detail ?? emailSource?.defaultDetail ?? slackSource?.defaultDetail ?? ""
            date = existing?.scheduledFor ?? .now; priority = existing?.priority ?? .normal
            projectID = existing.flatMap { model.context(NativeWorkflowModel.taskKey($0.id)).projectID } ?? model.captureProjectID; titleFocused = true
        }
    }
    private var manualCapture: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(existing == nil ? "New task" : "Edit task").font(.title2).fontWeight(.semibold)
            TextField("A concrete next action", text: $title).textFieldStyle(.roundedBorder).focused($titleFocused).onSubmit(save)
            NativeProjectPicker(model: model, selection: $projectID)
            DisclosureGroup("Details, date and priority") {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Details", text: $detail, axis: .vertical).lineLimit(3...6)
                    DatePicker("Scheduled", selection: $date, displayedComponents: .date)
                    Picker("Priority", selection: $priority) { ForEach([DailyTaskPriority.routine, .normal, .high, .urgent], id: \.rawValue) { Text($0.displayLabel ?? "Normal").tag($0) } }
                }.padding(.top, 12)
            }
            if let error = model.error { Text(error).foregroundStyle(.red) }
            HStack { Text("Saved only on this Mac").font(.caption).foregroundStyle(.secondary); Spacer(); Button("Cancel") { model.capturePresented = false }.keyboardShortcut(.cancelAction); Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        }.padding(24).frame(width: 450)
    }
    private func slackCapture(_ source: SlackTaskCaptureSource) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Review Slack task",systemImage:"bubble.left.and.bubble.right").font(.title2).fontWeight(.semibold)
            ScrollView {
                VStack(alignment: .leading,spacing:16) {
                    GroupBox("Chosen message · partial sample") {
                        VStack(alignment:.leading,spacing:8) {
                            Text((source.message.directMessage ? "DM " : "#")+source.message.label).font(.headline)
                            Text(source.message.excerpt).textSelection(.enabled)
                            Text("Reported "+(Double(source.message.timestamp).map { Date(timeIntervalSince1970:$0).formatted() } ?? "unknown")+" · checked "+source.checkedAt.formatted()).font(.caption).foregroundStyle(.secondary)
                            if let url = source.message.sourceURL { Text(url.absoluteString).font(.caption).textSelection(.enabled); Button("Open original message") { model.open(url) } }
                            Text("A mention or message is not verified ownership or urgency. Review the full thread before committing. Only the reviewed task fields and scoped original link are saved.").font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(5)
                    }
                    TextField("A concrete next action",text:$title).textFieldStyle(.roundedBorder).focused($titleFocused)
                    TextField("Task details to save",text:$detail,axis:.vertical).textFieldStyle(.roundedBorder).lineLimit(3...6)
                    NativeProjectPicker(model:model,selection:$projectID)
                    DatePicker("Scheduled",selection:$date,displayedComponents:.date)
                    Picker("Priority",selection:$priority) { ForEach([DailyTaskPriority.routine,.normal,.high,.urgent],id:\.rawValue) { Text($0.displayLabel ?? "Normal").tag($0) } }
                    Text("An existing task for this scoped message stays unchanged, including completion, date and project. No Slack reply or read flag is sent.").font(.caption).foregroundStyle(.secondary)
                    if let error = model.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.frame(minHeight:260,maxHeight:440)
            HStack {
                Text("Local task and source link only").font(.caption).foregroundStyle(.secondary); Spacer()
                Button("Cancel") { model.capturePresented = false }.keyboardShortcut(.cancelAction)
                Button("Save task",action:save).keyboardShortcut(.defaultAction).disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width:480)
    }
    private func emailCapture(_ source: GmailTaskCaptureSource) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Review email task", systemImage: "envelope.badge").font(.title2).fontWeight(.semibold)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GroupBox("Chosen source · header metadata") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(source.subject).font(.headline).lineLimit(2).help(source.subject)
                            Text("From "+source.sender).lineLimit(2).help(source.sender)
                            Text("Reported "+source.receivedAt.formatted()+" · checked "+source.checkedAt.formatted()).font(.caption).foregroundStyle(.secondary)
                            Text("Metadata does not establish responsibility, urgency or a required reply. The source link will be saved; Gmail browser account routing is unverified.").font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(5)
                    }
                    TextField("A concrete next action", text: $title).textFieldStyle(.roundedBorder).focused($titleFocused)
                    TextField("Task details to save", text: $detail, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(3...6)
                    NativeProjectPicker(model: model, selection: $projectID)
                    DatePicker("Scheduled", selection: $date, displayedComponents: .date)
                    Picker("Priority", selection: $priority) { ForEach([DailyTaskPriority.routine, .normal, .high, .urgent], id: \.rawValue) { Text($0.displayLabel ?? "Normal").tag($0) } }
                    Text("An existing task for this scoped conversation is kept unchanged, including completion, date and project. No duplicate, mail send or mark-read is performed.").font(.caption).foregroundStyle(.secondary)
                    if let error = model.error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 260, maxHeight: 440)
            HStack {
                Text("Local task and source link only").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { model.capturePresented = false }.keyboardShortcut(.cancelAction)
                Button("Save task", action: save).keyboardShortcut(.defaultAction).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 480)
    }
    private func save() {
        if let slackSource, existing == nil {
            guard let captureGeneration else { model.error = "Reopen the Slack capture before saving."; return }
            model.saveSlackTaskCapture(source:slackSource,generation:captureGeneration,title:title,detail:detail,date:date,priority:priority,projectID:projectID)
        } else if let emailSource, existing == nil {
            guard let captureGeneration else { model.error = "Reopen the email capture before saving."; return }
            model.saveEmailTaskCapture(source: emailSource, generation: captureGeneration, title: title, detail: detail, date: date, priority: priority, projectID: projectID)
        } else { model.saveTask(title: title, detail: detail, date: date, priority: priority, editing: existing, projectID: projectID) }
    }
}
