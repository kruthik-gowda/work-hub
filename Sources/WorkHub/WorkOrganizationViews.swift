import AppKit
import Charts
import SwiftUI
import WorkHubCore

private typealias LocalState<Value> = SwiftUI.State<Value>

extension WorkProject {
    var tint: Color {
        switch color { case "teal": .teal; case "purple": .purple; case "orange": .orange; case "pink": .pink; default: .blue }
    }
}

extension WorkSurfaceItem.Kind {
    var symbol: String {
        switch self { case .task: "checklist"; case .update: "bubble.left.and.bubble.right"; case .review: "arrow.triangle.pull"; case .meeting: "calendar"; case .note: "note.text" }
    }
}

struct NativeDayNavigation: View {
    @ObservedObject var model: NativeWorkflowModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { shortcuts }
                VStack(alignment: .leading, spacing: 10) { shortcuts }
            }
            Text("Reply suggestions use loaded updates only. You decide what needs a response.").font(.caption).foregroundStyle(.secondary)
            if let focus = model.focusedItem {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "bookmark.fill").foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Resume work").font(.caption).foregroundStyle(.secondary)
                        Text(focus.title).fontWeight(.medium).lineLimit(2)
                        if !model.context(focus.id).resumeNote.isEmpty { Text(model.context(focus.id).resumeNote).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                    }
                    Spacer(minLength: 4)
                    Button("Resume") { model.reveal(focus) }
                    Button { model.organizingItem = focus } label: { Image(systemName: "square.and.pencil") }.help("Edit resume context")
                }.padding(14).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            }
            if !model.dueWaitingItems.isEmpty {
                Label("\(model.dueWaitingItems.count) follow-up\(model.dueWaitingItems.count == 1 ? "" : "s") due. Review Waiting in Projects; nothing is sent automatically.", systemImage: "clock.badge.exclamationmark")
                    .font(.callout).foregroundStyle(.orange)
            }
        }
    }
    @ViewBuilder private var shortcuts: some View {
        Button { model.showReplies() } label: { Label("Replies · \(model.replyCount)", systemImage: "arrowshape.turn.up.left") }
        Button { model.page = .projects } label: { Label("Projects & waiting", systemImage: "square.stack.3d.up") }
        Button { model.dailyUpdatePresented = true } label: { Label("Daily update", systemImage: "text.bubble") }
    }
}

