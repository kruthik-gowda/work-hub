import AppKit
import SwiftUI
import WorkHubCore

private typealias ReferenceState<Value> = SwiftUI.State<Value>

struct NativeDutyShift: Identifiable {
    let id: String
    let starts: Date
    let ends: Date
    let override: Bool
}
struct NativeOnCallSnapshot {
    var rootlyConnected = false
    var slackConnected = false
    var schedule: String?
    var selectedGroup: String?
    var groupMatches: Bool?
    var member: Bool?
    var shiftsLoaded = false
    var incidentsLoaded = false
    var shifts: [NativeDutyShift] = []
    var malformedShifts = 0
    var incidents: [RootlyIncidentMetadata] = []
    var incidentOptIn = false
    var incidentPartial = false
    var rootlyRecord: SourceSyncLedgerRecord?
    var slackRecord: SourceSyncLedgerRecord?
    var incidentRecord: SourceSyncLedgerRecord?
    var staleAfter: TimeInterval = 600
    var offline = false
    func fresh(_ record: SourceSyncLedgerRecord?, now: Date) -> Bool {
        guard !offline, let record, record.outcome == .success, let date = record.lastSuccessAt else { return false }
        return !SourceFreshness.isStale(lastSuccess: date, now: now, staleAfter: staleAfter)
    }
    func current(now: Date) -> NativeDutyShift? { shifts.first { $0.starts <= now && now < $0.ends } }
    func comparison(now: Date) -> String {
        guard rootlyConnected && slackConnected, schedule != nil, selectedGroup != nil else { return "Choose a Rootly schedule and Slack group in Settings. Current duty and membership are not established." }
        guard let groupMatches else { return "The saved Rootly schedule has no Slack group mapping. Membership is shown separately." }
        guard groupMatches else { return "The selected Slack group differs from the schedule's saved mapping. Verify the configuration in its source apps." }
        guard shiftsLoaded, malformedShifts == 0, let member, fresh(rootlyRecord, now: now), fresh(slackRecord, now: now) else { return "The schedule and group are linked. Refresh both sources before comparing current duty and membership." }
        return OnCallMembershipComparison.assess(activeShiftConfirmed: current(now: now) != nil, isSlackMember: member).message
    }
}

