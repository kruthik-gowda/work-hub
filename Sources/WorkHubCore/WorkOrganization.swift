import Foundation

public struct WorkProject: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var outcome: String
    public var keywords: [String]
    public var color: String
    public var archived: Bool
    public let createdAt: Date
    public init(id: UUID = UUID(), name: String, outcome: String = "", keywords: [String] = [], color: String = "blue", archived: Bool = false, createdAt: Date = .now) {
        self.id = id; self.name = name; self.outcome = outcome; self.keywords = keywords
        self.color = color; self.archived = archived; self.createdAt = createdAt
    }
}

public enum ReplyTracking: String, Codable, CaseIterable, Sendable {
    case needsReply, waiting, done
    public var title: String {
        switch self { case .needsReply: "To reply"; case .waiting: "Waiting for reply"; case .done: "Replied locally" }
    }
}

public struct WorkWaiting: Codable, Equatable, Sendable {
    public var reason: String
    public var followUpAt: Date
    public init(reason: String, followUpAt: Date) { self.reason = reason; self.followUpAt = followUpAt }
}

public struct WorkContext: Codable, Equatable, Sendable {
    public var emailReplyDraft: EmailReplyDraft?
    public var plan: WorkItemPlan?
    public var projectID: UUID?
    public var waiting: WorkWaiting?
    public var resumeNote = ""
    public var reply: ReplyTracking?
    public var replyVersion: String?
    public var changedAt: Date?
    public var history: [WorkflowHistory] = []
    public init() {}
    public mutating func recordChange(_ action: String, at now: Date = .now) {
        changedAt = now
        history.append(.init(at: now, action: String(action.prefix(200))))
        history = Array(history.suffix(40))
    }
    /// A local reply decision never hides new provider activity.
    public func replyNeedsReview(version: String) -> Bool {
        reply == .needsReply || (reply != nil && replyVersion != version)
    }
}

public struct WorkFocus: Codable, Equatable, Sendable {
    public let itemID: String
    public let at: Date
    public init(itemID: String, at: Date = .now) { self.itemID = itemID; self.at = at }
}

public struct WorkOrganizationDocument: Codable, Equatable, Sendable {
    public var schemaVersion = 1
    public var projects: [WorkProject] = []
    public var contexts: [String: WorkContext] = [:]
    public var focus: WorkFocus?
    public init() {}
}

public struct WorkOrganizationUndo: Sendable {
    public let before: WorkOrganizationDocument
    public let after: WorkOrganizationDocument
}

public enum WorkOrganizationError: LocalizedError {
    case invalid, newerVersion, changed
    public var errorDescription: String? {
        switch self {
        case .invalid: "Use a project name, short matching terms and a reason for each follow-up. Existing work was left unchanged."
        case .newerVersion: "This organization file is from a newer Work Hub. It was left unchanged."
        case .changed: "Organization changed since that action. Undo left the newer work intact."
        }
    }
}

