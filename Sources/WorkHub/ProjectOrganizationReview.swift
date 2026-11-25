import SwiftUI
import WorkHubCore

private typealias OrganizationState<Value> = SwiftUI.State<Value>

struct ProjectLinkCandidate: Identifiable {
    var id: String { item.id }
    let item: WorkSurfaceItem
    let matches: [(project: WorkProject, reason: String)]
}
struct ProjectOrganizationReview: Identifiable {
    let id = UUID()
    let organization: WorkOrganizationDocument
    let candidates: [ProjectLinkCandidate]
    let total: Int
}

extension NativeWorkflowModel {
    func projectMatches(for item: WorkSurfaceItem) -> [(project: WorkProject, reason: String)] {
        guard item.active, context(item.id).projectID == nil else { return [] }
        return activeProjects.compactMap { project in
            ProjectMatch.evidence(project: project, text: item.matchingText).map { (project, $0) }
        }
    }
    func projectSuggestions(for project: WorkProject) -> [WorkSurfaceItem] {
        workItems.filter { $0.active && context($0.id).projectID == nil && ProjectMatch.evidence(project: project, text: $0.matchingText) != nil }
    }
    func reviewProjectOrganization(projectID: UUID? = nil) {
        guard canOpenSettingsWindow else { notice = "Finish the current editor before organizing projects."; return }
        reloadLocal()
        guard organizationError == nil, error == nil else { return }
        let candidates = workItems.filter(\.active).sorted { a,b in
            if (a.kind == .task) != (b.kind == .task) { return a.kind == .task }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }.compactMap { item -> ProjectLinkCandidate? in
            let matches = projectMatches(for: item).filter { projectID == nil || $0.project.id == projectID }
            return matches.isEmpty ? nil : .init(item: item, matches: matches)
        }
        projectOrganizationReview = .init(organization: organization, candidates: Array(candidates.prefix(60)), total: candidates.count)
    }
    @discardableResult func applyProjectOrganization(_ review: ProjectOrganizationReview, assignments: [String: UUID]) -> Bool {
        guard !assignments.isEmpty, projectOrganizationReview?.id == review.id else { return false }
        let items = Dictionary(uniqueKeysWithValues: workItems.map { ($0.id,$0) })
        let candidates = Dictionary(uniqueKeysWithValues: review.candidates.map { ($0.id,$0) })
        do {
            guard try organizationStore.load() == review.organization else { throw WorkOrganizationError.changed }
            for (id, projectID) in assignments {
                guard let original = candidates[id], let current = items[id], current.active,
                      current.matchingText == original.item.matchingText,
                      context(id).projectID == nil,
                      projectMatches(for: current).contains(where: { $0.project.id == projectID }),
                      original.matches.contains(where: { $0.project.id == projectID }) else { throw WorkOrganizationError.changed }
            }
            organize { try organizationStore.change { doc in
                guard doc == review.organization else { throw WorkOrganizationError.changed }
                for (id,projectID) in assignments {
                    var context = doc.contexts[id] ?? .init()
                    guard context.projectID == nil else { throw WorkOrganizationError.changed }
                    context.projectID = projectID; context.recordChange("Linked after your project review")
                    doc.contexts[id] = context
                }
            } }
            guard organizationError == nil else { return false }
            projectOrganizationReview = nil
            notice = "Linked \(assignments.count) reviewed item(s). Undo organization reverses this batch."
            return true
        } catch { organizationError = error.localizedDescription; return false }
    }
}

struct NativeProjectOrganizationReviewView: View {
    @ObservedObject var model: NativeWorkflowModel
    let review: ProjectOrganizationReview
    @OrganizationState private var selected = Set<String>()
    @OrganizationState private var targets: [String: UUID] = [:]
    @OrganizationState private var confirming = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Organize your projects").font(.title2).fontWeight(.semibold)
                Spacer()
                Button("Done") { model.projectOrganizationReview = nil }.keyboardShortcut(.cancelAction)
            }
            Text("Review the reason, choose a project, and select only the items that belong. No tasks or source messages are changed.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if review.candidates.isEmpty {
                ContentUnavailableView("No matching items yet", systemImage: "folder.badge.questionmark", description: Text("Add repository URLs, ticket prefixes or phrases to a project, then refresh its sources. You can also link any item through Context."))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(review.candidates) { candidate in
                            VStack(alignment: .leading, spacing: 8) {
                                Toggle(isOn: Binding(get: { selected.contains(candidate.id) }, set: { if $0 { selected.insert(candidate.id) } else { selected.remove(candidate.id) } })) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(candidate.item.title).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                                        Text(candidate.item.kind.rawValue+" · "+candidate.item.status).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Picker("Project", selection: Binding(get: { targets[candidate.id] ?? candidate.matches[0].project.id }, set: { targets[candidate.id] = $0 })) {
                                    ForEach(candidate.matches, id: \.project.id) { match in Text(match.project.name).tag(match.project.id) }
                                }
                                if let match = candidate.matches.first(where: { $0.project.id == (targets[candidate.id] ?? candidate.matches[0].project.id) }) {
                                    Text(match.reason+(candidate.matches.count > 1 ? " · more than one project matches; choose carefully" : "")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                            }.padding(.vertical, 14)
                            Divider()
                        }
                    }
                }
                Text("\(selected.count) selected · \(review.candidates.count) shown of \(review.total) matching loaded items. Already-linked and inactive items are excluded. Suggestions do not establish ownership or urgency.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let error = model.organizationError { Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Select single-project matches") { selected = Set(review.candidates.filter { $0.matches.count == 1 }.map(\.id)) }.disabled(review.candidates.isEmpty)
                Spacer()
                Button("Link \(selected.count) selected…") { confirming = true }.buttonStyle(.borderedProminent).disabled(selected.isEmpty)
            }
        }.padding(24).frame(width: 580, height: 540)
        .confirmationDialog("Link these \(selected.count) items to your chosen projects?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Link reviewed items") {
                let assignments = Dictionary(uniqueKeysWithValues: review.candidates.filter { selected.contains($0.id) }.map { ($0.id, targets[$0.id] ?? $0.matches[0].project.id) })
                _ = model.applyProjectOrganization(review, assignments: assignments)
            }
        } message: { Text("Only local project links are saved. Existing task content, completion and provider state stay intact. Undo organization reverses this batch.") }
    }
}
