import Foundation

public enum LocalWorkFileKind: String, Codable, CaseIterable, Sendable {
    case tasks, workflow, organization, notes, meetings
    public var filename: String {
        switch self {
        case .tasks: "daily-tasks.json"
        case .workflow: "daily-workflows.json"
        case .organization: "work-organization.json"
        case .notes: "reviewed-meeting-notes.json"
        case .meetings: "meeting-actions.json"
        }
    }
    public var title: String {
        switch self { case .tasks: "Tasks"; case .workflow: "Source choices and review drafts"; case .organization: "Projects, context and work plans"; case .notes: "Reviewed meeting notes"; case .meetings: "Local meeting choices" }
    }
}

public enum LocalWorkRecoveryError: LocalizedError {
    case invalid, newerVersion, changed, nothingSelected, unreadable(LocalWorkFileKind), interrupted, unsafePath, incompatibleMerge
    public var errorDescription: String? {
        switch self {
        case .invalid: "This local-work backup is invalid, unsupported or too large. Existing work was kept."
        case .newerVersion: "This backup uses a newer format. Open it with a compatible Work Hub; existing files were kept."
        case .changed: "Saved work changed after this review. Reload the preview; newer work was kept."
        case .nothingSelected: "Choose at least one changed record, or a different backup. Nothing was changed."
        case .unreadable(let kind): "\(kind.title) cannot be read by this build. Back up the current files, then explicitly choose a complete restore from a compatible backup."
        case .interrupted: "An interrupted local restore needs recovery, and a file changed outside that operation. Its journal and work files were kept; automatic writes are paused."
        case .unsafePath: "Work Hub could not safely access its local work files. No recovery file was applied."
        case .incompatibleMerge: "These selected records cannot be combined with current work. Check required projects, dependency cycles and record limits, or explicitly restore the complete backup. Nothing was saved."
        }
    }
}

public struct LocalWorkFile: Codable, Equatable, Sendable {
    public let kind: LocalWorkFileKind
    public let data: Data?
    public let checksum: String
    public init(kind: LocalWorkFileKind, data: Data?) {
        self.kind = kind; self.data = data
        checksum = data.map { SourceNotificationStateStore.digest($0.base64EncodedString()) } ?? "absent"
    }
    func validate() throws {
        guard (data?.count ?? 0) <= 8_000_000, self == Self(kind: kind, data: data) else { throw LocalWorkRecoveryError.invalid }
    }
}

public struct LocalWorkArchive: Codable, Sendable {
    public let format: String
    public let schemaVersion: Int
    public let id: UUID
    public let createdAt: Date
    public let calendarLegacyDigest: String?
    public let captureWasInterrupted: Bool
    public let files: [LocalWorkFile]
    public init(files: [LocalWorkFile], calendarLegacyDigest: String?, createdAt: Date = .now, captureWasInterrupted: Bool = false) {
        format = "workhub.local-work"; schemaVersion = 1; id = UUID(); self.createdAt = createdAt
        self.files = files; self.calendarLegacyDigest = calendarLegacyDigest; self.captureWasInterrupted = captureWasInterrupted
    }
    public static let maximumBytes = 64_000_000
    public func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumBytes else { throw LocalWorkRecoveryError.invalid }; return data
    }
    public static func read(_ data: Data) throws -> Self {
        guard data.count <= maximumBytes else { throw LocalWorkRecoveryError.invalid }
        struct Header: Decodable { let format: String; let schemaVersion: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: data), header.format == "workhub.local-work" else { throw LocalWorkRecoveryError.invalid }
        guard header.schemaVersion == 1 else { throw LocalWorkRecoveryError.newerVersion }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        guard let value = try? decoder.decode(Self.self, from: data) else { throw LocalWorkRecoveryError.invalid }
        try value.validate(); return value
    }
    func validate() throws {
        guard format == "workhub.local-work", schemaVersion == 1, createdAt.timeIntervalSince1970.isFinite,
              files.count == LocalWorkFileKind.allCases.count, Set(files.map(\.kind)) == Set(LocalWorkFileKind.allCases),
              calendarLegacyDigest.map(SourceNotificationStateStore.validToken) ?? true else { throw LocalWorkRecoveryError.invalid }
        try files.forEach { try $0.validate() }
    }
}