/// Separate, owner-only metadata. Does not migrate tasks, workflows or accounts,
/// and never archives provider message bodies.
public struct WorkOrganizationStore: Sendable {
    public let fileURL: URL
    public init(fileURL: URL) { self.fileURL = fileURL }
    public static func applicationStore() -> Self {
        .init(fileURL: DailyTaskStore.applicationStore().fileURL.deletingLastPathComponent().appendingPathComponent("work-organization.json"))
    }
    public func load() throws -> WorkOrganizationDocument {
        try LocalWorkRecoveryGate.prepare(fileURL)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .init() }
        guard ((try FileManager.default.attributesOfItem(atPath: fileURL.path)[.size]) as? NSNumber)?.intValue ?? 0 <= 8_000_000 else { throw WorkOrganizationError.invalid }
        let value = try JSONDecoder().decode(WorkOrganizationDocument.self, from: PrivateLocalStorage.readData(at: fileURL))
        guard [1, 2, 3].contains(value.schemaVersion) else { throw WorkOrganizationError.newerVersion }
        try Self.validateDocument(value)
        return value
    }
    @discardableResult
    public func change(_ mutation: (inout WorkOrganizationDocument) throws -> Void) throws -> WorkOrganizationUndo {
        let before = try load()
        var after = before
        try mutation(&after)
        after.schemaVersion = max(after.schemaVersion, Self.requiredSchema(after))
        try Self.validateDocument(after)
        try save(after)
        return .init(before: before, after: after)
    }
    @discardableResult
    public func context(id: String, action: String, now: Date = .now, _ mutation: (inout WorkContext) -> Void) throws -> WorkOrganizationUndo {
        try change { doc in
            var context = doc.contexts[id] ?? .init()
            mutation(&context)
            context.recordChange(action, at: now)
            doc.contexts[id] = context
        }
    }
    public func undo(_ operation: WorkOrganizationUndo) throws {
        guard try load() == operation.after else { throw WorkOrganizationError.changed }
        try Self.validateDocument(operation.before)
        try save(operation.before)
    }
    private func save(_ doc: WorkOrganizationDocument) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let bytes = try encoder.encode(doc)
        guard bytes.count <= 8_000_000 else { throw WorkOrganizationError.invalid }
        try PrivateLocalStorage.writeData(bytes, to: fileURL)
    }
    static func requiredSchema(_ doc: WorkOrganizationDocument) -> Int {
        doc.contexts.values.contains(where: { $0.emailReplyDraft != nil }) ? 3 : (doc.contexts.values.contains(where: { $0.plan != nil }) ? 2 : 1)
    }
    static func validateDocument(_ doc: WorkOrganizationDocument) throws {
        guard [1, 2, 3].contains(doc.schemaVersion), doc.schemaVersion >= requiredSchema(doc), doc.contexts.values.filter({ $0.emailReplyDraft != nil }).count <= 200, doc.projects.count <= 200, doc.contexts.count <= 10_000,
              Set(doc.projects.map(\.id)).count == doc.projects.count else { throw WorkOrganizationError.invalid }
        let ids = Set(doc.projects.map(\.id))
        for project in doc.projects {
            guard !project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, project.name.count <= 100,
                  project.outcome.count <= 1000, project.keywords.count <= 8,
                  project.keywords.allSatisfy({ (3...60).contains($0.count) }),
                  ["blue", "teal", "purple", "orange", "pink"].contains(project.color) else { throw WorkOrganizationError.invalid }
        }
        for (id, context) in doc.contexts {
            guard !id.isEmpty, id.count <= 2000, context.resumeNote.count <= 5000, context.history.count <= 40,
                  context.projectID.map(ids.contains) ?? true, (context.replyVersion?.count ?? 0) <= 5000,
                  context.history.allSatisfy({ $0.action.count <= 200 && $0.at.timeIntervalSince1970.isFinite }) else { throw WorkOrganizationError.invalid }
            if let draft = context.emailReplyDraft { guard draft.isValid, id == draft.contextID else { throw WorkOrganizationError.invalid } }
            if let waiting = context.waiting {
                guard !waiting.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, waiting.reason.count <= 1000,
                      waiting.followUpAt.timeIntervalSince1970.isFinite else { throw WorkOrganizationError.invalid }
            }
        }
        if let focus = doc.focus, focus.itemID.isEmpty || focus.itemID.count > 2000 { throw WorkOrganizationError.invalid }
        try WorkPlanGraph.validate(contexts: doc.contexts)
    }
}

public enum ProjectMatch {
    /// Accept pasted repository URLs and comma/newline-separated terms without
    /// changing existing project records. Never use a provider hostname as a rule.
    public static func terms(from input: String) -> [String] {
        var result: [String] = []
        for raw in input.components(separatedBy: CharacterSet(charactersIn: ",;\n")) {
            let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty else { continue }
            if term.lowercased().hasPrefix("https://") {
                let pieces = term.split(maxSplits: 1, whereSeparator: \.isWhitespace)
                let token = String(pieces[0]).trimmingCharacters(in: CharacterSet(charactersIn: "."))
                if let url = URL(string: token), url.scheme == "https", url.user == nil, url.password == nil {
                    var path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    if let range = path.range(of: "/-/") { path = String(path[..<range.lowerBound]) }
                    if path.hasSuffix(".git") { path.removeLast(4) }
                    if path.contains("/") { result.append(path) }
                }
                if pieces.count > 1 { result.append(String(pieces[1]).trimmingCharacters(in: .whitespacesAndNewlines)) }
            } else { result.append(term) }
        }
        var seen = Set<String>()
        return result.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
    /// Suggestions only. User-authored whole-term rules never link or change urgency.
    public static func evidence(project: WorkProject, text: String) -> String? {
        guard !project.archived else { return nil }
        for term in project.keywords.flatMap({ terms(from: $0) }) where (3...60).contains(term.count) {
            let ending = term.contains("/") ? "(?=$|[\\s!?#.,:)]|/-/)" : (term.hasSuffix("-") ? "(?=[0-9])" : "(?![\\p{L}\\p{N}])")
            let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: term) + ending
            if text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil { return "Matches your term “"+term+"”" }
        }
        let name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.count >= 3 {
            let pattern = "(?<![\\p{L}\\p{N}])"+NSRegularExpression.escapedPattern(for: name)+"(?![\\p{L}\\p{N}])"
            if text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil { return "Matches project name “"+name+"”" }
        }
        return nil
    }
}