struct NativeProjectsView: View {
    @ObservedObject var model: NativeWorkflowModel
    @LocalState private var scope = "Active"
    @LocalState private var query = ""
    @LocalState private var unassignedOnly = false
    @FocusState private var searchFocused: Bool
    private var selected: WorkProject? { model.project(model.selectedProjectID) }
    private var linked: [WorkSurfaceItem] {
        model.workItems.filter { item in
            let context = model.context(item.id)
            let inProject = model.selectedProjectID.map { context.projectID == $0 } ?? (!unassignedOnly || context.projectID == nil)
            return inProject && (scope == "All" || item.active) && (scope != "Waiting" || model.waitingReason(item) != nil)
                && (query.isEmpty || (item.title+" "+item.detail).localizedCaseInsensitiveContains(query))
        }.sorted { a, b in
            let aw = model.context(a.id).waiting?.followUpAt, bw = model.context(b.id).waiting?.followUpAt
            if aw != nil && bw != nil { return aw! < bw! }
            if (aw != nil) != (bw != nil) { return aw != nil }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }
    private var matches: [(WorkSurfaceItem, String)] {
        guard let project = selected else { return [] }
        return model.workItems.filter { $0.active && model.context($0.id).projectID == nil }.compactMap { item in
            ProjectMatch.evidence(project: project, text: item.matchingText).map { (item, $0) }
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Projects").font(.largeTitle).fontWeight(.bold)
                        Text("Bring the next action, conversation and context together.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu("Organize") { Button("Review suggested links…") { model.reviewProjectOrganization() }; Button("New project…") { model.editingProject = nil; model.projectEditorPresented = true } }.menuStyle(.borderlessButton).fixedSize()
                }
                if model.organization.projects.isEmpty {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Start with one outcome", systemImage: "square.stack.3d.up").font(.headline)
                            Text("A release, customer question, research topic or personal goal can be a project. Link existing items; your original tasks and accounts stay in place.").foregroundStyle(.secondary)
                            Text("Optional matching terms suggest links from loaded titles and references. You choose every link.").font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), alignment: .leading)], alignment: .leading, spacing: 12) {
                    projectTile("All work", subtitle: "Loaded items and saved tasks", icon: "square.grid.2x2", tint: .secondary, selected: model.selectedProjectID == nil && !unassignedOnly) { model.selectedProjectID = nil; unassignedOnly = false }
                    projectTile("Unassigned", subtitle: "Organize at your own pace", icon: "tray", tint: .secondary, selected: model.selectedProjectID == nil && unassignedOnly) { model.selectedProjectID = nil; unassignedOnly = true }
                    ForEach(model.activeProjects) { project in
                        let count = model.workItems.filter { model.context($0.id).projectID == project.id && $0.active }.count
                        projectTile(project.name, subtitle: "\(count) linked · \(model.projectSuggestions(for: project).count) suggested", icon: "folder", tint: project.tint, selected: model.selectedProjectID == project.id) { model.selectedProjectID = project.id; unassignedOnly = false }
                    }
                }
                if !model.organization.projects.filter(\.archived).isEmpty {
                    DisclosureGroup("Archived projects") {
                        ForEach(model.organization.projects.filter(\.archived)) { project in
                            Button(project.name) { model.selectedProjectID = project.id; unassignedOnly = false }
                        }
                    }
                }
                if let selected {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(selected.name+(selected.archived ? " · Archived" : ""), systemImage: "folder.fill").font(.title2).foregroundStyle(selected.tint)
                            if !selected.outcome.isEmpty { Text(selected.outcome).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 8) {
                            Button("Add task") { model.editingTask = nil; model.captureProjectID = selected.id; model.capturePresented = true }
                            Button("Edit project") { model.editingProject = selected; model.projectEditorPresented = true }
                        }
                    }
                }
                if let selected, !matches.isEmpty {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "folder.badge.plus").foregroundStyle(selected.tint)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(matches.count) possible links to \(selected.name)").font(.headline)
                            Text("Matched from your project name, repository or terms. Review before linking; existing work stays intact.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button("Review links…") { model.reviewProjectOrganization(projectID: selected.id) }
                    }.padding(14).background(selected.tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                }
                ViewThatFits(in: .horizontal) {
                    HStack { filters; Spacer(); search }
                    VStack(alignment: .leading, spacing: 10) { filters; search }
                }
                VStack(alignment: .leading, spacing: 0) {
                    if linked.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(scope == "Waiting" ? "No waiting items in this view" : "No linked items in this view", systemImage: scope == "Waiting" ? "clock" : "tray").font(.headline)
                            Text(matches.isEmpty ? "Use Context on an item to link a project or record a follow-up. Source results depend on your selected scope and refresh." : "Review the suggested links below, or choose Context on an item in All work.").font(.callout).foregroundStyle(.secondary)
                        }.padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(linked) { item in NativeWorkItemRow(model: model, item: item) }
                }
                Text("Projects and follow-ups are saved only on this Mac. Source items use the loaded snapshot; disconnected, stale or partial source coverage is available from the toolbar.").font(.caption).foregroundStyle(.secondary)
            }.padding(24).frame(maxWidth: 1100, alignment: .leading).frame(maxWidth: .infinity)
        }.onReceive(NotificationCenter.default.publisher(for: NativeWorkflowModel.focusSearch)) { _ in searchFocused = true }
    }
    private var filters: some View {
        Picker("Work filter", selection: $scope) { ForEach(["Active", "Waiting", "All"], id: \.self) { Text($0) } }.pickerStyle(.segmented).fixedSize()
    }
    private var search: some View { TextField("Search loaded work", text: $query).textFieldStyle(.roundedBorder).focused($searchFocused).frame(maxWidth: 260) }
    private func projectTile(_ name: String, subtitle: String, icon: String, tint: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack { Image(systemName: icon).foregroundStyle(tint); Spacer(); if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) } }
                Text(name).font(.headline).lineLimit(2).foregroundStyle(.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }.padding(14).frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
                .background(selected ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.1)) }
        }.buttonStyle(.plain).accessibilityLabel(name+(selected ? ", selected" : ""))
    }
}

