import Foundation
import SwiftUI
import WorkHubCore

@MainActor
final class LocalAgentSession: ObservableObject, Identifiable {
    let id = UUID()
    private unowned let owner: NativeWorkflowModel
    let setup: LocalModelSetup
    var transport: LocalModelHTTP.Transport = LocalModelHTTP.read
    @Published var question: String { didSet { if question != oldValue { invalidateInput() } } }
    @Published var modelID = "" { didSet { if modelID != oldValue { invalidateInput() } } }
    @Published var includeReviews = false { didSet { if includeReviews != oldValue { invalidateInput() } } }
    private func invalidateInput() { generation = UUID(); operation?.cancel(); busy = false; context = nil; preview = ""; proposals = []; selectedIndex = nil; explanation = ""; status = "Request/model selection changed. Review the exact input again." }
    @Published var preview = ""
    @Published var explanation = ""
    @Published var proposals: [LocalWorkAssistantProposal] = []
    @Published var applied = Set<UUID>()
    @Published var selectedIndex: Int?
    @Published var changePreview = ""
    @Published var busy = false
    @Published var status = "Local work only. This planner has no provider-reading or posting tools; use the main chat's selected-source reads for work questions."
    private var context: LocalAgentPlan.Context?
    private var reviewedQuestion = ""
    private var reviewedModel = ""
    private var operation: Task<Void,Never>?
    private var generation = UUID()
    init(owner: NativeWorkflowModel, question: String, setup: LocalModelSetup = .shared) { self.owner = owner; self.question = question; self.setup = setup }
    func cancel() { generation = UUID(); operation?.cancel(); busy = false; selectedIndex = nil; changePreview = ""; status = "Stopped. No pending change was applied." }
    func prepare() {
        guard !busy else { return }
        do {
            guard setup.models.contains(where:{ $0.id == modelID }) else { throw LocalModelError.unavailable }
            let value = try LocalAgentPlan.context(question:question,snapshot:owner.workbenchSnapshot(),includeReviewMetadata:includeReviews)
            context = value; reviewedQuestion = question; reviewedModel = modelID; preview = LocalAgentPlan.instructions+"\n"+value.prompt; proposals = []; selectedIndex = nil; explanation = ""
            status = "Review this exact input, then Generate proposals. Nothing is sent until you choose Generate."
        } catch { status = error.localizedDescription; context = nil; preview = "" }
    }
    func generate() {
        guard !busy, let context, question == reviewedQuestion, modelID == reviewedModel, includeReviews == context.includesReviews, let model = setup.models.first(where:{ $0.id == modelID }) else { status = "Choose a local model and review the current request/input again."; return }
        selectedIndex = nil; changePreview = ""; proposals = []; explanation = ""
        busy = true; let expected = UUID(); generation = expected
        operation = Task { [weak self] in
            guard let self else { return }; defer { if self.generation == expected { self.busy = false } }
            do {
                guard try LocalAgentPlan.fingerprint(self.owner.workbenchSnapshot()) == context.fingerprint else { throw WorkbenchCommandError.targetChanged }
                let content = try await OllamaMeetingReasoner.completion(model:model,prompt:context.prompt,system:LocalAgentPlan.instructions,using:self.transport)
                try Task.checkCancellation()
                guard self.generation == expected, self.question == self.reviewedQuestion, self.modelID == self.reviewedModel, self.includeReviews == context.includesReviews else { throw WorkbenchCommandError.targetChanged }
                let snapshot = try self.owner.workbenchSnapshot()
                let plan = try LocalAgentPlan.parse(content,question:self.reviewedQuestion,context:context,snapshot:snapshot,modelIdentity:model.id)
                self.proposals = try plan.commands.map { try LocalWorkAssistantActionParser.workbenchProposal($0,snapshot:snapshot) }
                self.explanation = plan.explanation; self.status = "Proposed only. Review and approve each change separately; approvals expire after five minutes. Local completions are not provider completion."
            } catch { guard self.generation == expected else { return }; self.proposals = []; self.status = error.localizedDescription }
        }
    }
    func review(_ index: Int) {
        guard proposals.indices.contains(index), !busy else { return }
        do {
            let proposal = proposals[index]
            guard !applied.contains(proposal.id), case .workbench(let command) = proposal.action,
                  try owner.workbenchSnapshot().fingerprint(for:command) == proposal.targetFingerprint else { throw WorkbenchCommandError.targetChanged }
            changePreview = owner.workbenchPreview(command); selectedIndex = index
        } catch { status = error.localizedDescription }
    }
    func applyReviewed() {
        guard let index = selectedIndex, proposals.indices.contains(index), !busy else { return }
        do {
            let proposal = proposals[index]; try owner.executeWorkbench(proposal,approval:proposal.approve())
            applied.insert(proposal.id); selectedIndex = nil; status = "Approved local change saved. Review other proposals individually; no provider state changed."
        } catch { status = error.localizedDescription }
    }
}
extension NativeWorkflowModel {
    func openLocalAgent(_ question: String) {
        guard !isFixture, canOpenSettingsWindow else { notice = "Finish the current editor. Model planning is disabled in synthetic fixtures."; return }
        localAgentSession = LocalAgentSession(owner:self,question:question); showDashboardWindow()
    }
}
struct NativeLocalAgentPlan: View {
    @ObservedObject var session: LocalAgentSession
    @ObservedObject private var setup: LocalModelSetup
    @Environment(\.dismiss) private var dismiss
    init(session: LocalAgentSession) { self.session = session; setup = session.setup }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Plan local changes").font(.title2)
            Text("Describe the outcome naturally. Work Hub can propose tasks, projects, preserved work steps, focus, follow-ups and local review drafts/state. Every saved change needs your review and approval.").font(.callout).foregroundStyle(.secondary)
            TextEditor(text:$session.question).frame(height:80).border(.quaternary).disabled(session.busy)
            HStack { Picker("Local model",selection:$session.modelID) { Text("Choose installed model…").tag(""); ForEach(setup.models) { Text($0.name+" · "+$0.digest.prefix(8)).tag($0.id) } }; Button("Check models",action:setup.checkOllama) }.disabled(session.busy)
            Text("Local model setup: "+setup.status).font(.caption).foregroundStyle(.secondary)
            Text("JSON is validated by Work Hub. If this local runtime cannot constrain JSON, one same-model compatibility retry is allowed; no backend changes.").font(.caption).foregroundStyle(.secondary)
            if setup.models.isEmpty { Text("Install a free model in Settings → Local models first, then return here and choose Check models.").font(.caption) }
            Toggle("Include loaded MR titles for local review commands",isOn:$session.includeReviews).disabled(session.busy)
            Text("Off by default. This includes a bounded loaded title/commit sample, not code, comments or a fresh provider check.").font(.caption).foregroundStyle(.secondary)
            Button("Review exact model input",action:session.prepare).disabled(session.busy)
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    if !session.preview.isEmpty { DisclosureGroup("Exact local model input · partial catalogue") { Text(session.preview).font(.system(.caption,design:.monospaced)).textSelection(.enabled) } }
                    if !session.explanation.isEmpty { Text("Model suggestion · no changes applied automatically").font(.caption).foregroundStyle(.secondary); Text(session.explanation).textSelection(.enabled) }
                    ForEach(Array(session.proposals.enumerated()),id: \.element.id) { index,proposal in
                        HStack { Text("Proposal \(index+1)"); Spacer(); Button(session.applied.contains(proposal.id) ? "Applied" : "Review change…") { session.review(index) }.disabled(session.applied.contains(proposal.id) || session.busy) }
                    }
                    if session.selectedIndex != nil {
                        Text("Exact current local change").font(.headline)
                        Text(session.changePreview).textSelection(.enabled)
                        HStack { Button("Cancel change") { session.selectedIndex = nil }; Button("Approve this local change",action:session.applyReviewed).buttonStyle(.borderedProminent) }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            Text(session.status).font(.caption).foregroundStyle(.secondary)
            HStack { Button("Generate proposals",action:session.generate).disabled(session.busy || session.preview.isEmpty); if session.busy { ProgressView().controlSize(.small); Button("Stop",action:session.cancel) }; Spacer(); Button("Done") { session.cancel(); dismiss() } }
        }.padding(22).frame(minWidth:600,idealWidth:720,minHeight:560).onDisappear { session.cancel() }
    }
}
