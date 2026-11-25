import SwiftUI
import WorkHubCore

private typealias SenseiViewState<Value> = SwiftUI.State<Value>

struct NativeSenseiFindings: View {
    @ObservedObject var model: NativeWorkflowModel
    let item: NativeReviewEntry
    @Binding var draft: String
    @SenseiViewState private var filter: String = "All"
    private var snapshot: SenseiSnapshot? { model.senseiSnapshot(item) }
    private var stale: Bool { model.progress(item).isStale(currentVersion: item.version) || !item.sourceFresh }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Local-only handoff: the audited Sensei CLI uses Codex/Claude, so Work Hub does not run it. Import an existing schema-1 snapshot you explicitly choose; no Sensei config or credentials are read.").font(.caption).foregroundStyle(.secondary)
            Button("Import exact-commit snapshot…") { model.sensei(item) }.disabled(!item.sourceFresh)
            if let snapshot {
                Text("\(snapshot.comments.count) unverified findings · commit \(snapshot.diff_refs.head_sha.prefix(12))").font(.headline)
                Text("Reported confidence is Sensei's score, not a verified accuracy guarantee. File names and line numbers come from the snapshot; Work Hub has not checked the source diff.").font(.caption).foregroundStyle(.secondary)
                if stale { Label("Source is stale or its commit changed. Findings are read-only until a matching fresh snapshot is available.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                Picker("Finding category", selection: $filter) {
                    Text("All").tag("All"); Text("Must fix").tag("must"); Text("Nits").tag("nit"); Text("Tests").tag("test")
                }.pickerStyle(.segmented)
                let findings = snapshot.comments.filter { filter == "All" || $0.type.rawValue == filter }
                if findings.isEmpty { Text("No findings in this category. This does not establish that the change has no defects.").foregroundStyle(.secondary) }
                ForEach(findings) { finding in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack { Text(finding.type.rawValue.uppercased()).font(.caption).fontWeight(.semibold); Spacer(); Text("Reported confidence \(finding.confidence)%").font(.caption).foregroundStyle(.secondary) }
                        Text(finding.location).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        Text(finding.body).textSelection(.enabled)
                        HStack {
                            Button("Append to unsent draft") {
                                do { draft = try model.senseiFindingDraft(item, finding: finding, existing: draft) }
                                catch { model.error = error.localizedDescription }
                            }
                            Button(model.hasSenseiTask(item, finding: finding) ? "Task already tracked" : "Add verification task") { model.addSenseiFinding(item, finding: finding) }.disabled(model.hasSenseiTask(item, finding: finding))
                        }.disabled(stale)
                        Text("Task starts at Normal priority and links to this review. Nothing is posted, approved or merged.").font(.caption).foregroundStyle(.secondary)
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                }
                if let summary = snapshot.test_summary, !summary.isEmpty { DisclosureGroup("Reported test coverage") { Text(summary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) } }
            } else if let output = model.progress(item).reviewOutput {
                Text("Legacy raw output · no structured findings or verified commit mapping could be read. Import a supported snapshot to use per-finding actions.").font(.caption).foregroundStyle(.secondary)
                DisclosureGroup("Show saved raw output") { Text(output).font(.system(.callout, design: .monospaced)).textSelection(.enabled) }
            }
        }.padding(.top, 8)
    }
}

extension NativeWorkflowModel {
    func senseiSnapshot(_ item: NativeReviewEntry) -> SenseiSnapshot? {
        guard let output = progress(item).reviewOutput, let version = progress(item).reviewedVersion else { return nil }
        return try? SenseiSnapshot.parse(Data(output.utf8), expectedURL: item.url, expectedHead: version)
    }
    private func checkedSenseiFinding(_ item: NativeReviewEntry, finding: SenseiFinding) throws {
        guard reviews.contains(where: { $0.id == item.id && $0.version == item.version && $0.url == item.url && $0.sourceFresh }),
              !progress(item).isStale(currentVersion: item.version), let snapshot = senseiSnapshot(item),
              snapshot.diff_refs.head_sha.caseInsensitiveCompare(item.version) == .orderedSame,
              snapshot.comments.contains(finding) else { throw SenseiSnapshotError.targetChanged }
    }
    func senseiFindingDraft(_ item: NativeReviewEntry, finding: SenseiFinding, existing: String) throws -> String {
        try checkedSenseiFinding(item, finding: finding)
        let text = (existing.isEmpty ? "" : existing+"\n\n")+finding.localDraft
        guard text.count <= 20_000 else { throw DailyWorkflowError.invalidValue }
        return text
    }
    private func senseiTaskKey(_ item: NativeReviewEntry, finding: SenseiFinding) -> String { "sensei:"+item.id+":"+item.version+":"+finding.id }
    func hasSenseiTask(_ item: NativeReviewEntry, finding: SenseiFinding) -> Bool { tasks.contains { $0.sourceKey == senseiTaskKey(item, finding: finding) } }
    func addSenseiFinding(_ item: NativeReviewEntry, finding: SenseiFinding) {
        perform {
            try checkedSenseiFinding(item, finding: finding)
            let suggestion = LocalTaskSuggestion(title: "Verify Sensei "+finding.type.rawValue+": "+finding.location, detail: finding.localDraft+"\nImported tool suggestion; source diff and correctness need verification. Commit: "+item.version, sourceLabel: item.provider, sourceKey: senseiTaskKey(item, finding: finding), evidenceURL: item.url, priority: .normal, explicitCategory: .mergeRequestReview)
            let result = try taskStore.addSuggestion(suggestion)
            if result.inserted {
                undoTask = result.task
                if let projectID = context(Self.sourceKey(item.id)).projectID { inheritProject(projectID, task: result.task) }
            }
        }
        if error == nil { notice = "Sensei verification task tracked locally. No source changes were made." }
    }
}