struct NativeWorkItemRow: View {
    @ObservedObject var model: NativeWorkflowModel
    let item: WorkSurfaceItem
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.kind.symbol).foregroundStyle(.secondary).frame(width: 22).padding(.top, 3)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.title).fontWeight(.medium).lineLimit(3)
                Text(item.kind.rawValue+" · "+item.status).font(.caption).foregroundStyle(.secondary)
                if let plan = model.context(item.id).plan, !plan.steps.isEmpty { Label("\(plan.completedSteps) of \(plan.steps.count) steps complete locally", systemImage: "checklist").font(.caption).foregroundStyle(.secondary) }
                if let project = model.project(model.context(item.id).projectID) { Label(project.name, systemImage: "folder").font(.caption).foregroundStyle(project.tint) }
                if let waiting = model.context(item.id).waiting {
                    Label(waiting.reason+" · "+waiting.followUpAt.formatted(date: .abbreviated, time: .omitted), systemImage: "clock").font(.caption).foregroundStyle(waiting.followUpAt <= .now ? .orange : .secondary)
                }
                else if let reason = model.waitingReason(item) { Label(reason+" · follow-up date not set", systemImage: "clock").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 6)
            Menu {
                Button("Open work") { model.reveal(item) }
                Button("Context & follow-up…") { model.organizingItem = item }
                Button("Make current focus") { model.focus(item) }
                if model.context(item.id).waiting != nil { Button("No longer waiting") { model.clearWaiting(item) } }
            } label: { Label("Actions", systemImage: "ellipsis") }.menuStyle(.borderlessButton).frame(width: 80)
            Button("Context") { model.organizingItem = item }
        }.padding(.vertical, 13).overlay(alignment: .bottom) { Divider() }
    }
}

struct NativeProjectEditor: View {
    @ObservedObject var model: NativeWorkflowModel
    let existing: WorkProject?
    @LocalState private var name = ""
    @LocalState private var outcome = ""
    @LocalState private var terms = ""
    @LocalState private var color = "blue"
    @LocalState private var archived = false
    @FocusState private var nameFocused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(existing == nil ? "New project" : "Edit project").font(.title2).fontWeight(.semibold)
            TextField("Project name", text: $name).textFieldStyle(.roundedBorder).focused($nameFocused)
            TextField("What outcome are you working toward?", text: $outcome, axis: .vertical).lineLimit(2...3)
            Picker("Color", selection: $color) { ForEach(["blue", "teal", "purple", "orange", "pink"], id: \.self) { Text($0.capitalized).tag($0) } }
            VStack(alignment: .leading, spacing: 6) {
                Text("Repository URLs or matching terms").font(.headline)
                TextField("Paste repository URL, ticket prefix or phrase", text: $terms).textFieldStyle(.roundedBorder)
                Text("Separate terms with commas or new lines. Repository URLs become repository paths. The project name also matches. Suggestions appear immediately; review them to link work. Up to eight terms, 3–60 characters each.").font(.caption).foregroundStyle(.secondary)
            }
            if existing != nil { Toggle("Archive project", isOn: $archived); Text("Linked items remain saved. Unarchive here to continue.").font(.caption).foregroundStyle(.secondary) }
            if let error = model.organizationError { Text(error).foregroundStyle(.red).font(.callout) }
            HStack { Button("Cancel") { model.projectEditorPresented = false }.keyboardShortcut(.cancelAction); Spacer(); Button("Save project", action: save).keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        }.padding(24).frame(width: 470)
        .onAppear { name = existing?.name ?? ""; outcome = existing?.outcome ?? ""; terms = existing?.keywords.joined(separator: ", ") ?? ""; color = existing?.color ?? "blue"; archived = existing?.archived ?? false; nameFocused = true }
    }
    private func save() {
        model.saveProject(.init(id: existing?.id ?? UUID(), name: name.trimmingCharacters(in: .whitespacesAndNewlines), outcome: outcome, keywords: ProjectMatch.terms(from: terms), color: color, archived: archived, createdAt: existing?.createdAt ?? .now))
    }
}

