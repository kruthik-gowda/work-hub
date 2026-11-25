import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WorkHubCore

private typealias RecoveryViewState<Value> = SwiftUI.State<Value>
@MainActor
final class NotesCleanupSession: ObservableObject, Identifiable {
    let id = UUID()
    let notes: [SavedMeetingNote]
    let reason: String
    @Published var selected: Set<UUID>
    @Published var error: String?
    init(notes: [SavedMeetingNote], reason: String) { self.notes = notes; self.reason = reason; selected = Set(notes.map(\.id)) }
}
@MainActor
final class NotesRestoreSession: ObservableObject, Identifiable {
    let id = UUID()
    let preview: MeetingNotesRestorePreview
    @Published var choices: [UUID: MeetingNoteRestoreMode]
    @Published var error: String?
    init(preview: MeetingNotesRestorePreview) { self.preview = preview; choices = Dictionary(uniqueKeysWithValues: preview.incoming.map { ($0.id, preview.defaultMode(for: $0)) }) }
    var changedCount: Int { choices.values.filter { $0 != .keep }.count }
}
struct NativeNotesCleanupView: View {
    @ObservedObject var model: NativeWorkflowModel
    @ObservedObject var session: NotesCleanupSession
    @RecoveryViewState private var confirming = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Review saved-note deletion").font(.title2).fontWeight(.semibold)
            Text(session.reason).font(.callout).foregroundStyle(.secondary)
            Text("Only the exact selected saved notes are removed. Accepted tasks, projects, local context and account access remain. Pending waits on deleted notes stop; restoring the notes can make them active again. Undo is guarded against newer edits.").font(.callout).fixedSize(horizontal: false, vertical: true)
            if session.notes.isEmpty { ContentUnavailableView("No notes match", systemImage: "checkmark.circle", description: Text("Nothing will be deleted. Retention is a preview, not automatic cleanup.")) }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(session.notes) { note in
                        Toggle(isOn: Binding(get: { session.selected.contains(note.id) }, set: { selected in if selected { session.selected.insert(note.id) } else { session.selected.remove(note.id) } })) {
                            VStack(alignment: .leading, spacing: 4) { Text(note.title); Text(note.createdAt, style: .date).font(.caption).foregroundStyle(.secondary); Text(String(note.summary.prefix(240))).font(.caption).foregroundStyle(.secondary) }
                        }.toggleStyle(.checkbox)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if let error = session.error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Button("Back up selected…") { model.exportReviewedNotes(session.notes.filter { session.selected.contains($0.id) }, markdown: false) }.disabled(session.selected.isEmpty)
                Spacer(); Button("Cancel") { model.notesCleanup = nil }.keyboardShortcut(.cancelAction)
                Button("Delete selected notes…", role: .destructive) { confirming = true }.disabled(session.selected.isEmpty)
            }
        }.padding(22).frame(minWidth: 520, idealWidth: 620, minHeight: 360, idealHeight: 500)
            .alert("Delete \(session.selected.count) saved notes?", isPresented: $confirming) {
                Button("Cancel", role: .cancel) {}
                Button("Delete selected notes", role: .destructive) { model.commitNotesCleanup(session) }
            } message: { Text("This removes reviewed summaries, section notes and coverage warnings from this Mac's notes store. It does not delete tasks, projects or provider data. Export a backup first if you want a copy beyond guarded Undo.") }
    }
}
struct NativeNotesRestoreView: View {
    @ObservedObject var model: NativeWorkflowModel
    @ObservedObject var session: NotesRestoreSession
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Review notes to restore").font(.title2).fontWeight(.semibold)
            Text("\(session.preview.incoming.count) incoming notes · existing conflicts stay unchanged by default. Inspect each summary before choosing a copy or replacement. This restores notes only; it does not create tasks, reconnect accounts or recover audio/transcripts.").font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(session.preview.incoming) { note in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(note.title).font(.headline); Text(note.createdAt, style: .date).font(.caption).foregroundStyle(.secondary)
                            DisclosureGroup("Incoming reviewed summary") { Text(note.summary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                            if let current = session.preview.current.first(where: { $0.id == note.id }) {
                                if session.preview.isConflict(note) {
                                    Label("Same identity, different saved content", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                                    DisclosureGroup("Current summary to keep or replace") { Text(current.summary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                                } else { Text("Identical saved note · kept without duplication.").font(.caption).foregroundStyle(.secondary) }
                            }
                            let missing = note.acceptedTaskIDs.filter { id in !model.tasks.contains(where: { $0.id == id }) }.count
                            if missing > 0 { Text("\(missing) referenced tasks are unavailable on this Mac. No task or completion is inferred.").font(.caption).foregroundStyle(.secondary) }
                            Picker("Restore choice", selection: Binding(get: { session.choices[note.id] ?? .keep }, set: { session.choices[note.id] = $0 })) {
                                Text("Keep this Mac unchanged").tag(MeetingNoteRestoreMode.keep)
                                if !session.preview.current.contains(where: { $0.id == note.id }) { Text("Add new note").tag(MeetingNoteRestoreMode.add) }
                                if session.preview.isConflict(note) { Text("Add as separate copy").tag(MeetingNoteRestoreMode.copy); Text("Replace this saved note").tag(MeetingNoteRestoreMode.replace) }
                            }
                            Divider()
                        }
                    }
                }
            }
            if let error = session.error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack { Text("\(session.changedCount) selected changes · notes cap: 200").font(.caption).foregroundStyle(.secondary); Spacer(); Button("Cancel") { model.notesRestore = nil }.keyboardShortcut(.cancelAction); Button("Restore selected notes") { model.commitNotesRestore(session) }.keyboardShortcut(.defaultAction).disabled(session.changedCount == 0) }
        }.padding(22).frame(minWidth: 530, idealWidth: 650, minHeight: 380, idealHeight: 540)
    }
}

