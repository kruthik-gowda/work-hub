import Foundation

/// Bounded read context from Work Hub's own reviewed records. Provider message
/// titles/bodies never enter through project links; their source toggles retain
/// control over separate connector context.
public enum WorkbenchKnowledge {
    public struct Preview: Sendable {
        public let text: String
        public let references: Set<String>
        public let categories: [String: LocalWorkAssistantChat.InsightCategory]
        public let partial: Bool
        public var records: [AssistantEvidenceRecord] = []
        public var disclosure = ""
    }
    public static func preview(snapshot: WorkbenchSnapshot, question: String, maximumBytes: Int = 8_000) -> Preview {
        let budget = max(0, min(8_000, maximumBytes))
        guard budget >= 300 else { return Preview(text: "", references: [], categories: [:], partial: true) }
        let terms = Set(question.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 4 })
        func score(_ text: String) -> Int { let text = text.lowercased(); return terms.filter(text.contains).count }
        let projects = snapshot.organization.projects.sorted { score($0.name+" "+$0.outcome) > score($1.name+" "+$1.outcome) }
        let names = Dictionary(uniqueKeysWithValues: snapshot.organization.projects.map { ($0.id, $0.name) })
        var candidates: [(String, LocalWorkAssistantChat.InsightCategory)] = []
        for project in projects.prefix(20) {
            candidates.append(("PROJECT: "+project.name+" · outcome: "+project.outcome+" · "+(project.archived ? "archived" : "active")+" · keywords: "+project.keywords.joined(separator: ", "), .task))
        }
        let contexts = snapshot.organization.contexts.filter { $0.value.waiting != nil || $0.value.reply != nil || !$0.value.resumeNote.isEmpty || $0.value.plan != nil }
        for (id, context) in contexts.sorted(by: { $0.key < $1.key }).prefix(20) {
            let item = snapshot.items.first { $0.id == id }
            let localTitle = item.flatMap { [.task, .note].contains($0.kind) ? $0.title : nil } ?? "Linked source item · select its provider for current content"
            let wait = context.waiting.map { " · waiting: "+$0.reason+" · explicit follow-up date: "+$0.followUpAt.formatted(date: .abbreviated, time: .omitted) } ?? ""
            let reply = context.reply.map { " · local reply tracking: "+$0.title } ?? ""
            let steps = context.plan.map { plan in " · local steps (first 8): "+plan.steps.prefix(8).map { ($0.completedAt == nil ? "open: " : "complete locally: ")+$0.title }.joined(separator: "; ")+" · dependent tasks (first 8): "+plan.dependsOn.prefix(8).map { id in snapshot.tasks.first(where: { $0.id == id }).map { $0.title+" ("+$0.state.rawValue+" locally)" } ?? "unavailable task; still blocking" }.joined(separator: "; ") } ?? ""
            candidates.append(("LOCAL CONTEXT: "+localTitle+" · project: "+(context.projectID.flatMap { names[$0] } ?? "Unassigned")+wait+reply+" · your resume note: "+context.resumeNote+steps, .task))
        }
        let notes = snapshot.notes.sorted { left, right in
            let a = score(left.title+" "+left.summary), b = score(right.title+" "+right.summary)
            return a == b ? left.createdAt > right.createdAt : a > b
        }
        for note in notes.prefix(6) {
            candidates.append(("SAVED REVIEWED NOTES: "+note.title+" · saved "+note.createdAt.formatted(date: .abbreviated, time: .shortened)+" · "+note.processingCoverage+" · summary: "+String(note.summary.prefix(1200))+" · capture warnings: "+note.captureWarnings.joined(separator: "; "), .meeting))
        }
        let drafts = snapshot.organization.contexts.values.compactMap(\.emailReplyDraft).sorted { left, right in
            let a = score(left.subject+" "+left.text), b = score(right.subject+" "+right.text)
            return a == b ? left.updatedAt > right.updatedAt : a > b
        }
        for draft in drafts.prefix(6) {
            candidates.append(("SAVED UNSENT EMAIL DRAFT (reviewed local wording; not sent, not current email facts): "+draft.subject+" · original sender: "+draft.sender+" · source metadata checked: "+draft.metadataCheckedAt.formatted(.iso8601)+" · draft updated: "+draft.updatedAt.formatted(.iso8601)+" · saved wording (first 1200 characters): "+String(draft.text.prefix(1200)), .importantEmail))
        }
        // Round-robin the record types so a full project list cannot crowd out
        // a dated commitment or the relevant saved meeting summary.
        let types = ["PROJECT:", "LOCAL CONTEXT:", "SAVED REVIEWED NOTES:", "SAVED UNSENT EMAIL DRAFT"]
        let groups = types.map { type in candidates.filter { $0.0.hasPrefix(type) } }
        var balanced: [(String, LocalWorkAssistantChat.InsightCategory)] = []
        for index in 0..<(groups.map(\.count).max() ?? 0) { for group in groups where index < group.count { balanced.append(group[index]) } }
        var text = "LOCAL WORK (reviewed records; provider links grant no reads; saved summaries are not transcripts or attendance).\nChecked local records: \(projects.count) projects, \(snapshot.organization.contexts.count) contexts, \(notes.count) reviewed notes. Task state supplied separately. Saved email drafts are reviewed wording, not live mail or proof of reply.\n"
        let disclosure = text
        var records: [AssistantEvidenceRecord] = []
        var references = Set<String>(), categories: [String: LocalWorkAssistantChat.InsightCategory] = [:], omitted = 0
        for (index, row) in balanced.enumerated() {
            let reference = "[W\(index+1)]", line = reference+" "+row.0+"\n"
            guard text.utf8.count+line.utf8.count+100 <= budget else { omitted += 1; continue }
            text += line; references.insert(reference); categories[reference] = row.1
            records.append(.init(reference: reference, body: row.0, category: row.1, isLocalUnsentDraft: row.0.hasPrefix("SAVED UNSENT EMAIL DRAFT (")))
        }
        let partial = omitted > 0 || drafts.count > 6 || drafts.prefix(6).contains { $0.text.count > 1200 } || projects.count > 20 || contexts.count > 20 || notes.count > 6 || notes.prefix(6).contains { $0.summary.count > 1200 } || contexts.values.contains { ($0.plan?.steps.count ?? 0) > 8 || ($0.plan?.dependsOn.count ?? 0) > 8 }
        if partial { text += "PARTIAL local sample; some records/long note text were omitted.\n" }
        return Preview(text: text, references: references, categories: categories, partial: partial, records: records, disclosure: disclosure+(partial ? "PARTIAL local sample; some records/long note text were omitted." : ""))
    }
}