struct NativeWorkContextEditor: View {
    @ObservedObject var model: NativeWorkflowModel
    let item: WorkSurfaceItem
    @LocalState private var projectID: UUID?
    @LocalState private var note = ""
    @LocalState private var isWaiting = false
    @LocalState private var reason = ""
    @LocalState private var plan = WorkItemPlan()
    @LocalState private var expected = WorkContext()
    @LocalState private var followUp = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Work context").font(.title2).fontWeight(.semibold)
            Text(item.title).font(.headline).lineLimit(3)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    NativeProjectPicker(model: model, selection: $projectID)
                    Text("Where should you resume?").font(.headline)
                    Text("Record the next step, an open question or a link you want to remember. This is your note; source content is not copied automatically.").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $note).frame(height: 125).border(.quaternary).accessibilityLabel("Resume note")
                    Divider()
                    NativeWorkPlanEditor(plan: $plan, tasks: model.tasks, parentTaskID: item.taskID)
                    Divider()
                    Toggle("Waiting on someone or something", isOn: $isWaiting)
                    if isWaiting {
                        TextField("Who or what, and what do you need?", text: $reason, axis: .vertical).lineLimit(2...4)
                        DatePicker("Follow up", selection: $followUp, displayedComponents: .date)
                        Text("Saves a local follow-up. Due items appear in Today and Projects → Waiting. If enabled in Today → Follow-up alerts, a private reminder uses this date; no source message is sent.").font(.caption).foregroundStyle(.secondary)
                    }
                    if !model.context(item.id).history.isEmpty {
                        DisclosureGroup("Organization history") {
                            ForEach(Array(model.context(item.id).history.reversed().enumerated()), id: \.offset) { _, event in Text(event.at.formatted(date: .abbreviated, time: .shortened)+" · "+event.action).font(.caption) }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if let error = model.organizationError {
                Text(error).foregroundStyle(.red).font(.caption)
                Button("Reload saved context") { model.reloadLocal(); load() }
                Text("Reload replaces unsaved form fields with the latest saved context.").font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                Button("Cancel") { model.organizingItem = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save context") { model.saveContext(item, projectID: projectID, note: note, waiting: isWaiting ? .init(reason: reason.trimmingCharacters(in: .whitespacesAndNewlines), followUpAt: Calendar.current.startOfDay(for: followUp)) : nil, plan: plan, expected: expected) }
                    .keyboardShortcut(.defaultAction).disabled(isWaiting && reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 540, height: 560)
            .onAppear(perform: load)
    }
    private func load() {
        let value = model.context(item.id); expected = value; projectID = value.projectID; note = value.resumeNote; plan = value.plan ?? .init()
        isWaiting = value.waiting != nil; reason = value.waiting?.reason ?? ""; followUp = value.waiting?.followUpAt ?? followUp
    }
}

struct NativeProjectPicker: View {
    @ObservedObject var model: NativeWorkflowModel
    @Binding var selection: UUID?
    var body: some View {
        Picker("Project", selection: $selection) {
            Text("Unassigned").tag(nil as UUID?)
            ForEach(model.organization.projects.filter { !$0.archived || $0.id == selection }) { project in Text(project.name+(project.archived ? " · Archived" : "")).tag(Optional(project.id)) }
        }
    }
}

struct NativeDailyUpdateView: View {
    @ObservedObject var model: NativeWorkflowModel
    @LocalState private var draft = ""
    @LocalState private var copied = false
    private struct DayCount: Identifiable { var id: Date { day }; let day: Date; let count: Int }
    private var counts: [DayCount] {
        let calendar = Calendar.current
        return (-6...0).compactMap { offset in calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: .now)).map { day in
            DayCount(day: day, count: model.tasks.filter { $0.state == .completed && $0.completedAt.map { calendar.isDate($0, inSameDayAs: day) } == true }.count)
        } }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Daily update").font(.title2).fontWeight(.semibold)
            Text("A draft from your saved commitments and follow-ups. Edit it for standup, a handover or your own recap; nothing is posted.").font(.callout).foregroundStyle(.secondary)
            Chart(counts) { row in BarMark(x: .value("Day", row.day, unit: .day), y: .value("Completed tasks", row.count)).foregroundStyle(Color.accentColor.gradient).cornerRadius(3) }
                .chartYScale(domain: 0...max(1, counts.map(\.count).max() ?? 1)).chartYAxis { AxisMarks(values: .stride(by: 1)) }.frame(height: 100).accessibilityLabel("Completed saved tasks in the last seven days. Reopened tasks are excluded.")
            Text("Completed tasks · saved on this Mac · last seven days").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $draft).font(.body).frame(minHeight: 200).border(.quaternary).accessibilityLabel("Unsent daily update draft")
            Text("Temporary editable draft. Copy before closing if you want to keep it. Source coverage and your other work may be incomplete.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Close") { model.dailyUpdatePresented = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(copied ? "Copied" : "Copy draft") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(draft, forType: .string); copied = true }
            }
        }.padding(24).frame(width: 570, height: 630).onAppear { draft = model.dailyUpdateText }.onChange(of: draft) { _, _ in copied = false }
    }
}

