import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WorkHubCore

private typealias WorkRecoveryState<Value> = SwiftUI.State<Value>
@MainActor
final class WorkRecoverySession: ObservableObject, Identifiable {
    let id = UUID()
    let archive: Data
    let preview: LocalWorkRestorePreview
    @Published var mode = LocalWorkRestoreMode.merge
    @Published var selected: Set<String>
    @Published var acknowledgeReplacement = false
    @Published var finishedEdits = false
    @Published var error: String?
    init(archive: Data, preview: LocalWorkRestorePreview) {
        self.archive = archive; self.preview = preview; selected = preview.defaultSelection
    }
    var canApply: Bool {
        finishedEdits && (mode == .replace ? acknowledgeReplacement && preview.replacementFileCount > 0 : !preview.unreadableCurrent && !preview.requiresJournalReplacement && !selected.isEmpty)
    }
}

struct NativeWorkRecoveryView: View {
    @ObservedObject var model: NativeWorkflowModel
    @ObservedObject var session: WorkRecoverySession
    @WorkRecoveryState private var query = ""
    @WorkRecoveryState private var confirming = false
    private var rows: [LocalWorkRestoreRow] { session.preview.rows.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.key.localizedCaseInsensitiveContains(query) || $0.kind.rawValue.localizedCaseInsensitiveContains(query) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review local work recovery").font(.title2).fontWeight(.semibold)
            Text("Backup saved "+session.preview.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.callout).foregroundStyle(.secondary)
            Picker("How to recover", selection: $session.mode) { Text("Merge selected records").tag(LocalWorkRestoreMode.merge); Text("Restore complete backup").tag(LocalWorkRestoreMode.replace) }.pickerStyle(.segmented)
            Text(session.mode == .merge ? "New records are selected. Existing/conflicting records stay current unless you explicitly choose the backup. Related projects and dependencies must fit together." : "This replaces the five local work sections. Newer local records absent from the backup will be removed. Accounts and preferences stay as they are. A guarded rollback is kept on this Mac.").font(.callout).fixedSize(horizontal: false, vertical: true)
            if session.preview.unreadableCurrent { Label("Some current files cannot be read. Merge is unavailable; export a rescue backup before choosing complete restore.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
            if session.preview.requiresJournalReplacement { Label("An interrupted journal needs explicit recovery. Complete restore preserves that journal separately, then applies this reviewed backup.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
            if session.preview.isRescueArchive { Text("This rescue capture was made with interrupted recovery or unreadable local files. Review all records; it is not a claim of an earlier consistent snapshot.").font(.caption).foregroundStyle(.orange) }
            if session.preview.detachedCalendarReferences > 0 { Text("\(session.preview.detachedCalendarReferences) legacy Calendar reference(s) will be retained as unavailable links because their account binding cannot be verified. Text and local work remain; choices cannot attach to another account's meetings.").font(.caption).foregroundStyle(.secondary) }
            HStack {
                TextField("Find a record", text: $query).textFieldStyle(.roundedBorder)
                if session.mode == .merge {
                    Button("New only") { session.selected = session.preview.defaultSelection }
                    Button("Keep all current") { session.selected = [] }
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if rows.isEmpty { Text("No matching changed records.").foregroundStyle(.secondary) }
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .top) {
                                if session.mode == .merge { Toggle("Use backup for "+row.title, isOn: Binding(get: { session.selected.contains(row.id) }, set: { if $0 { session.selected.insert(row.id) } else { session.selected.remove(row.id) } })).labelsHidden().toggleStyle(.checkbox) }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(row.title).fontWeight(.medium)
                                    Text(row.kind.displayName+" · "+(session.preview.unreadableCurrent ? "Current record comparison unavailable" : row.isConflict ? "Different saved record · keep current by default" : "New record from backup")).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            DisclosureGroup("Compare record") {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Current").font(.headline)
                                    Text(row.current ?? "No current record, or current section is unreadable.").textSelection(.enabled)
                                    Text("Backup").font(.headline)
                                    Text(row.incoming).textSelection(.enabled)
                                    DisclosureGroup("Stored identities and evidence metadata") {
                                        Text("Current\n"+(row.currentMetadata ?? "None")+"\n\nBackup\n"+row.incomingMetadata).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                    }
                                }.font(.callout).padding(.top, 8)
                            }
                            Divider()
                        }
                    }
                    if session.mode == .replace {
                        Text(session.preview.unreadableCurrent ? "Unreadable current records cannot be counted; complete restore replaces their sections in full." : "\(session.preview.removedRows.count) current record(s) absent from the backup").font(.headline)
                        ForEach(session.preview.removedRows) { row in
                            DisclosureGroup("Remove · "+row.kind.displayName+" · "+row.title) { Text(row.incoming).font(.callout).textSelection(.enabled) }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Toggle("I have finished unsaved edits; applying recovery resets open local editors and pending suggestions.", isOn: $session.finishedEdits).font(.caption)
            if session.mode == .replace { Toggle(session.preview.unreadableCurrent ? "Replace \(session.preview.replacementFileCount) file section(s); the unreadable current record count is unknown." : "Replace \(session.preview.replacementFileCount) local file section(s), including removing \(session.preview.removedRows.count) current record(s) shown above.", isOn: $session.acknowledgeReplacement).font(.caption) }
            if let error = session.error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { model.workRecoverySession = nil }.keyboardShortcut(.cancelAction)
                Button("Back up current…", action: model.exportLocalWork)
                Button("Reload preview") { model.reviewWorkArchive(session.archive) }
                Spacer()
                Button(session.mode == .merge ? "Apply \(session.selected.count) selected records…" : "Restore complete backup…") { confirming = true }.buttonStyle(.borderedProminent).disabled(!session.canApply || model.workRecoveryBusy)
            }
        }.padding(22).frame(width: 660, height: 580)
            .confirmationDialog("Apply the reviewed local work recovery?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Apply recovery", role: .destructive) { model.commitLocalWorkRecovery(session) }
            } message: { Text("Work Hub keeps one guarded rollback and, if needed, one preserved interrupted journal. Export current work first if you want a separate backup. Source access, preferences and raw capture data are not restored.") }
    }
}

private extension LocalWorkRestoreRow.Kind {
    var displayName: String {
        switch self { case .task: "Task"; case .project: "Project"; case .context: "Context and work plan"; case .decision: "Source choice"; case .review: "Review/draft"; case .note: "Reviewed notes"; case .meeting: "Meeting choice"; case .focus: "Current focus" }
    }
}

extension NativeWorkflowModel {
    func localWorkRecoveryStore() throws -> LocalWorkRecoveryStore {
        let root = taskStore.fileURL.deletingLastPathComponent()
        let files: [LocalWorkFileKind: URL] = [.tasks: taskStore.fileURL, .workflow: workflowStore.fileURL, .organization: organizationStore.fileURL, .notes: notesStore.fileURL, .meetings: meetingStore.fileURL]
        guard files.allSatisfy({ kind, url in url.standardizedFileURL == root.appendingPathComponent(kind.filename).standardizedFileURL }) else { throw LocalWorkRecoveryError.unsafePath }
        return .init(root: root)
    }
    func refreshWorkRecoveryUndo() {
        do { workRecoveryUndo = try localWorkRecoveryStore().lastUndo(); workRecoveryError = nil }
        catch { workRecoveryError = error.localizedDescription }
    }
    func exportLocalWork() { exportLocalWork(previous: false) }
    func exportLocalWork(previous: Bool) {
        guard allowExternalInteraction("file export") else { return }
        guard !workRecoveryBusy else { return }
        prepareRecoveryIdentity(); workRecoveryBusy = true
        Task {
            defer { workRecoveryBusy = false }
            do {
                let store = try localWorkRecoveryStore(), undo = workRecoveryUndo
                let data = try await Task.detached { if previous { guard let undo else { throw LocalWorkRecoveryError.changed }; return try store.archiveBeforeLastRestore(undo) }; return try store.archiveData() }.value
                let panel = NSSavePanel(); panel.allowedContentTypes = [.json]; panel.canCreateDirectories = true
                panel.title = previous ? "Back up files before the last restore" : "Back up local work"
                panel.nameFieldStringValue = "Work Hub Local Work "+ISO8601DateFormatter().string(from: .now).replacingOccurrences(of: ":", with: "-")+".json"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try ReviewedLocalDataExport.write(data, to: url, forbiddenDirectory: store.root, maximumBytes: LocalWorkArchive.maximumBytes)
                workRecoveryError = nil; notice = "Local work backup saved. Accounts, credentials and raw recordings were excluded."
            } catch { workRecoveryError = error.localizedDescription }
        }
    }
    func importLocalWork() {
        guard allowExternalInteraction("file import") else { return }
        guard !workRecoveryBusy else { return }
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]; panel.allowsMultipleSelection = false; panel.canChooseDirectories = false; panel.resolvesAliases = false
        panel.title = "Review a local work backup"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        workRecoveryBusy = true
        Task {
            do {
                let data = try await Task.detached {
                    let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
                    let data = try handle.read(upToCount: LocalWorkArchive.maximumBytes+1) ?? Data()
                    guard data.count <= LocalWorkArchive.maximumBytes else { throw LocalWorkRecoveryError.invalid }; return data
                }.value
                workRecoveryBusy = false; reviewWorkArchive(data)
            } catch { workRecoveryBusy = false; workRecoveryError = error.localizedDescription }
        }
    }
    func reviewWorkArchive(_ data: Data) {
        guard !workRecoveryBusy else { return }
        prepareRecoveryIdentity(); workRecoveryBusy = true
        Task {
            defer { workRecoveryBusy = false }
            do {
                let store = try localWorkRecoveryStore(), preview = try await Task.detached { try store.preview(archive: data) }.value
                workRecoverySession = .init(archive: data, preview: preview); workRecoveryError = nil
            } catch { workRecoveryError = error.localizedDescription; workRecoverySession?.error = error.localizedDescription }
        }
    }
    func commitLocalWorkRecovery(_ session: WorkRecoverySession) {
        guard !consumedWorkRecoverySessions.contains(session.id) else { session.error = LocalWorkRecoveryError.changed.localizedDescription; return }
        guard session.canApply, !workRecoveryBusy, canRestoreLocalWork() else { session.error = "Stop capture and wait for local analysis to finish before changing saved work."; return }
        do {
            workRecoveryUndo = try localWorkRecoveryStore().restore(session.preview, mode: session.mode, selected: session.selected)
            consumedWorkRecoverySessions.insert(session.id)
            workRecoverySession = nil; didChangeRecoveredWork(); workRecoveryError = nil
            notice = "Reviewed local work recovery applied. Source access and preferences were kept."
        } catch { session.error = error.localizedDescription; reloadLocal(); refreshWorkRecoveryUndo() }
    }
    func didChangeRecoveredWork() {
        retainedReviewDrafts = [:]; emailDraftEditor = nil
        aiDraftReview = nil; undoTask = nil; organizationUndo = nil; organizationUndoHistory = []; suggestionUndo = nil; meetingNotesUndo = nil
        selectedProjectID = nil; captureProjectID = nil; editingProject = nil
        capturePresented = false; editingTask = nil; slackCaptureSource = nil; emailCaptureSource = nil; organizingItem = nil; projectEditorPresented = false; preparationMeeting = nil
        selectedMeetingNoteID = nil; pendingMeetingNoteTaskID = nil; notesCleanup = nil; notesRestore = nil
        error = nil; workflowError = nil; organizationError = nil; meetingNotesError = nil; meetingActionError = nil
        localWorkGeneration = UUID(); reloadLocal(); didRestoreLocalWork(); onWorkbenchChanged()
    }
    func undoLocalWorkRestore() {
        guard let undo = workRecoveryUndo, !workRecoveryBusy, canRestoreLocalWork() else { return }
        let alert = NSAlert(); alert.messageText = "Undo the last local restore?"
        alert.informativeText = "This restores the previous versions of the affected work files. New edits to those files block Undo. Finish unsaved edits first; Undo resets local editors and pending suggestions. Unaffected files and source access stay as they are."+(undo.restoresUnreadableFiles ? " Some previous files were unreadable; their local views may become unavailable again." : "")
        alert.addButton(withTitle: "Undo restore"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        commitLocalWorkUndo(undo)
    }
    func commitLocalWorkUndo(_ undo: LocalWorkRecoveryUndo) {
        guard !workRecoveryBusy, canRestoreLocalWork() else { workRecoveryError = "Stop capture and wait for analysis before Undo."; return }
        do { try localWorkRecoveryStore().undo(undo); workRecoveryUndo = nil; didChangeRecoveredWork(); workRecoveryError = nil; notice = "Local restore undone; unrelated files and source access were kept." }
        catch { workRecoveryError = error.localizedDescription }
    }
    func discardLocalWorkRollback() {
        guard let undo = workRecoveryUndo else { return }
        let alert = NSAlert(); alert.messageText = "Discard the saved rollback?"; alert.informativeText = "Current work is kept. The previous versions of affected work files will no longer be available through Undo. Back them up first if needed."
        alert.addButton(withTitle: "Discard rollback"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do { try localWorkRecoveryStore().discardUndo(undo); workRecoveryUndo = nil; workRecoveryError = nil } catch { workRecoveryError = error.localizedDescription }
    }
    func discardPreservedWorkJournal() {
        do {
            let store = try localWorkRecoveryStore()
            guard let checksum = try store.preservedJournalChecksum() else { notice = "No preserved interrupted journal is saved."; return }
            let alert = NSAlert(); alert.messageText = "Discard the preserved interrupted journal?"; alert.informativeText = "This removes the last interrupted journal preserved during explicit recovery. Current work and the last successful rollback are kept."
            alert.addButton(withTitle: "Discard preserved journal"); alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            try store.discardPreservedJournal(expectedChecksum: checksum); workRecoveryError = nil
        } catch { workRecoveryError = error.localizedDescription }
    }
}