public enum ReviewPreparation {
    public struct Finding: Equatable, Sendable {
        public enum State: Equatable, Sendable { case recorded, attention, unknown }
        public let title: String
        public let detail: String
        public let state: State
    }
    public static func findings(progress: ReviewProgress, version: String, pipelineStatus: String?, sourceFresh: Bool) -> [Finding] {
        var result: [Finding] = [
            .init(title: "Your review steps", detail: "\(progress.completedSteps.count) of \(ReviewProgress.steps.count) recorded locally", state: progress.completedSteps.count == ReviewProgress.steps.count ? .recorded : .attention),
            .init(title: "Source freshness", detail: sourceFresh ? "Loaded in the current fresh snapshot; verify before acting" : "Unavailable or stale; refresh and verify in the source", state: sourceFresh ? .recorded : .unknown)
        ]
        let status = pipelineStatus?.lowercased()
        result.append(.init(title: "Pipeline", detail: status.map { "Provider reported “\($0)” for this head"+(sourceFresh ? "" : " · refresh before relying on this result") } ?? "Not available in this bounded snapshot", state: !sourceFresh ? .unknown : (status == "success" ? .recorded : (["failed", "canceled"].contains(status ?? "") ? .attention : .unknown))))
        result.append(.init(title: "Sensei findings", detail: progress.reviewOutput == nil ? "No local dry-review result saved" : (progress.isStale(currentVersion: version) ? "Saved result belongs to an older MR version" : "Saved result matches this version; assess every finding"), state: progress.reviewOutput == nil ? .unknown : (progress.isStale(currentVersion: version) ? .attention : .recorded)))
        return result
    }
}

public enum LocalDailyUpdate {
    public static func draft(tasks: [DailyTask], waiting: [(title: String, reason: String, date: Date)], projectNames: [UUID: String] = [:], taskProjects: [UUID: UUID] = [:], now: Date = .now, calendar: Calendar = .current) -> String {
        func line(_ task: DailyTask) -> String {
            let project = taskProjects[task.id].flatMap { projectNames[$0] }.map { "["+$0+"] " } ?? ""
            return "- "+project+task.title
        }
        let completed = tasks.filter { $0.state == .completed && $0.completedAt.map { calendar.isDate($0, inSameDayAs: now) } == true }
        let next = tasks.filter { $0.state == .open && calendar.startOfDay(for: $0.scheduledFor) <= calendar.startOfDay(for: now) }
            .sorted { ($0.priority ?? .normal) > ($1.priority ?? .normal) }
        func section(_ title: String, _ lines: [String], empty: String) -> String { title+"\n"+(lines.isEmpty ? empty : lines.joined(separator: "\n")) }
        return [
            "Daily update · "+now.formatted(date: .abbreviated, time: .omitted),
            section("Completed", completed.map(line), empty: "- No completions recorded on this Mac today."),
            section("Next", Array(next.prefix(8)).map(line), empty: "- No scheduled open tasks recorded."),
            section("Waiting / follow-up", waiting.prefix(8).map { "- "+$0.title+" — "+$0.reason+"; follow up "+$0.date.formatted(date: .abbreviated, time: .omitted) }, empty: "- No explicit waiting items recorded."),
            "Draft from saved local tasks and your waiting decisions only. It is not a complete record of work, messages or attendance. Review before sharing."
        ].joined(separator: "\n\n")
    }
}