struct NativeMeetingPreparationView: View {
    @ObservedObject var model: NativeWorkflowModel
    let meeting: MeetingSummary
    @LocalState private var projectID: UUID?
    @LocalState private var agenda = ""
    @LocalState private var saved = false
    @LocalState private var expected = WorkContext()
    private var key: String { NativeWorkflowModel.meetingKey(meeting) }
    private var related: [WorkSurfaceItem] { guard let projectID else { return [] }; return model.workItems.filter { $0.id != key && $0.active && model.context($0.id).projectID == projectID } }
    private var item: WorkSurfaceItem { .init(id: key, title: meeting.title, detail: "Meeting preparation", kind: .meeting, status: "Upcoming", meeting: meeting) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Meeting preparation").font(.title2).fontWeight(.semibold)
            Text(meeting.title).font(.headline)
            Text(meeting.startsAt.formatted(date: .abbreviated, time: .shortened)+" – "+meeting.endsAt.formatted(date: .omitted, time: .shortened)).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    NativeProjectPicker(model: model, selection: $projectID)
                    Text("Outcome, questions and agenda").font(.headline)
                    TextEditor(text: $agenda).frame(height: 120).border(.quaternary).accessibilityLabel("Meeting preparation agenda")
                    if projectID == nil { Text("Link a project to see its related work here. No relationship is inferred from the meeting title.").font(.caption).foregroundStyle(.secondary) }
                    else {
                        Text("Linked project context · \(related.count)").font(.headline)
                        ForEach(Array(related.prefix(6))) { row in
                            VStack(alignment: .leading, spacing: 3) { Label(row.title, systemImage: row.kind.symbol); Text(row.status).font(.caption).foregroundStyle(.secondary) }
                        }
                        if related.count > 6 { Text("First six linked items shown; open Projects for the full loaded set.").font(.caption).foregroundStyle(.secondary) }
                    }
                    Text(model.sources.first { $0.name == "Calendar" }?.detail ?? "Calendar coverage unavailable").font(.caption).foregroundStyle(.secondary)
                    Text("Uses loaded titles and your project links. Descriptions, attendees, attendance and recordings are not read by this view.").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if let error = model.organizationError {
                Text(error).foregroundStyle(.red).font(.caption)
                Button("Reload saved agenda") {
                    model.reloadLocal(); expected = model.context(key); projectID = expected.projectID; agenda = expected.resumeNote; saved = false
                }
                Text("Reload replaces the unsaved agenda with the latest saved values.").font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                Button("Close") { model.preparationMeeting = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Add prep task") { save(); if model.organizationError == nil { model.addMeetingPreparationTask(meeting) } }
                Button(saved ? "Saved" : "Save agenda", action: save).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 510, height: 570)
            .onAppear { expected = model.context(key); projectID = expected.projectID; agenda = expected.resumeNote }
            .onChange(of: agenda) { _, _ in saved = false }.onChange(of: projectID) { _, _ in saved = false }
    }
    private func save() {
        model.saveContext(item, projectID: projectID, note: agenda, waiting: expected.waiting, plan: expected.plan ?? .init(), expected: expected)
        saved = model.organizationError == nil
        if saved { expected = model.context(key) }
    }
}

struct NativeReviewPreparationView: View {
    @ObservedObject var model: NativeWorkflowModel
    let item: NativeReviewEntry
    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Label("Review preparation", systemImage: "checklist").font(.headline)
                ForEach(Array(ReviewPreparation.findings(progress: model.progress(item), version: item.version, pipelineStatus: item.pipelineStatus, sourceFresh: item.sourceFresh).enumerated()), id: \.offset) { _, finding in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: finding.state == .recorded ? "checkmark.circle" : (finding.state == .attention ? "circle.dotted" : "questionmark.circle")).foregroundStyle(finding.state == .attention ? Color.orange : Color.secondary)
                        VStack(alignment: .leading, spacing: 2) { Text(finding.title).fontWeight(.medium); Text(finding.detail).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Text("Local preparation is not approval or merge readiness. Verify source checks, security coverage and team policy before acting.").font(.caption).foregroundStyle(.secondary)
            }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
