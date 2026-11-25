import Foundation
import SwiftUI
import WorkHubCore

@MainActor
final class LocalReviewSession: ObservableObject, Identifiable {
    let id = UUID()
    let item: NativeReviewEntry
    private unowned let owner: NativeWorkflowModel
    private let read: () async throws -> GitLabCodeContext
    private let current: () -> Bool
    let setup: LocalModelSetup
    var transport: LocalModelHTTP.Transport = LocalModelHTTP.read
    @Published var snapshot: GitLabCodeContext?
    @Published var reports: [String:LocalCodeFileReview] = [:]
    @Published var modelID = "" { didSet { if modelID != oldValue { cancel(); reports = [:]; pendingDraft = nil; reviewedModel = nil; status = "Model changed. Review the retained diff again before using findings." } } }
    private let readLifetime = ConnectionRevision()
    private func scopedRead(_ lease: ConnectionReadLease) async throws -> GitLabCodeContext {
        try await ProviderReadScope.$leases.withValue(ProviderReadScope.leases+[lease]) { try await read() }
    }
    @Published var busy = false
    @Published var status = "Read this MR/PR's bounded diff explicitly, review its exact model input, then generate locally."
    @Published var pendingDraft: String?
    private var expectedDraft: String?
    private var draftGeneration: UUID?
    private var generation = UUID()
    private var operation: Task<Void,Never>?
    private var reviewedModel: String?
    var valid: Bool { current() && snapshot?.usable() == true }
    var selected: LocalOllamaMeetingModel? { setup.models.first { $0.id == modelID } }
    init(owner: NativeWorkflowModel, item: NativeReviewEntry, setup: LocalModelSetup = .shared, current: @escaping () -> Bool, read: @escaping () async throws -> GitLabCodeContext) {
        self.owner = owner; self.item = item; self.setup = setup; self.current = current; self.read = read
    }
    func cancel() { generation = UUID(); _ = readLifetime.beginReplacement(); operation?.cancel(); busy = false; status = "Stopped. Existing local work is kept." }
    func fetch() {
        guard !busy, current() else { status = "Refresh Reviews and choose a current MR."; return }
        busy = true; let expected = UUID(); generation = expected
        let lease = readLifetime.readLease()
        operation = Task { [weak self] in
            guard let self else { return }; defer { if self.generation == expected { self.busy = false } }
            do {
                let value = try await self.scopedRead(lease); try Task.checkCancellation()
                guard self.generation == expected, self.current(), value.target.url == self.item.url, (self.item.provider != "GitLab" || value.head == self.item.version.lowercased()), value.usable() else { throw GitLabConversationError.changed }
                self.snapshot = value; self.reports = [:]; self.reviewedModel = nil; self.pendingDraft = nil
                self.status = value.coverage+" Review the exact inputs below. Nothing has been sent to a model yet."
            } catch { guard self.generation == expected else { return }; self.status = error.localizedDescription }
        }
    }
    func review() {
        guard !busy, valid, let snapshot, let selected else { status = "Read a current diff and select an installed local model first."; return }
        busy = true; let expected = UUID(); generation = expected
        let lease = readLifetime.readLease(); reports = [:]; pendingDraft = nil; reviewedModel = nil
        operation = Task { [weak self] in
            guard let self else { return }; defer { if self.generation == expected { self.busy = false } }
            do {
                for file in snapshot.files where !file.lines.isEmpty {
                    try Task.checkCancellation()
                    guard self.generation == expected, self.valid, self.modelID == selected.id else { throw GitLabConversationError.changed }
                    self.status = "Reviewing "+file.path+" locally…"
                    let result = try await LocalCodeReview.review(file:file,model:selected,using:self.transport)
                    guard self.generation == expected, self.valid, self.modelID == selected.id else { throw GitLabConversationError.changed }
                    self.reports[file.path] = result
                }
                let after = try await self.scopedRead(lease); try Task.checkCancellation()
                guard self.generation == expected, self.current(), after.head == snapshot.head, after.base == snapshot.base, after.files == snapshot.files, self.modelID == selected.id else { throw GitLabConversationError.changed }
                try await selected.validate(using:self.transport)
                try Task.checkCancellation()
                guard self.generation == expected, self.valid, self.modelID == selected.id else { throw GitLabConversationError.changed }
                self.reviewedModel = selected.id
                self.status = "Local review finished for the retained sample. Findings are hypotheses, not verified defects or merge readiness. Tests were not run. Model: "+selected.name+" · "+selected.digest.prefix(8)
            } catch { guard self.generation == expected else { return }; self.reports = [:]; self.reviewedModel = nil; self.status = error.localizedDescription+" No finding was saved automatically." }
        }
    }
    private func check(_ finding: LocalCodeFinding) throws -> GitLabCodeContext {
        guard !busy, valid, reviewedModel == modelID, let snapshot, reports[finding.file]?.findings.contains(finding) == true else { throw GitLabConversationError.changed }; return snapshot
    }
    func prepareDraft(_ finding: LocalCodeFinding) {
        do {
            let snapshot = try check(finding)
            let before = try owner.workflowStore.load().reviews[item.id]?.draft ?? ""
            expectedDraft = before; draftGeneration = owner.localWorkGeneration
            pendingDraft = before+(before.isEmpty ? "" : "\n\n")+finding.draft+"\nReviewed commit: "+snapshot.head+"\nLocal model: "+(reviewedModel ?? "Unavailable")
        } catch { status = error.localizedDescription }
    }
    func saveDraft() async {
        guard let candidate = pendingDraft, let expectedDraft, let draftGeneration, !busy, valid, reviewedModel == modelID, let snapshot else { return }
        busy = true; let expected = generation; let lease = readLifetime.readLease(); defer { if generation == expected { busy = false } }
        do {
            let after = try await scopedRead(lease); try Task.checkCancellation()
            guard generation == expected, valid, reviewedModel == modelID, current(), after.head == snapshot.head, after.base == snapshot.base, owner.localWorkGeneration == draftGeneration else { throw GitLabConversationError.changed }
            guard owner.saveDraft(item,text:candidate,expectedDraft:expectedDraft,expectedGeneration:draftGeneration) else { throw DailyWorkflowError.reviewDraftChanged }
            pendingDraft = nil; status = "Saved the reviewed unsent draft locally. Nothing was posted."
        } catch { guard generation == expected else { return }; status = error.localizedDescription }
    }
    func capture(_ finding: LocalCodeFinding) async {
        let expected = generation
        do {
            let snapshot = try check(finding)
            busy = true; let lease = readLifetime.readLease(); defer { if generation == expected { busy = false } }
            let localGeneration = owner.localWorkGeneration
            let after = try await scopedRead(lease); try Task.checkCancellation()
            guard generation == expected, valid, reviewedModel == modelID, current(), owner.localWorkGeneration == localGeneration, after.head == snapshot.head, after.base == snapshot.base else { throw GitLabConversationError.changed }
            let file = snapshot.files.first { $0.path == finding.file }!
            let suggestion = LocalTaskSuggestion(title:"Verify local review: "+finding.file+":"+String(finding.line.number),detail:finding.draft+"\nLocal model: "+(reviewedModel ?? "Unavailable")+"\nReviewed commit: "+snapshot.head,sourceLabel:item.provider,sourceKey:"local-code:"+item.id+":"+snapshot.head+":"+finding.id,evidenceURL:snapshot.link(file:file,line:finding.line) ?? item.url,priority:.normal,explicitCategory:.mergeRequestReview)
            let organization = try owner.organizationStore.load()
            let project = organization.contexts[NativeWorkflowModel.sourceKey(item.id)]?.projectID
            guard project.map({ id in organization.projects.contains { $0.id == id && !$0.archived } }) ?? true else { throw WorkOrganizationError.changed }
            let result = try owner.taskStore.addSuggestion(suggestion)
            if result.inserted, let project {
                do { _ = try owner.organizationStore.change { document in
                    guard document == organization else { throw WorkOrganizationError.changed }
                    let key = NativeWorkflowModel.taskKey(result.task.id)
                    var context = document.contexts[key] ?? .init(); context.projectID = project
                    context.recordChange("Linked reviewed code verification"); document.contexts[key] = context
                } }
                catch { do { try owner.taskStore.undoInsertion(result.task) } catch { owner.undoTask = result.task; owner.reloadLocal(); throw LocalWorkbenchSaveError.partialCapture }; throw error }
            }
            if result.inserted { owner.undoTask = result.task }; owner.reloadLocal()
            status = result.inserted ? "Verification task added to Today · Normal priority. No source state changed." : "Already tracked; the existing task and completion were kept."
        } catch { guard generation == expected else { return }; status = error.localizedDescription }
    }
}

