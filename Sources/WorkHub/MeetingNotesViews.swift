import AppKit
import SwiftUI
import WorkHubCore

private typealias NotesViewState<Value> = SwiftUI.State<Value>

struct NativeSavedMeetingNotesView: View {
    @ObservedObject var model: NativeWorkflowModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Label("Reviewed meeting notes", systemImage: "note.text").font(.title2).fontWeight(.semibold); Spacer(); Button("Done") { model.meetingNotesPresented = false }.keyboardShortcut(.cancelAction) }
            Text("Only notes you explicitly reviewed and saved. Live transcripts and audio are not archived here.").font(.callout).foregroundStyle(.secondary)
            HStack {
                Menu("Manage saved notes") {
                    Button("Back up all saved notes…") { model.exportReviewedNotes(model.savedMeetingNotes, markdown: false) }.disabled(model.savedMeetingNotes.isEmpty)
                    Button("Restore notes from backup…", action: model.chooseReviewedNotesRestore)
                    Button("Review retention cleanup…", action: model.reviewNotesRetention)
                }
                Text("Backups contain saved versions; save current edits first.").font(.caption).foregroundStyle(.secondary)
            }
            if let error = model.meetingNotesError { Text(error).foregroundStyle(.red).font(.callout) }
            HSplitView {
                List(selection: $model.selectedMeetingNoteID) {
                    ForEach(model.savedMeetingNotes) { note in
                        VStack(alignment: .leading, spacing: 4) { Text(note.title).lineLimit(2); Text(note.createdAt, style: .date).font(.caption).foregroundStyle(.secondary) }.tag(note.id)
                    }
                }.frame(minWidth: 170, idealWidth: 200, maxWidth: 260)
                if let note = model.savedMeetingNotes.first(where: { $0.id == model.selectedMeetingNoteID }) {
                    NativeSavedNoteDetail(model: model, note: note).id(note.id)
                } else {
                    ContentUnavailableView("Choose saved notes", systemImage: "note.text", description: Text("Use Voice and meeting notes → Review & save notes after reviewing your captured session."))
                }
            }
            HStack {
                Text(model.notice ?? "Notes and project links stay on this Mac.").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                if model.meetingNotesUndo != nil { Button("Undo notes change", action: model.undoReviewedMeetingNote) }
                if model.organizationUndo != nil { Button("Undo organization", action: model.undoOrganization) }
            }
        }.padding(22).frame(minWidth: 650, idealWidth: 780, minHeight: 480, idealHeight: 600)
        .sheet(item: $model.notesCleanup) { NativeNotesCleanupView(model: model, session: $0) }
        .sheet(item: $model.notesRestore) { NativeNotesRestoreView(model: model, session: $0) }
        .onAppear { model.reloadLocal(); if model.selectedMeetingNoteID == nil { model.selectedMeetingNoteID = model.savedMeetingNotes.first?.id } }
    }
}

private struct NativeSavedNoteDetail: View {
    @ObservedObject var model: NativeWorkflowModel
    let note: SavedMeetingNote
    @NotesViewState private var title = ""
    @NotesViewState private var summary = ""
    @NotesViewState private var baseline: SavedMeetingNote?
    private var hasEdits: Bool { title != note.title || summary != note.summary }
    private var itemID: String { "note:"+note.id.uuidString }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TextField("Meeting title", text: $title).font(.headline).textFieldStyle(.roundedBorder)
                Text(note.createdAt.formatted(date: .abbreviated, time: .shortened)+" · "+note.processingCoverage).font(.caption).foregroundStyle(.secondary)
                ForEach(note.captureWarnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
                Text("Reviewed summary").font(.headline)
                TextEditor(text: $summary).frame(minHeight: 140).border(.quaternary)
                NativeProjectPicker(model: model, selection: Binding(get: { model.context(itemID).projectID }, set: { model.linkProject($0, to: itemID) }))
                HStack {
                    Button("Save edits", action: save).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Reset fields") { baseline = note; title = note.title; summary = note.summary }.disabled(!hasEdits)
                    Button("Copy notes") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(markdown, forType: .string) }
                    if let item = model.workItems.first(where: { $0.id == itemID }) { Button("Make current focus") { model.focus(item) } }
                }
                HStack {
                    Button("Export saved summary…") { model.exportReviewedNotes([note], markdown: true) }.disabled(hasEdits)
                    Button("Delete saved note…", role: .destructive) { model.notesCleanup = .init(notes: [note], reason: "This one saved note. Tasks and project context remain separate.") }.disabled(hasEdits)
                }
                if hasEdits { Text("Save edits or reset fields before exporting/deleting the saved version.").font(.caption).foregroundStyle(.secondary) }
                DisclosureGroup("Original AI section notes · review against your session") {
                    Text(note.sectionNotes.joined(separator: "\n\n")).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                }
                if !note.acceptedTaskIDs.isEmpty {
                    Text("Accepted tasks").font(.headline)
                    ForEach(model.tasks.filter { note.acceptedTaskIDs.contains($0.id) }) { task in
                        Button { model.pendingMeetingNoteTaskID = task.id; model.meetingNotesPresented = false } label: { Label(task.title, systemImage: task.state == .completed ? "checkmark.circle" : "circle") }.buttonStyle(.link)
                    }
                    Text("This records tasks accepted before the notes were saved. Other tasks and provider completion are not inferred.").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.leading, 14).frame(maxWidth: .infinity, alignment: .leading)
        }.onAppear { baseline = note; title = note.title; summary = note.summary }
    }
    private func save() {
        guard var value = baseline else { return }
        value.title = title.trimmingCharacters(in: .whitespacesAndNewlines); value.summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        model.saveReviewedMeetingNote(value, expected: baseline)
        if model.meetingNotesError == nil { baseline = value }
    }
    private var markdown: String {
        "# "+title+"\n\n"+note.createdAt.formatted(date: .abbreviated, time: .shortened)+"\n"+note.processingCoverage+"\n\n"+summary+"\n\n"+(note.captureWarnings.isEmpty ? "" : "Coverage warnings\n"+note.captureWarnings.joined(separator: "\n")+"\n\n")+note.sectionNotes.joined(separator: "\n\n")
    }
}