struct NativeOnCallView: View {
    @ObservedObject var model: NativeWorkflowModel
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            let data = model.onCall
            let now = timeline.date
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(alignment: .top) { VStack(alignment: .leading, spacing: 5) { Text("Duty and incident context").font(.title2).fontWeight(.semibold); Text("Verify who is responsible before treating an incident as your work.").foregroundStyle(.secondary) }; Spacer(); Button("Manage sources…") { model.openSettings(0) } }
                    GroupBox("Current / next duty") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(data.schedule ?? "No Rootly schedule selected").font(.headline)
                            if let shift = data.current(now: now) {
                                Label(data.fresh(data.rootlyRecord, now: now) && data.shiftsLoaded ? "Current shift confirmed in checked scope" : "Cached shift overlaps now · verify current duty", systemImage: "clock.badge.checkmark").font(.callout)
                                Text(shift.starts.formatted(date: .abbreviated, time: .shortened)+" – "+shift.ends.formatted(date: .abbreviated, time: .shortened))
                            } else if let next = data.shifts.first(where: { $0.starts > now }) {
                                Text("Next recorded shift").font(.callout).foregroundStyle(.secondary)
                                Text(next.starts.formatted(date: .abbreviated, time: .shortened)+" – "+next.ends.formatted(date: .abbreviated, time: .shortened))
                                Text(data.fresh(data.rootlyRecord, now: now) && data.shiftsLoaded ? "No current shift in this checked schedule." : "Schedule coverage needs refresh; this is not confirmation that you are off duty.").font(.caption).foregroundStyle(.secondary)
                            } else { Text(data.shiftsLoaded && data.fresh(data.rootlyRecord, now: now) ? "No current or upcoming shift in the checked 30-day window." : "Current duty is unavailable. Connect/select a schedule and refresh.").foregroundStyle(.secondary) }
                            if data.malformedShifts > 0 { Label("\(data.malformedShifts) shift time(s) could not be interpreted. Coverage is incomplete.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
                            HStack { Button(model.onCallRefreshing ? "Refreshing…" : "Refresh on-call", action: model.refreshOnCall).disabled(model.onCallRefreshing || model.offlineOnly || (!data.rootlyConnected && !data.slackConnected)); if model.onCallRefreshing { ProgressView().controlSize(.small) } }
                            sourceRecord("Rootly schedule", data.rootlyRecord, now: now)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    }
                    GroupBox("Slack membership comparison") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(data.selectedGroup ?? "No Slack group selected").font(.headline)
                            Text(data.comparison(now: now)).fixedSize(horizontal: false, vertical: true)
                            if let member = data.member { Text(member ? "Last checked membership: listed" : "Last checked membership: absent").font(.caption).foregroundStyle(.secondary) }
                            sourceRecord("Slack membership", data.slackRecord, now: now)
                            Text("A future shift or old membership record is not a current-duty mismatch. Group membership is never changed by Work Hub.").font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    }
                    if !data.shifts.isEmpty {
                        DisclosureGroup("Recorded shifts · selected schedule · next 30-day sample") {
                            ForEach(data.shifts) { shift in HStack(alignment: .firstTextBaseline) { Text(shift.starts.formatted(date: .abbreviated, time: .shortened)); Text("– "+shift.ends.formatted(date: .abbreviated, time: .shortened)); Spacer(); if shift.override { Text("Override").font(.caption).foregroundStyle(.secondary) } }.padding(.vertical, 5) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Provider-active incidents").font(.headline)
                        if !data.incidentOptIn { Text("Incident metadata is off. Enable it explicitly in source settings if you want titles, state, severity and links.").foregroundStyle(.secondary) }
                        else {
                            sourceRecord("Rootly incidents", data.incidentRecord, now: now)
                            if data.incidentPartial { Label("Partial incident sample · additional results may be omitted", systemImage: "info.circle").font(.caption).foregroundStyle(.secondary) }
                            if data.incidents.isEmpty { Text(!data.incidentsLoaded ? "No incident snapshot loaded in this session; refresh before relying on the list." : (data.incidentPartial ? "No incidents in this partial loaded sample; further results may be omitted." : (data.fresh(data.incidentRecord, now: now) ? "No active incident in the checked metadata sample." : "The cached sample is empty; refresh before treating this as no active incidents."))).foregroundStyle(.secondary) }
                            let recent = data.incidents.filter { RootlyIncidentRecency(updatedAt: $0.updatedAt, now: now).isRecent }
                            let older = data.incidents.filter { !RootlyIncidentRecency(updatedAt: $0.updatedAt, now: now).isRecent }
                            ForEach(recent, id: \.id) { incident in incidentRow(incident, now: now) }
                            if !older.isEmpty { DisclosureGroup("Older provider-active records to verify · \(older.count)") { ForEach(older, id: \.id) { incident in incidentRow(incident, now: now) } } }
                        }
                    }
                    Text("Read-only schedule and opted-in incident metadata. No incident descriptions, Slack threads, acknowledgements or writes are included. Scope and record age stay separate from refresh success.").font(.caption).foregroundStyle(.secondary)
                }.padding(24).frame(maxWidth: 1100, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
    }
    private func sourceRecord(_ title: String, _ record: SourceSyncLedgerRecord?, now: Date) -> some View {
        Text(title+" · "+(record.map { $0.outcome.rawValue+" · checked "+$0.attemptedAt.formatted(date: .abbreviated, time: .shortened)+(model.onCall.fresh($0, now: now) ? "" : " · stale/partial/unavailable") } ?? "not checked")+(model.offlineOnly ? " · offline" : "")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private func incidentRow(_ incident: RootlyIncidentMetadata, now: Date) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 9) {
                Text(incident.title).font(.headline).textSelection(.enabled)
                Text(incident.status+" · "+(incident.severity ?? "Severity unavailable")).font(.callout)
                Text(RootlyIncidentRecency(updatedAt: incident.updatedAt, now: now).disclosure).font(.caption).foregroundStyle(.secondary)
                HStack {
                    if let url = incident.url { Button("Open Rootly") { model.open(url) } }
                    if let url = incident.slackChannelURL { Button("Open Slack channel") { model.open(url) } }
                    if let entry = model.attention.first(where: { $0.suggestion.sourceKey == RootlyIncidentTaskSuggester.suggestion(for: incident, now: now).sourceKey }) {
                        Button(model.relatedTask(entry) == nil ? "Add next action to Today" : "Tracked in Today") { model.addToToday(entry) }.disabled(model.relatedTask(entry) != nil)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }
}

struct NativeWorkstationView: View {
    @ObservedObject var model: NativeWorkflowModel
    @ReferenceState private var query = ""
    @ReferenceState private var category = "All"
    @FocusState private var searching: Bool
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top) { VStack(alignment: .leading, spacing: 5) { Text("Your development setup").font(.title2).fontWeight(.semibold); Text("Local inventory, separate from daily priorities.").foregroundStyle(.secondary) }; Spacer(); Button(model.inventoryScanBusy ? "Scanning…" : "Rescan", action: model.rescanInventory).disabled(model.inventoryScanBusy) }
                if let inventory = model.inventory {
                    Text("Scanned "+inventory.refreshedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), alignment: .leading)], alignment: .leading, spacing: 18) {
                        metric("macOS", inventory.operatingSystem)
                        metric("Architecture", inventory.architecture)
                        metric("Memory", inventory.memory)
                        metric("Repositories", inventory.repositories.count.map(String.init) ?? "Unavailable")
                    }
                    GroupBox("Repository folder") {
                        VStack(alignment: .leading, spacing: 10) { Text(inventory.repositoryRoot.path).font(.callout).textSelection(.enabled); Text(inventory.repositories.status).font(.caption).foregroundStyle(.secondary); Button("Choose folder…", action: model.chooseRepository) }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Installed apps and command-line tools").font(.headline)
                        ViewThatFits(in: .horizontal) {
                            HStack { filterField; categoryPicker }
                            VStack(alignment: .leading, spacing: 10) { filterField; categoryPicker }
                        }
                        let apps = inventory.applications.filter { (category == "All" || $0.category.rawValue == category) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
                        let tools = inventory.aiCommandLineTools.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.command.localizedCaseInsensitiveContains(query) }
                        if category == "All" || category == "AI tools" {
                            if !tools.isEmpty { Text("Command-line tools").font(.subheadline).foregroundStyle(.secondary) }
                            ForEach(tools) { tool in HStack(alignment: .top, spacing: 12) { Image(systemName: "terminal").frame(width: 28); VStack(alignment: .leading, spacing: 4) { Text(tool.name).fontWeight(.medium); Text(tool.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }; Spacer() }.padding(.vertical, 5) }
                        }
                        if !apps.isEmpty { Text("Applications · \(apps.count) matching").font(.subheadline).foregroundStyle(.secondary) }
                        ForEach(apps) { app in
                            HStack(alignment: .top, spacing: 12) {
                                if model.isFixture { Image(systemName: "app.dashed").frame(width: 28, height: 28).accessibilityHidden(true) }
                                else { Image(nsImage: NSWorkspace.shared.icon(forFile: app.id)).resizable().frame(width: 28, height: 28).accessibilityHidden(true) }
                                VStack(alignment: .leading, spacing: 4) { Text(app.name).fontWeight(.medium); Text(app.category.rawValue+" · "+(app.version ?? "Version unavailable")).font(.caption).foregroundStyle(.secondary) }
                                Spacer()
                            }.padding(.vertical, 5)
                        }
                        if apps.isEmpty && (tools.isEmpty || (category != "All" && category != "AI tools")) { ContentUnavailableView("No matching inventory", systemImage: "magnifyingglass", description: Text("Try a different name or category. This is a bounded local scan, not every installation path.")) }
                    }
                } else { ContentUnavailableView("Inventory is not loaded", systemImage: "desktopcomputer", description: Text("Rescan approved app metadata and first-level repository folders.")) }
                Text("Reads application bundle metadata, CLI executable locations and first-level repository presence. No editor contents, conversation databases, browsing, shell history or activity tracking. Detection does not establish sign-in, a plan or usage allowance.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(24).frame(maxWidth: 1100, alignment: .leading).frame(maxWidth: .infinity)
        }.onReceive(NotificationCenter.default.publisher(for: NativeWorkflowModel.focusSearch)) { _ in searching = true }
    }
    private var filterField: some View { TextField("Filter app or CLI name", text: $query).textFieldStyle(.roundedBorder).focused($searching).accessibilityLabel("Filter local inventory by app or command name") }
    private var categoryPicker: some View { Picker("Category", selection: $category) { Text("All").tag("All"); ForEach(InstalledApplication.ApplicationCategory.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) } }.frame(width: 210) }
    private func metric(_ title: String, _ value: String) -> some View { VStack(alignment: .leading, spacing: 6) { Text(title).font(.caption).foregroundStyle(.secondary); Text(value).font(.headline).textSelection(.enabled) } }
}