extension NativeWorkflowModel {
    func openLocalCodeReview(_ item: NativeReviewEntry) {
        guard !isFixture, canOpenSettingsWindow else { notice = "Finish the current editor. Synthetic fixtures never read provider code."; return }
        guard item.sourceFresh else { notice = "Refresh Reviews and choose a current source item."; return }
        let stillLoaded = { [weak self] in self?.reviews.contains(where:{ $0.id == item.id && $0.url == item.url && $0.version == item.version && $0.sourceFresh }) == true }
        if item.provider == "GitLab", GitLabConversationTarget.isHead(item.version), let choice = codeReviewChoice(item) {
            localReviewSession = LocalReviewSession(owner:self,item:item,current:{ [weak self] in stillLoaded() && self?.codeReviewChoice(item) == choice },read:{ [weak self] in guard let self, !self.isFixture else { throw WorkbenchReadError.fixture }; return try await self.readCodeReview(choice) })
        } else if item.provider == "GitHub", (try? GitHubCodeTarget(url:item.url,expectedUpdatedAt:item.version)) != nil {
            let revision = GitHubConnection.currentRevision
            localReviewSession = LocalReviewSession(owner:self,item:item,current:{ stillLoaded() && GitHubConnection.currentRevision == revision },read:{ [weak self] in guard let self, !self.isFixture else { throw WorkbenchReadError.fixture }; return try await self.readGitHubCodeReview(item,revision) })
        } else { notice = "This item has no supported checked review identity. Refresh Reviews."; return }
        showDashboardWindow()
    }
    func openReviewChat(_ question: String) -> Bool {
        let lower = question.lowercased()
        guard lower.hasPrefix("review code for ") || (lower.hasPrefix("review mr ") || lower.hasPrefix("review pr ")) && lower.hasSuffix(" locally") else { return false }
        let name = lower.hasPrefix("review code for ") ? String(question.dropFirst(16)) : String(question.dropFirst(10).dropLast(8))
        let candidates = reviews.filter { $0.title.caseInsensitiveCompare(name) == .orderedSame || $0.reference.caseInsensitiveCompare(name) == .orderedSame }
        if candidates.count == 1 { openLocalCodeReview(candidates[0]) } else { notice = "Name one loaded MR title or full reference exactly, then choose Read bounded diff. No provider read was started." }
        return true
    }
}
struct NativeLocalCodeReview: View {
    @ObservedObject var session: LocalReviewSession
    @ObservedObject private var setup: LocalModelSetup
    @Environment(\.dismiss) private var dismiss
    init(session: LocalReviewSession) { self.session = session; setup = session.setup }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Review code locally").font(.title2)
            Text(session.item.title).font(.headline)
            Text("Read-only diff sample · exact commit · temporary findings. This is Work Hub's local AI review, separate from imported Sensei output. Only explicitly saved draft text/tasks persist.").font(.caption).foregroundStyle(.secondary)
            HStack { Button("Read bounded diff",action:session.fetch); Button("Check local models",action:setup.checkOllama) }.disabled(session.busy)
            Picker("Local review model",selection:$session.modelID) { Text("Choose installed model…").tag(""); ForEach(setup.models) { Text($0.name+" · "+$0.digest.prefix(8)).tag($0.id) } }.disabled(session.busy)
            Text("Local model setup: "+setup.status).font(.caption).foregroundStyle(.secondary)
            Text("Work Hub validates JSON and exact evidence. An unsupported JSON constraint permits one same-model local compatibility retry; no backend changes.").font(.caption).foregroundStyle(.secondary)
            if setup.models.isEmpty { Text("Install a free model in Settings → Local models first, then return here and choose Check local models.").font(.caption) }
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    if let snapshot = session.snapshot {
                        Text(snapshot.coverage).font(.caption)
                        Text("Head: "+snapshot.head+"\nBase: "+snapshot.base).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                        ForEach(snapshot.files,id: \.path) { file in
                            VStack(alignment:.leading,spacing:8) {
                                Text(file.path).font(.headline)
                                if let reason = file.reason { Text(reason).font(.caption).foregroundStyle(.orange) }
                                DisclosureGroup("Exact local model input") { Text(LocalCodeReview.instructions+"\n"+((try? LocalCodeReview.prompt(file:file)) ?? "No reviewable diff lines")).font(.system(.caption,design:.monospaced)).textSelection(.enabled) }
                                if let report = session.reports[file.path] {
                                    Text(report.summary).textSelection(.enabled)
                                    if report.findings.isEmpty { Text("No supported finding retained in this sample. This is not a correctness or security guarantee.").font(.caption) }
                                    if report.rejected > 0 { Text("\(report.rejected) unsupported/duplicate finding(s) rejected.").font(.caption).foregroundStyle(.orange) }
                                    ForEach(report.findings) { finding in
                                        VStack(alignment:.leading,spacing:6) {
                                            Text(finding.kind.capitalized+" · line "+String(finding.line.number)).font(.subheadline.bold())
                                            Text(finding.detail); Text("Evidence: "+finding.quote).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                                            HStack { Button("Review draft…") { session.prepareDraft(finding) }; Button("Track verification in Today") { Task { await session.capture(finding) } } }.disabled(session.busy || !session.valid)
                                        }.padding(10).background(.quaternary,in:RoundedRectangle(cornerRadius:8))
                                    }
                                }
                            }
                        }
                    }
                    if session.pendingDraft != nil {
                        Text("Review complete unsent draft").font(.headline)
                        TextEditor(text:Binding(get:{ session.pendingDraft ?? "" },set:{ session.pendingDraft = $0 })).frame(height:150)
                        HStack { Button("Cancel draft") { session.pendingDraft = nil }; Button("Save reviewed draft locally") { Task { await session.saveDraft() } }.disabled(session.busy) }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            Text(session.status).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack { Button("Generate local review",action:session.review).disabled(session.busy || !session.valid || session.selected == nil || session.snapshot?.files.contains(where:{ !$0.lines.isEmpty }) != true); if session.busy { ProgressView().controlSize(.small); Button("Stop",action:session.cancel) }; Spacer(); Button("Done") { session.cancel(); dismiss() } }
        }.padding(22).frame(minWidth:620,idealWidth:760,minHeight:600).onDisappear { session.cancel() }
    }
}
