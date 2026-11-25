import SwiftUI
import WorkHubCore

private typealias AgendaState<Value> = SwiftUI.State<Value>

struct NativeCalendarView: View {
    @ObservedObject var model: NativeWorkflowModel
    @AgendaState private var range: MeetingAgenda.Range = .today
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            let now = timeline.date
            let days = MeetingAgenda.days(model.calendarMeetings, range: range, now: now)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top) { heading; Spacer(); controls }
                        VStack(alignment: .leading, spacing: 12) { heading; controls }
                    }
                    coverage(now: now)
                    if let error = model.meetingActionError {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
                        Button("Retry local choices", action: model.reloadMeetingChoices)
                    }
                    if days.isEmpty {
                        ContentUnavailableView {
                            Label(model.calendarSource.emptyTitle(now: now), systemImage: "calendar")
                        } description: {
                            Text(model.calendarSource.status(now: now) == .ready ? "This covers the connected calendar's loaded window. Other calendars and invitations are not implied." : "Local tasks and saved meeting notes remain available. Check connection, scope and refresh state before treating the day as empty.")
                        } actions: {
                            Button(model.calendarSource.connected ? "Refresh sources" : "Open Connections") { if model.calendarSource.connected { model.refresh() } else { model.page = .connections } }.disabled(model.isRefreshing)
                        }
                    }
                    ForEach(days) { day in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(day.date.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.headline)
                            ForEach(day.meetings, id: \.selfKey) { meeting in
                                NativeAgendaMeeting(model: model, meeting: meeting, now: now)
                            }
                        }
                    }
                    Text("Local choices only control Work Hub reminders. Joining a link is not attendance; skipping does not decline the invitation. No attendees or descriptions are read and no Calendar event is changed.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(24).frame(maxWidth: 1100, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
    }
    private var heading: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Your meeting day").font(.title2).fontWeight(.semibold)
            Text("Prepare, join and keep the next action close.").foregroundStyle(.secondary)
        }
    }
    private var controls: some View {
        HStack(spacing: 10) {
            Picker("Agenda range", selection: $range) { ForEach(MeetingAgenda.Range.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(width: 230).accessibilityLabel("Agenda range")
            Button("Saved notes") { model.reloadLocal(); model.meetingNotesPresented = true }
        }
    }
    private func coverage(now: Date) -> some View {
        let status = model.calendarSource.status(now: now)
        return GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack { Label(status.rawValue, systemImage: status == .ready ? "checkmark.circle" : (status == .loading ? "arrow.clockwise" : "info.circle")); Spacer(); if model.calendarSource.refreshing { ProgressView().controlSize(.small) } }
                    .font(.headline).foregroundStyle(status == .ready ? Color.secondary : Color.primary)
                Text(model.calendarSource.detail).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                Text("Today and the next 24 hours use the current source slice, including in-progress meetings. Earlier/other-calendar coverage can be incomplete. Times use this Mac's timezone.").font(.caption).foregroundStyle(.secondary)
                Button("Manage Calendar connection…") { model.openSettings(0) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
        }
    }
}

private extension MeetingSummary { var selfKey: String { MeetingAgenda.key(self) } }

private struct NativeAgendaMeeting: View {
    @ObservedObject var model: NativeWorkflowModel
    let meeting: MeetingSummary
    let now: Date
    private var choice: MeetingActionRecord? { model.meetingActions.first { $0.meetingID == meeting.id } }
    private var item: WorkSurfaceItem? { model.workItems.first { $0.id == MeetingAgenda.key(meeting) } }
    private var isCurrent: Bool { !meeting.isAllDay && meeting.startsAt <= now && meeting.endsAt > now }
    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(meeting.isAllDay ? "All day" : meeting.startsAt.formatted(date: .omitted, time: .shortened)).font(.headline).monospacedDigit()
                        if !meeting.isAllDay { Text("to "+meeting.endsAt.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary) }
                    }.frame(width: 100, alignment: .leading)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(meeting.title).font(.headline).textSelection(.enabled)
                        if isCurrent { Label("In progress", systemImage: "clock").font(.caption).foregroundStyle(.tint) }
                        else if meeting.endsAt <= now { Text("Ended · attendance unverified").font(.caption).foregroundStyle(.secondary) }
                        if let project = model.project(model.context(MeetingAgenda.key(meeting)).projectID) { Label(project.name, systemImage: "square.stack.3d.up").font(.caption).foregroundStyle(.secondary) }
                        if let label = MeetingAgenda.localChoice(choice, now: now) { Text(label).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 0)
                }
                let overlaps = MeetingAgenda.conflicts(for: meeting, in: model.calendarMeetings)
                if !overlaps.isEmpty {
                    Label("Overlaps "+overlaps.prefix(3).map(\.title).joined(separator: ", ")+(overlaps.count > 3 ? " and more" : ""), systemImage: "calendar.badge.exclamationmark").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                let resume = model.context(MeetingAgenda.key(meeting)).resumeNote
                if !resume.isEmpty { Text(resume).font(.callout).foregroundStyle(.secondary).lineLimit(4) }
                ViewThatFits(in: .horizontal) { HStack { actions; Spacer(minLength: 0) }; VStack(alignment: .leading, spacing: 8) { actions } }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }
    @ViewBuilder private var actions: some View {
        if meeting.joinURL != nil, !meeting.isAllDay, meeting.endsAt > now {
            Button(model.joiningMeetingID == MeetingAgenda.key(meeting) ? "Opening…" : "Join in Chrome") { model.joinMeeting(meeting) }.disabled(model.joiningMeetingID != nil)
        } else if meeting.joinURL == nil { Text("No join link in this event").font(.caption).foregroundStyle(.secondary) }
        Button("Prepare") { model.preparationMeeting = meeting }
        Button("Notes…") { model.presentVoice(purpose: .meeting, title: meeting.title, meetingID: meeting.id+":"+String(meeting.startsAt.timeIntervalSince1970)) }
        Menu("More") {
            if let item { Button("Project & context…") { model.organizingItem = item } }
            if !meeting.isAllDay, meeting.endsAt > now {
                Button("Snooze reminder") { model.chooseMeeting(meeting, action: .snoozed) }
                Button("Skip locally") { model.chooseMeeting(meeting, action: .skipped) }
                Button("Dismiss prompt") { model.chooseMeeting(meeting, action: .dismissed) }
            }
            if let choice { Button("Reset local choice") { model.resetMeetingChoice(choice) } }
        }.fixedSize()
    }
}
