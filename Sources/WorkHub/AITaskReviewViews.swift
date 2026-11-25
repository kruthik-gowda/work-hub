import SwiftUI
import WorkHubCore

private typealias DraftViewState<Value> = SwiftUI.State<Value>

struct AITaskReviewRow: Identifiable, Equatable {
    let id = UUID()
    var selected = true
    var title: String
    var detail: String
    var priority: DailyTaskDraft.Priority
    var category: DailyTaskCategory
    var sourceRefs: [String]
    var projectID: UUID?
    var projectReason: String?
    var actionReason: String?
    var draft: DailyTaskDraft { .init(title: title, detail: detail, priority: priority, category: category, sourceRefs: sourceRefs) }
}
@MainActor
final class AITaskReviewSession: ObservableObject, Identifiable {
    let id = UUID()
    let context: TaskDraftContext
    let runner: String
    let model: String
    var currentState: (() throws -> TaskDraftContext.State)?
    var coverage: String?
    var verification: (() async throws -> Void)?
    var saveOperation: Task<Void, Never>?
    @Published var saving = false
    func cancelSave() { saveOperation?.cancel(); saveOperation = nil; saving = false }
    @Published var rows: [AITaskReviewRow]
    @Published var error: String?
    init(drafts: [DailyTaskDraft], context: TaskDraftContext, runner: String, model: String, project: (TaskDraftEvidence) -> UUID?) {
        self.context = context; self.runner = runner; self.model = model
        rows = drafts.map { draft in
            let projects = Set(context.evidence.filter { draft.sourceRefs.contains($0.reference) }.compactMap(project))
            return .init(title: draft.title, detail: draft.detail, priority: draft.priority, category: draft.category, sourceRefs: draft.sourceRefs, projectID: projects.count == 1 ? projects.first : nil)
        }
    }
}
struct NativeAITaskReviewView: View {
    @ObservedObject var model: NativeWorkflowModel
    @ObservedObject var session: AITaskReviewSession
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(session.coverage == nil ? "Review your local AI plan" : "Review Slack task suggestions").font(.title2).fontWeight(.semibold)
            Text(session.runner+" · edit each commitment and review its evidence/project. Suggested links are not proof of ownership, urgency or correctness. Only selected tasks are saved.").font(.callout).foregroundStyle(.secondary)
            if let coverage = session.coverage { DisclosureGroup("Partial Slack sample · coverage & limits") { Text(coverage).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }
            ScrollView {
                VStack(spacing: 16) {
                    ForEach($session.rows) { $row in
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle("Add this task to Today", isOn: $row.selected).toggleStyle(.checkbox)
                            TextField("Task title", text: $row.title).textFieldStyle(.roundedBorder)
                            TextField("Task detail", text: $row.detail, axis: .vertical).lineLimit(2...4).textFieldStyle(.roundedBorder)
                            HStack {
                                Picker("Priority", selection: $row.priority) { ForEach([DailyTaskDraft.Priority.routine, .normal, .high, .urgent], id: \.rawValue) { Text($0.displayLabel).tag($0) } }
                                Picker("Category", selection: $row.category) { ForEach(DailyTaskCategory.allCases, id: \.rawValue) { Text($0.displayName).tag($0) } }
                            }
                            NativeProjectPicker(model: model, selection: $row.projectID)
                            if let reason = row.actionReason { Label(reason, systemImage: "checkmark.shield").font(.caption).foregroundStyle(.secondary) }
                            if let reason = row.projectReason { Text(reason+" · suggested from source text; choose the project before saving.").font(.caption).foregroundStyle(.secondary) }
                            Text("Evidence to retain").font(.subheadline).fontWeight(.semibold)
                            if row.sourceRefs.isEmpty { Text("No source link selected. The task remains your reviewed local commitment.").font(.caption).foregroundStyle(.secondary) }
                            ForEach(row.sourceRefs, id: \.self) { reference in
                                HStack(alignment: .top) {
                                    if let evidence = session.context.evidence.first(where: { $0.reference == reference }) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(reference+" · "+evidence.sourceLabel).font(.caption).fontWeight(.semibold)
                                            Text(evidence.title).font(.callout).lineLimit(3).textSelection(.enabled)
                                            if evidence.kind != .meeting, evidence.evidenceURL != nil { Button("Inspect source") { model.inspectDraftEvidence(evidence) }.font(.caption) }
                                        }
                                    } else { Label("Unknown reference "+reference+". Remove it or choose listed evidence.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
                                    Spacer(minLength: 8)
                                    Button { row.sourceRefs.removeAll { $0 == reference } } label: { Image(systemName: "xmark.circle") }.buttonStyle(.borderless).accessibilityLabel("Remove evidence "+reference)
                                }
                            }
                            if row.sourceRefs.count < 3 && !session.context.evidence.isEmpty {
                                Picker("Add evidence", selection: Binding(get: { "" }, set: { reference in if !reference.isEmpty && !row.sourceRefs.contains(reference) { row.sourceRefs.append(reference) } })) {
                                    Text("Choose selected context…").tag("")
                                    ForEach(session.context.evidence.filter { !row.sourceRefs.contains($0.reference) }) { evidence in Text(evidence.reference+" · "+String(evidence.title.prefix(90))).tag(evidence.reference) }
                                }
                            }
                            Text("\(row.title.count)/120 title · \(row.detail.count)/240 detail · up to 3 evidence links. Removing a link preserves the task text.").font(.caption).foregroundStyle(.secondary)
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }.disabled(session.saving)
            if let error = session.error { Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack { if session.saving { ProgressView().controlSize(.small); Text("Rechecking current Jira status…").font(.caption) } else { Text("Source accounts and scopes are unchanged.").font(.caption).foregroundStyle(.secondary) }; Spacer(); Button("Discard") { session.cancelSave(); model.aiDraftReview = nil }.keyboardShortcut(.cancelAction); Button("Add selected to Today") { model.commitAITaskReview(session) }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(session.saving || !session.rows.contains(where: \.selected)) }
        }.padding(22).frame(minWidth: 500, idealWidth: 620, maxWidth: 760, minHeight: 380, idealHeight: 540, maxHeight: 680).onDisappear { session.cancelSave() }
    }
}

extension NativeWorkflowModel {
    func presentAITaskReview(_ drafts: [DailyTaskDraft], context: TaskDraftContext, runner: String, model: String, currentState: (() throws -> TaskDraftContext.State)? = nil, coverage: String? = nil) {
        let unique = DailyTaskStore.uniqueAIDrafts(drafts, against: tasks)
        guard !unique.isEmpty else { notice = drafts.isEmpty ? "The local model suggested no tasks. Refine your focus or context." : "All drafts match open tasks. No duplicate task was added."; return }
        aiDraftReview = AITaskReviewSession(drafts: unique, context: context, runner: runner, model: model, project: { evidence in evidence.workItemID.flatMap { self.context($0).projectID } })
        aiDraftReview?.currentState = currentState
        aiDraftReview?.coverage = coverage
        if coverage != nil, let session = aiDraftReview {
            for index in session.rows.indices {
                // Discovery does not preselect commitments. Project matching is
                // deterministic from the original source, not model prose.
                session.rows[index].selected = false
                let text = context.evidence.filter { session.rows[index].sourceRefs.contains($0.reference) }.map(\.title).joined(separator: " ")
                let matches = activeProjects.compactMap { project -> (UUID, String)? in ProjectMatch.evidence(project: project, text: text).map { (project.id, $0) } }
                if matches.count == 1 { session.rows[index].projectID = matches[0].0; session.rows[index].projectReason = matches[0].1 }
                else { session.rows[index].projectID = nil; session.rows[index].projectReason = matches.isEmpty ? "No clear project match. Leave unassigned or choose one" : "Multiple projects match. Choose one or leave unassigned" }
            }
        }
    }
    func commitAITaskReview(_ session: AITaskReviewSession) {
        guard aiDraftReview?.id == session.id, !session.saving else { return }
        if let verification = session.verification {
            let expectedRows = session.rows
            session.saving = true; session.error = nil
            session.saveOperation = Task { [weak self, weak session] in
                guard let self, let session else { return }; defer { session.saving = false }
                do {
                    try await verification(); try Task.checkCancellation()
                    guard self.aiDraftReview?.id == session.id, session.rows == expectedRows else { throw TaskDraftEvidenceError.changed }
                    self.commitVerifiedAITaskReview(session)
                } catch { if !(error is CancellationError) { session.error = error.localizedDescription } }
            }
        } else { commitVerifiedAITaskReview(session) }
    }
    private func commitVerifiedAITaskReview(_ session: AITaskReviewSession) {
        guard aiDraftReview?.id == session.id else { return }
        do {
            let current = try session.currentState?() ?? currentTaskDraftContext()
            let rows = session.rows.filter(\.selected)
            guard !rows.isEmpty, rows.allSatisfy({ row in row.projectID.map { id in activeProjects.contains { $0.id == id } } ?? true }) else { throw TaskDraftEvidenceError.changed }
            if session.coverage != nil, rows.contains(where: { $0.sourceRefs.isEmpty }) { throw TaskDraftEvidenceError.unknownReference }
            let reviewed = try rows.map { try session.context.reviewed($0.draft, current: current) }
            let inserted = try taskStore.addReviewedAIDrafts(reviewed, model: session.model, runner: session.runner)
            do {
                let links = inserted.compactMap { task -> (DailyTask, UUID)? in
                    guard let project = rows.first(where: { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == task.title })?.projectID else { return nil }
                    return (task, project)
                }
                if !links.isEmpty {
                    let undo = try organizationStore.change { doc in
                        for (task, project) in links {
                            guard doc.projects.contains(where: { $0.id == project && !$0.archived }) else { throw TaskDraftEvidenceError.changed }
                            let key = Self.taskKey(task.id); var value = doc.contexts[key] ?? .init()
                            value.projectID = project; value.recordChange("Linked reviewed AI task to chosen project"); doc.contexts[key] = value
                        }
                    }
                    if let previous = organizationUndo { organizationUndoHistory.append(previous); organizationUndoHistory = Array(organizationUndoHistory.suffix(19)) }
                    organizationUndo = undo
                }
            } catch {
                let linkError = error
                do { for task in inserted.reversed() { try taskStore.undoInsertion(task) } }
                catch { reloadLocal(); throw ReviewedTaskLinkError.partial }
                throw linkError
            }
            reloadLocal(); aiDraftReview = nil; page = .overview
            notice = "\(inserted.count) reviewed AI tasks added with selected evidence. Source actions were not performed."
            onWorkbenchChanged()
        } catch { session.error = error.localizedDescription }
    }
    func inspectDraftEvidence(_ evidence: TaskDraftEvidence) {
        if let id = evidence.workItemID, let entry = attention.first(where: { Self.sourceKey($0.id) == id }) { openAttention(entry) }
        else if let url = evidence.evidenceURL { open(url) }
    }
}

private enum ReviewedTaskLinkError: LocalizedError {
    case partial
    var errorDescription: String? { "The project link failed and a new task could not be rolled back. Review Today before retrying; existing tasks were not removed." }
}

struct NativeTaskProvenanceView: View {
    @ObservedObject var model: NativeWorkflowModel
    let task: DailyTask
    @DraftViewState private var presented = false
    var body: some View {
        if let provenance = task.aiProvenance {
            Button { presented = true } label: { Label("AI draft & evidence (\(provenance.evidence.count))", systemImage: "link") }
                .popover(isPresented: $presented) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Reviewed AI draft").font(.headline)
                            Text(provenance.runner+" · "+provenance.model).font(.caption).foregroundStyle(.secondary)
                            Text(provenance.reviewedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                            Text("These are the sources you selected when saving. They do not establish current source state or that an action was performed.").font(.callout).foregroundStyle(.secondary)
                            if provenance.evidence.isEmpty { Text("No evidence links were selected.") }
                            ForEach(provenance.evidence) { evidence in
                                Divider(); Text(evidence.sourceLabel).font(.subheadline).fontWeight(.semibold); Text(evidence.title).textSelection(.enabled)
                                if evidence.evidenceURL != nil { Button("Inspect source") { model.inspectDraftEvidence(evidence) } }
                                if evidence.kind == .meeting { Text("Saved meeting context. Open Calendar to check its current occurrence; this is not attendance or a join confirmation.").font(.caption).foregroundStyle(.secondary) }
                            }
                        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(width: 390, height: min(440, CGFloat(200+provenance.evidence.count*100)))
                }
        }
    }
}