extension NativeWorkflowModel {
    func reviewNotesRetention() {
        do {
            let policy = MeetingNotesRetentionPreferences.load(from: defaults)
            guard let cutoff = policy.cutoff() else { notice = "Reviewed notes are kept until you explicitly delete them. Choose a retention preview in Settings, or delete an individual saved note."; return }
            notesCleanup = .init(notes: try notesStore.removalPreview(olderThan: cutoff), reason: "Saved more than \(policy.days) days ago. Oldest saved notes are shown first; changing retention deletes nothing.")
        } catch { meetingNotesError = error.localizedDescription }
    }
    func commitNotesCleanup(_ session: NotesCleanupSession) {
        guard notesCleanup?.id == session.id else { return }
        do {
            meetingNotesUndo = try notesStore.remove(expected: session.notes.filter { session.selected.contains($0.id) })
            notesCleanup = nil; reloadLocal()
            if !savedMeetingNotes.contains(where: { $0.id == selectedMeetingNoteID }) { selectedMeetingNoteID = savedMeetingNotes.first?.id }
            notice = "Selected notes deleted. Tasks/projects were kept; guarded Undo is available."
            onWorkbenchChanged()
        } catch { session.error = error.localizedDescription }
    }
    func commitNotesRestore(_ session: NotesRestoreSession) {
        guard notesRestore?.id == session.id else { return }
        do {
            meetingNotesUndo = try notesStore.restore(session.preview, choices: session.choices)
            notesRestore = nil; reloadLocal(); notice = "Reviewed notes restored locally. No task, account or provider data was changed."
            onWorkbenchChanged()
        } catch { session.error = error.localizedDescription }
    }
    func chooseReviewedNotesRestore() {
        guard allowExternalInteraction("notes file import") else { return }
        let panel = NSOpenPanel(); panel.title = "Choose a reviewed-notes JSON backup"; panel.allowedContentTypes = [.json]; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 8_000_000 else { throw MeetingNotesStoreError.invalid }
            notesRestore = .init(preview: try notesStore.restorePreview(archive: Data(contentsOf: file)))
        } catch { meetingNotesError = error.localizedDescription }
    }
    func exportReviewedNotes(_ expected: [SavedMeetingNote], markdown: Bool) {
        guard allowExternalInteraction("notes file export") else { return }
        guard !expected.isEmpty, !markdown || expected.count == 1 else { return }
        let panel = NSSavePanel(); panel.title = markdown ? "Export saved reviewed summary" : "Back up selected saved notes"
        panel.allowedContentTypes = markdown ? [.plainText] : [.json]
        panel.nameFieldStringValue = markdown ? "Work Hub Reviewed Notes.md" : "Work Hub Notes Backup.json"
        panel.message = markdown ? "Saved summary and coverage warnings only. Audio, full transcript and AI section notes are excluded." : "Includes reviewed summaries, original AI section notes, coverage warnings and accepted-task references. No tasks, projects, raw transcript, audio or credentials are exported. Save current edits first."
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            let archive = try notesStore.archiveData(expected: expected)
            let data = markdown ? ReviewedLocalDataExport.markdown(try MeetingNotesStore.readArchive(archive).notes[0]) : archive
            try ReviewedLocalDataExport.write(data, to: file, forbiddenDirectory: notesStore.fileURL.deletingLastPathComponent())
            notice = markdown ? "Saved reviewed summary exported. No raw capture was included." : "Saved notes backed up. Keep the file in a location you choose; Work Hub does not encrypt or upload it."
        } catch { meetingNotesError = error.localizedDescription }
    }
}