struct LocalWorkSnapshot: Equatable, Sendable {
    var tasks: [DailyTask] = []
    var workflow = DailyWorkflowDocument()
    var organization = WorkOrganizationDocument()
    var notes = MeetingNotesDocument()
    var meetings: [MeetingActionRecord] = []
    init() {}
    init(files: [LocalWorkFile]) throws {
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        for file in files {
            guard let data = file.data else { continue }
            do {
                let projection: Data
                switch file.kind {
                case .tasks: tasks = try decoder.decode([DailyTask].self, from: data); projection = try encoder.encode(tasks)
                case .workflow: workflow = try decoder.decode(DailyWorkflowDocument.self, from: data); projection = try encoder.encode(workflow)
                case .organization: organization = try decoder.decode(WorkOrganizationDocument.self, from: data); projection = try encoder.encode(organization)
                case .notes: notes = try decoder.decode(MeetingNotesDocument.self, from: data); projection = try encoder.encode(notes)
                case .meetings: meetings = try decoder.decode([MeetingActionRecord].self, from: data); projection = try encoder.encode(meetings)
                }
                // Reject fields this build would silently lose during merge.
                guard Self.knownShape(try JSONSerialization.jsonObject(with: data), projected: try JSONSerialization.jsonObject(with: projection)) else { throw LocalWorkRecoveryError.invalid }
            } catch { throw LocalWorkRecoveryError.unreadable(file.kind) }
        }
        try validate()
    }
    private static func knownShape(_ original: Any, projected: Any) -> Bool {
        if original is NSNull { return true }
        if let input = original as? [String: Any], let output = projected as? [String: Any] {
            return input.allSatisfy { key, value in value is NSNull || output[key].map { knownShape(value, projected: $0) } == true }
        }
        if let input = original as? [Any], let output = projected as? [Any] { return input.count == output.count && zip(input, output).allSatisfy { knownShape($0, projected: $1) } }
        return true
    }
    func validate() throws {
        func finite(_ date: Date?) -> Bool { date?.timeIntervalSince1970.isFinite ?? true }
        func history(_ values: [WorkflowHistory]) -> Bool { values.count <= 40 && values.allSatisfy { finite($0.at) && $0.action.count <= 200 } }
        func safeURL(_ url: URL?) -> Bool { url.map { $0.scheme == "https" && $0.host != nil && $0.user == nil && $0.password == nil && $0.absoluteString.utf8.count <= 8192 } ?? true }
        guard tasks.count <= 10_000, Set(tasks.map(\.id)).count == tasks.count, tasks.allSatisfy({ task in
            !task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && task.title.utf8.count <= 10_000 && task.detail.utf8.count <= 1_000_000 && finite(task.createdAt) && finite(task.scheduledFor) && finite(task.completedAt) && finite(task.dismissedAt) && (task.sourceKey?.utf8.count ?? 0) <= 8192 && (task.sourceLabel?.utf8.count ?? 0) <= 1000 && safeURL(task.evidenceURL) && (task.aiProvenance.map { p in
                p.runner.count <= 512 && p.model.count <= 512 && finite(p.reviewedAt) && p.evidence.count <= 3 && p.evidence.allSatisfy { e in TaskDraftEvidence.validReference(e.reference) && e.title.count <= 10_000 && e.sourceLabel.count <= 1000 && (e.sourceKey?.count ?? 0) <= 8192 && (e.meetingOccurrenceID?.count ?? 0) <= 2000 && (e.workItemID?.count ?? 0) <= 2000 && safeURL(e.evidenceURL) && SourceNotificationStateStore.validToken(e.fingerprint) && (e.scopeDigest.map(SourceNotificationStateStore.validToken) ?? true) }
            } ?? true)
        }) else { throw LocalWorkRecoveryError.unreadable(.tasks) }
        guard workflow.schemaVersion == 1, workflow.decisions.count <= 10_000, workflow.reviews.count <= 10_000,
              workflow.decisions.allSatisfy({ key, d in key.count <= 8192 && !key.isEmpty && (d.handledVersion?.count ?? 0) <= 20_000 && (d.snoozedVersion?.count ?? 0) <= 20_000 && finite(d.snoozedUntil) && finite(d.changedAt) && history(d.history) }),
              workflow.reviews.allSatisfy({ key, r in !key.isEmpty && key.count <= 8192 && r.completedSteps.allSatisfy(ReviewProgress.steps.indices.contains) && r.draft.count <= 20_000 && r.state.count <= 100 && (r.waitingReason?.count ?? 0) <= 1000 && (r.reviewedVersion?.count ?? 0) <= 20_000 && (r.reviewOutput?.count ?? 0) <= 60_000 && history(r.history) }) else { throw LocalWorkRecoveryError.unreadable(.workflow) }
        do { try WorkOrganizationStore.validateDocument(organization) } catch { throw LocalWorkRecoveryError.unreadable(.organization) }
        do { try MeetingNotesStore.validate(notes) } catch { throw LocalWorkRecoveryError.unreadable(.notes) }
        guard meetings.count <= 10_000, Set(meetings.map(\.meetingID)).count == meetings.count, meetings.allSatisfy({ !$0.meetingID.isEmpty && $0.meetingID.count <= 2000 && finite($0.changedAt) && finite($0.snoozedUntil) }) else { throw LocalWorkRecoveryError.unreadable(.meetings) }
    }
    func encodedFiles() throws -> [LocalWorkFile] {
        try validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try LocalWorkFileKind.allCases.map { kind in
            let data: Data = switch kind { case .tasks: try encoder.encode(tasks); case .workflow: try encoder.encode(workflow); case .organization: try encoder.encode(organization); case .notes: try encoder.encode(notes); case .meetings: try encoder.encode(meetings) }
            let file = LocalWorkFile(kind: kind, data: data); try file.validate(); return file
        }
    }
    /// Unknown legacy Calendar ownership cannot be reassigned by a backup.
    /// Preserve content/identities under a visibly unavailable namespace.
    mutating func detachLegacyCalendar(archiveID: UUID) throws -> Int {
        let prefix = "google-restored@"+archiveID.uuidString+":"
        var changes = 0
        func key(_ value: String) -> String { if value.contains("google-primary:") { changes += 1 }; return value.replacingOccurrences(of: "google-primary:", with: prefix) }
        func optional(_ value: String?) -> String? { value.map(key) }
        tasks = tasks.map { task in
            var task = task; task.sourceKey = optional(task.sourceKey)
            if let p = task.aiProvenance {
                task.aiProvenance = .init(runner: p.runner, model: p.model, reviewedAt: p.reviewedAt, evidence: p.evidence.map { e in
                    .init(reference: e.reference, kind: e.kind, title: e.title, sourceLabel: e.sourceLabel, sourceKey: optional(e.sourceKey), evidenceURL: e.evidenceURL, localTaskID: e.localTaskID, meetingOccurrenceID: optional(e.meetingOccurrenceID), workItemID: optional(e.workItemID), fingerprint: e.fingerprint, scopeDigest: e.scopeDigest)
                })
            }; return task
        }
        func remap<T>(_ values: [String: T]) throws -> [String: T] {
            var result: [String: T] = [:]
            for (id, value) in values { let id = key(id); guard result[id] == nil else { throw LocalWorkRecoveryError.invalid }; result[id] = value }; return result
        }
        organization.contexts = try remap(organization.contexts)
        if let focus = organization.focus { organization.focus = .init(itemID: key(focus.itemID), at: focus.at) }
        workflow.decisions = try remap(workflow.decisions); workflow.reviews = try remap(workflow.reviews)
        notes.notes = notes.notes.map { n in .init(id: n.id, createdAt: n.createdAt, title: n.title, meetingOccurrenceID: optional(n.meetingOccurrenceID), summary: n.summary, sectionNotes: n.sectionNotes, captureWarnings: n.captureWarnings, processingCoverage: n.processingCoverage, acceptedTaskIDs: n.acceptedTaskIDs) }
        meetings = meetings.map { .init(meetingID: key($0.meetingID), action: $0.action, changedAt: $0.changedAt, snoozedUntil: $0.snoozedUntil) }
        try validate(); return changes
    }
}

public enum LocalWorkRestoreMode: String, CaseIterable, Sendable { case merge, replace }
public struct LocalWorkRestoreRow: Identifiable, Sendable {
    public enum Kind: String, Sendable { case task, project, context, decision, review, note, meeting, focus }
    public let kind: Kind
    public let key: String
    public let title: String
    public let current: String?
    public let incoming: String
    public let currentMetadata: String?
    public let incomingMetadata: String
    public var id: String { kind.rawValue+"|"+key }
    public var isConflict: Bool { current != nil }
}

extension LocalWorkSnapshot {
    func records() -> [String: LocalWorkRestoreRow] {
        var rows: [LocalWorkRestoreRow] = []
        let taskNames = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.title) })
        func add<T: Encodable>(_ kind: LocalWorkRestoreRow.Kind, _ key: String, _ title: String, _ text: String, value: T) {
            let data = (try? JSONEncoder().encode(value)) ?? Data()
            var object = (try? JSONSerialization.jsonObject(with: data)) ?? [:]
            if kind == .review, var fields = object as? [String: Any], let steps = fields["completedSteps"] as? [Int] { fields["completedSteps"] = steps.sorted(); object = fields }
            let canonical = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data()
            rows.append(.init(kind: kind, key: key, title: title, current: nil, incoming: text, currentMetadata: nil, incomingMetadata: String(decoding: canonical, as: UTF8.self)))
        }
        func date(_ value: Date?) -> String { value?.formatted(date: .abbreviated, time: .shortened) ?? "Not set" }
        func taskName(_ id: UUID) -> String { taskNames[id] ?? "Unavailable task ("+id.uuidString+")" }
        for t in tasks { add(.task, t.id.uuidString, t.title, "\(t.title)\n\(t.detail)\nState: \(t.state.rawValue) locally\nPriority: \(t.priority?.displayLabel ?? "Normal")\nCategory: \(t.category?.displayName ?? "Task")\nScheduled: \(date(t.scheduledFor))\nCreated: \(date(t.createdAt))\nCompleted: \(date(t.completedAt))\nDismissed: \(date(t.dismissedAt))\nOrigin: \(t.origin.rawValue)\nSource: \(t.sourceLabel ?? "Local")\nSource link: \(t.evidenceURL?.absoluteString ?? "None")\nSource reference: \(t.sourceKey ?? "None")\nAI evidence: \(t.aiProvenance.map { $0.runner+" · "+$0.model+" · "+date($0.reviewedAt)+"\n"+$0.evidence.map { $0.title+" · "+$0.sourceLabel+" · "+($0.evidenceURL?.absoluteString ?? "Local reference") }.joined(separator: "\n") } ?? "None")", value: t) }
        for p in organization.projects { add(.project, p.id.uuidString, p.name, "\(p.name)\n\(p.outcome)\nMatching terms: \(p.keywords.joined(separator: ", "))\nColor: \(p.color)\nArchived: \(p.archived ? "Yes" : "No")\nCreated: \(date(p.createdAt))", value: p) }
        for (id, c) in organization.contexts {
            let title = c.emailReplyDraft.map { "Unsent local email draft: "+$0.subject } ?? (id.hasPrefix("task:") ? UUID(uuidString: String(id.dropFirst(5))).map(taskName) ?? id : id.hasPrefix("note:") ? notes.notes.first { "note:"+$0.id.uuidString == id }?.title ?? "Unavailable reviewed notes" : "Saved source/meeting context")
            let plan = c.plan.map { p in p.steps.map { ($0.completedAt == nil ? "Open: " : "Complete locally ("+date($0.completedAt)+"): ")+$0.title }.joined(separator: "\n")+"\nDepends on: "+p.dependsOn.map(taskName).joined(separator: ", ") } ?? "No work plan"
            let email = c.emailReplyDraft.map { "\nUnsent local email draft · Gmail state unknown\nSource: "+$0.sourceURL.absoluteString+"\nFrom: "+$0.sender+"\nSubject: "+$0.subject+"\nMetadata checked: "+date($0.metadataCheckedAt)+"\nDraft saved: "+date($0.updatedAt)+"\n"+$0.text } ?? ""
            add(.context, id, title, "\(title)\nReference: \(id)\nProject: \(organization.projects.first { $0.id == c.projectID }?.name ?? "Unassigned")\nResume note: \(c.resumeNote)\nWait: \(c.waiting.map { $0.reason+" · "+date($0.followUpAt) } ?? "None")\nReply: \(c.reply?.title ?? "Not tracked")\nReply version: \(c.replyVersion ?? "None")\n\(plan)\nChanged: \(date(c.changedAt))\nHistory:\n"+c.history.map { date($0.at)+" · "+$0.action }.joined(separator: "\n")+email, value: c)
        }
        for (id, d) in workflow.decisions { add(.decision, id, "Saved source choice", "Reference: \(id)\nPriority: \(d.priority?.displayLabel ?? "No override")\nHandled version: \(d.handledVersion ?? "None")\nDeferred version: \(d.snoozedVersion ?? "None")\nDeferred until: \(date(d.snoozedUntil))\nChanged: \(date(d.changedAt))\nHistory:\n"+d.history.map { date($0.at)+" · "+$0.action }.joined(separator: "\n"), value: d) }
        for (id, r) in workflow.reviews { add(.review, id, "Saved review and unsent draft", "Reference: \(id)\nState: \(r.state) locally\nSteps: \(r.completedSteps.sorted().map { ReviewProgress.steps[$0] }.joined(separator: ", "))\nWaiting: \(r.waitingReason ?? "None")\nChecked version: \(r.reviewedVersion ?? "None")\nUnsent draft:\n\(r.draft)\nSaved review output (unverified):\n\(r.reviewOutput ?? "None")\nHistory:\n"+r.history.map { date($0.at)+" · "+$0.action }.joined(separator: "\n"), value: r) }
        for n in notes.notes { add(.note, n.id.uuidString, n.title, "\(n.title)\nSaved: \(date(n.createdAt))\nMeeting reference: \(n.meetingOccurrenceID ?? "None")\n\(n.summary)\nCoverage: \(n.processingCoverage)\nWarnings: \(n.captureWarnings.joined(separator: "; "))\nAccepted tasks: \(n.acceptedTaskIDs.map(taskName).joined(separator: ", "))\nOriginal AI section notes:\n"+n.sectionNotes.joined(separator: "\n\n"), value: n) }
        for m in meetings { add(.meeting, m.meetingID, "Local meeting choice", "Reference: \(m.meetingID)\nChoice: \(m.action == .joined ? "Meeting link opened; attendance unknown" : m.action.rawValue)\nRecorded: \(date(m.changedAt))\nSnoozed until: \(date(m.snoozedUntil))", value: m) }
        if let focus = organization.focus { add(.focus, "focus", "Saved current focus", "Reference: "+focus.itemID+"\nChosen: "+date(focus.at), value: focus) }
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
    }
    mutating func merge(from other: Self, selected: Set<String>) throws {
        func mergeArray<T>(_ current: inout [T], incoming: [T], kind: LocalWorkRestoreRow.Kind, key: (T) -> String) {
            for value in incoming where selected.contains(kind.rawValue+"|"+key(value)) { if let index = current.firstIndex(where: { key($0) == key(value) }) { current[index] = value } else { current.append(value) } }
        }
        mergeArray(&tasks, incoming: other.tasks, kind: .task, key: { $0.id.uuidString })
        mergeArray(&organization.projects, incoming: other.organization.projects, kind: .project, key: { $0.id.uuidString })
        mergeArray(&notes.notes, incoming: other.notes.notes, kind: .note, key: { $0.id.uuidString })
        mergeArray(&meetings, incoming: other.meetings, kind: .meeting, key: { $0.meetingID })
        for (id, value) in other.organization.contexts where selected.contains("context|"+id) { organization.contexts[id] = value }
        for (id, value) in other.workflow.decisions where selected.contains("decision|"+id) { workflow.decisions[id] = value }
        for (id, value) in other.workflow.reviews where selected.contains("review|"+id) { workflow.reviews[id] = value }
        if selected.contains("focus|focus") { organization.focus = other.organization.focus }
        organization.schemaVersion = max(organization.schemaVersion, WorkOrganizationStore.requiredSchema(organization))
        try validate()
    }
}
