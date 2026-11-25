import Foundation

public enum DailyTaskCategory: String, Codable, CaseIterable, Sendable {
    case security
    case buildPipeline = "build_pipeline"
    case mergeRequestReview = "mr_review"
    case onCallIncident = "on_call_incident"
    case meeting
    case importantEmail = "important_email"
    case task
    case fyi

    public var displayName: String {
        switch self {
        case .security: "Security"
        case .buildPipeline: "Build & pipeline"
        case .mergeRequestReview: "MR & review"
        case .onCallIncident: "On-call & incident"
        case .meeting: "Meeting"
        case .importantEmail: "Email"
        case .task: "Task"
        case .fyi: "FYI"
        }
    }

    /// Source labels are trusted app-owned values, so source-derived tasks use
    /// a deterministic category. Their priority remains independently set by
    /// the source rules and is never raised because of the category.
    public static func forSource(_ source: String, title: String, detail: String = "") -> Self {
        let source = source.lowercased()
        let text = "\(title) \(detail)".lowercased()
        if source.contains("gmail") || source.contains("email") { return .importantEmail }
        if source.contains("rootly") || source.contains("incident") || source.contains("on-call") { return .onCallIncident }
        if source.contains("gitlab") || source.contains("github") {
            if ["security", "vulnerability", "cve", "secret", "credential", "exploit"].contains(where: text.contains) { return .security }
            if ["pipeline", "build", "queued", "running", "duration"].contains(where: text.contains) { return .buildPipeline }
            return .mergeRequestReview
        }
        if source.contains("slack") {
            if ["security", "vulnerability", "cve", "credential", "exploit"].contains(where: text.contains) { return .security }
            if ["setu", "fyi", "announcement"].contains(where: text.contains) { return .fyi }
        }
        if source.contains("calendar") || source.contains("meeting") { return .meeting }
        return .task
    }
}

public enum DailyTaskPriority: Int, Codable, Comparable, Sendable {
    case routine = 0
    case normal = 1
    case high = 2
    case urgent = 3

    public static func < (lhs: DailyTaskPriority, rhs: DailyTaskPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var displayLabel: String? {
        switch self {
        case .routine: "Routine"
        case .normal: nil
        case .high: "High"
        case .urgent: "Urgent"
        }
    }
}

public struct DailyTaskDatePickerBounds: Equatable, Sendable {
    public let minimum: Date
    public let maximum: Date

    /// New tasks are planned from today through the next seven calendar days.
    /// Editing preserves a task's existing date even when it lies outside that
    /// window, while allowing it to be moved into the normal planning range.
    public static func planningWindow(today: Date, existingScheduledFor: Date? = nil, calendar: Calendar = .current) -> Self {
        let startOfToday = calendar.startOfDay(for: today)
        let existingDay = existingScheduledFor.map(calendar.startOfDay(for:))
        let dayAfterWindow = calendar.date(byAdding: .day, value: 8, to: startOfToday) ?? startOfToday
        let sevenDayLimit = calendar.date(byAdding: .second, value: -1, to: dayAfterWindow) ?? dayAfterWindow
        return Self(
            minimum: min(startOfToday, existingDay ?? startOfToday),
            maximum: max(sevenDayLimit, existingDay ?? sevenDayLimit)
        )
    }
}

public struct DailyTask: Codable, Equatable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable {
        case open
        case completed
        case dismissed
    }

    public enum Origin: String, Codable, Sendable {
        case manual
        case localSignal
        case aiCLI
    }

    public let id: UUID
    public var title: String
    public var detail: String
    public var state: State
    public var origin: Origin
    /// Optional for decoding older local task files created before priorities existed.
    public var priority: DailyTaskPriority?
    /// Optional for decoding existing task files created before categories existed.
    public var category: DailyTaskCategory?
    public var sourceLabel: String?
    public var sourceKey: String?
    public var evidenceURL: URL?
    public var aiProvenance: DailyTaskAIProvenance?
    public let createdAt: Date
    public var scheduledFor: Date
    public var completedAt: Date?
    public var dismissedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        detail: String = "",
        state: State = .open,
        origin: Origin = .manual,
        priority: DailyTaskPriority? = .normal,
        category: DailyTaskCategory? = .task,
        sourceLabel: String? = nil,
        sourceKey: String? = nil,
        evidenceURL: URL? = nil,
        aiProvenance: DailyTaskAIProvenance? = nil,
        createdAt: Date = .now,
        scheduledFor: Date = .now,
        completedAt: Date? = nil,
        dismissedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.state = state
        self.origin = origin
        self.priority = priority
        self.category = category
        self.sourceLabel = sourceLabel
        self.sourceKey = sourceKey
        self.evidenceURL = evidenceURL
        self.aiProvenance = aiProvenance
        self.createdAt = createdAt
        self.scheduledFor = scheduledFor
        self.completedAt = completedAt
        self.dismissedAt = dismissedAt
    }
}

/// Stores the user's task list as a local JSON file. No account or service is involved.
public struct DailyTaskStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func applicationStore(fileManager: FileManager = .default) -> DailyTaskStore {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appending(path: "Library/Application Support")
        return DailyTaskStore(fileURL: support.appending(path: "WorkHub/daily-tasks.json"))
    }

    public func load() throws -> [DailyTask] {
        try LocalWorkRecoveryGate.prepare(fileURL)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try PrivateLocalStorage.readData(at: fileURL)
        return try JSONDecoder().decode([DailyTask].self, from: data)
    }

    public func save(_ tasks: [DailyTask]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try PrivateLocalStorage.writeData(encoder.encode(tasks), to: fileURL)
    }

    public func add(title: String, detail: String = "", priority: DailyTaskPriority = .normal, category: DailyTaskCategory = .task, on day: Date = .now, calendar: Calendar = .current) throws -> DailyTask {
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedTitle.isEmpty else { throw DailyTaskStoreError.emptyTitle }
        var tasks = try load()
        let task = DailyTask(title: cleanedTitle, detail: detail.trimmingCharacters(in: .whitespacesAndNewlines), priority: priority, category: category, scheduledFor: calendar.startOfDay(for: day))
        tasks.append(task)
        try save(tasks)
        return task
    }

    @discardableResult
    public func addAIDrafts(_ drafts: [DailyTaskDraft], model: String, runnerLabel: String? = nil, on day: Date = .now, calendar: Calendar = .current) throws -> [DailyTask] {
        var tasks = try load()
        var inserted: [DailyTask] = []
        for draft in Self.uniqueAIDrafts(drafts, against: tasks) {
            let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let task = DailyTask(
                title: title,
                detail: draft.detail.trimmingCharacters(in: .whitespacesAndNewlines),
                origin: .aiCLI,
                priority: draft.priority.taskPriority,
                category: draft.category,
                sourceLabel: runnerLabel ?? "Pi · local Ollama · \(model)",
                scheduledFor: calendar.startOfDay(for: day)
            )
            tasks.append(task)
            inserted.append(task)
        }
        if !inserted.isEmpty { try save(tasks) }
        return inserted
    }

    /// Removes drafts that cannot be added because an open task already has
    /// the same normalized title. The same check runs again when saving.
    public static func uniqueAIDrafts(_ drafts: [DailyTaskDraft], against tasks: [DailyTask]) -> [DailyTaskDraft] {
        var existingTitles = Set(tasks.filter { $0.state == .open }.map { normalizedTitle($0.title) })
        return drafts.filter { draft in
            let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return !title.isEmpty && existingTitles.insert(normalizedTitle(title)).inserted
        }
    }

    private static func normalizedTitle(_ title: String) -> String {
        title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    public func addSuggestion(_ suggestion: LocalTaskSuggestion, on day: Date = .now, calendar: Calendar = .current) throws -> (task: DailyTask, inserted: Bool) {
        var tasks = try load()
        if let existing = tasks.first(where: { $0.sourceKey == suggestion.sourceKey }) {
            return (existing, false)
        }
        let task = DailyTask(
            title: suggestion.title,
            detail: suggestion.detail,
            origin: .localSignal,
            priority: suggestion.priority,
            category: suggestion.taskCategory,
            sourceLabel: suggestion.sourceLabel,
            sourceKey: suggestion.sourceKey,
            evidenceURL: suggestion.evidenceURL,
            scheduledFor: calendar.startOfDay(for: day)
        )
        tasks.append(task)
        try save(tasks)
        return (task, true)
    }

    public func task(sourceKey: String) throws -> DailyTask? {
        try load().first(where: { $0.sourceKey == sourceKey })
    }

    public func complete(_ id: UUID, at date: Date = .now) throws {
        try update(id) { task in
            task.state = .completed
            task.completedAt = date
            task.dismissedAt = nil
        }
    }

    public func reopen(_ id: UUID) throws {
        try update(id) { task in
            task.state = .open
            task.completedAt = nil
            task.dismissedAt = nil
        }
    }

    public func edit(_ id: UUID, title: String, detail: String, priority: DailyTaskPriority? = nil, category: DailyTaskCategory? = nil, scheduledFor: Date? = nil, calendar: Calendar = .current) throws {
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedTitle.isEmpty else { throw DailyTaskStoreError.emptyTitle }
        try update(id) { task in
            task.title = cleanedTitle
            task.detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            if let priority { task.priority = priority }
            if let category { task.category = category }
            if let scheduledFor { task.scheduledFor = calendar.startOfDay(for: scheduledFor) }
        }
    }

    /// Applies only the fields explicitly included in an approved local assistant proposal.
    /// Open-state validation prevents a stale proposal from editing a resolved task.
    public func applyAssistantEdit(_ id: UUID, title: String?, detail: String?, priority: DailyTaskPriority?, category: DailyTaskCategory?, on day: Date = .now, calendar: Calendar = .current) throws {
        guard title != nil || detail != nil || priority != nil || category != nil else { return }
        if let title {
            let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanedTitle.isEmpty else { throw DailyTaskStoreError.emptyTitle }
        }
        var tasks = try load()
        let today = calendar.startOfDay(for: day)
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              tasks[index].state == .open,
              calendar.startOfDay(for: tasks[index].scheduledFor) <= today else {
            throw DailyTaskStoreError.taskNotFound
        }
        if let title { tasks[index].title = title.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let detail { tasks[index].detail = detail.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let priority { tasks[index].priority = priority }
        if let category { tasks[index].category = category }
        try save(tasks)
    }

    /// Lists open tasks scheduled after today through the requested horizon.
    /// These remain separate from the Today summary so future work is visible
    /// without being counted as due today.
    public func upcomingTasks(within days: Int = 7, from date: Date = .now, calendar: Calendar = .current) throws -> [DailyTask] {
        guard days > 0,
              let lastDay = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: date)) else {
            throw DailyTaskStoreError.invalidDate
        }
        let today = calendar.startOfDay(for: date)
        return try load()
            .filter { task in
                task.state == .open && calendar.startOfDay(for: task.scheduledFor) > today &&
                    calendar.startOfDay(for: task.scheduledFor) <= lastDay
            }
            .sorted {
                if !calendar.isDate($0.scheduledFor, inSameDayAs: $1.scheduledFor) {
                    return $0.scheduledFor < $1.scheduledFor
                }
                let left = $0.priority ?? .normal
                let right = $1.priority ?? .normal
                if left != right { return left > right }
                return $0.createdAt < $1.createdAt
            }
    }

    public func deferUntilTomorrow(_ id: UUID, from date: Date = .now, calendar: Calendar = .current) throws {
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) else {
            throw DailyTaskStoreError.invalidDate
        }
        try update(id) { task in
            task.state = .open
            task.scheduledFor = tomorrow
            task.completedAt = nil
            task.dismissedAt = nil
        }
    }

    public func dismiss(_ id: UUID, at date: Date = .now) throws {
        try update(id) { task in
            task.state = .dismissed
            task.completedAt = nil
            task.dismissedAt = date
        }
    }

    /// Removes only completed or dismissed tasks older than the chosen cutoff.
    public func resolvedTasks(olderThan cutoff: Date, protectedTaskIDs: Set<UUID> = []) throws -> [DailyTask] {
        try load().filter { task in
            guard !protectedTaskIDs.contains(task.id) else { return false }
            return switch task.state {
            case .open: false
            case .completed: (task.completedAt ?? task.createdAt) < cutoff
            case .dismissed: (task.dismissedAt ?? task.createdAt) < cutoff
            }
        }
    }
    /// Removes only the exact reviewed records; reopened/edited records and
    /// newly resolved work must never be swept into an earlier preview.
    @discardableResult public func removeReviewedResolvedTasks(_ expected: [DailyTask], olderThan cutoff: Date, protectedTaskIDs: Set<UUID> = []) throws -> Int {
        let current = try load(), ids = Set(expected.map(\.id))
        guard ids.isDisjoint(with: protectedTaskIDs), ids.count == expected.count, current.filter({ ids.contains($0.id) }).count == expected.count,
              expected.allSatisfy({ task in
                  current.first(where: { $0.id == task.id }) == task && task.state != .open && (task.state == .completed ? (task.completedAt ?? task.createdAt) : (task.dismissedAt ?? task.createdAt)) < cutoff
              }) else { throw LocalTaskCleanupError.changed }
        if !expected.isEmpty { try save(current.filter { !ids.contains($0.id) }) }
        return expected.count
    }

    /// Open tasks are always retained, including overdue tasks.
    @discardableResult
    public func removeResolvedTasks(olderThan cutoff: Date) throws -> Int {
        let tasks = try load()
        let retained = tasks.filter { task in
            switch task.state {
            case .open:
                true
            case .completed:
                (task.completedAt ?? task.createdAt) >= cutoff
            case .dismissed:
                (task.dismissedAt ?? task.createdAt) >= cutoff
            }
        }
        let removedCount = tasks.count - retained.count
        if removedCount > 0 { try save(retained) }
        return removedCount
    }

    public func tasks(for day: Date = .now, calendar: Calendar = .current) throws -> [DailyTask] {
        Self.tasks(from: try load(), for: day, calendar: calendar)
    }
    public static func tasks(from records: [DailyTask], for day: Date = .now, calendar: Calendar = .current) -> [DailyTask] {
        let today = calendar.startOfDay(for: day)
        return records
            .filter { task in
                switch task.state {
                case .open:
                    calendar.startOfDay(for: task.scheduledFor) <= today
                case .completed:
                    calendar.isDate(task.completedAt ?? task.scheduledFor, inSameDayAs: today)
                case .dismissed:
                    false
                }
            }
            .sorted {
                if $0.state != $1.state { return $0.state == .open }
                if $0.state == .open {
                    let lhsOverdue = calendar.startOfDay(for: $0.scheduledFor) < today
                    let rhsOverdue = calendar.startOfDay(for: $1.scheduledFor) < today
                    if lhsOverdue != rhsOverdue { return lhsOverdue }
                    let lhsPriority = $0.priority ?? .normal
                    let rhsPriority = $1.priority ?? .normal
                    if lhsPriority != rhsPriority { return lhsPriority > rhsPriority }
                    if $0.scheduledFor != $1.scheduledFor { return $0.scheduledFor < $1.scheduledFor }
                }
                if $0.state == .completed,
                   ($0.completedAt ?? $0.scheduledFor) != ($1.completedAt ?? $1.scheduledFor) {
                    return ($0.completedAt ?? $0.scheduledFor) < ($1.completedAt ?? $1.scheduledFor)
                }
                return $0.createdAt < $1.createdAt
            }
    }

    public func daySummary(for day: Date = .now, calendar: Calendar = .current) throws -> DailyTaskDaySummary {
        let start = calendar.startOfDay(for: day)
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: start) else {
            throw DailyTaskStoreError.invalidDate
        }
        let records = try load()
        let todayTasks = Self.tasks(from: records, for: start, calendar: calendar)
        let open = todayTasks.filter { $0.state == .open }
        let completed = todayTasks.filter { $0.state == .completed }
        let deferred = records.filter {
            $0.state == .open && calendar.isDate($0.scheduledFor, inSameDayAs: tomorrow)
        }.sorted { $0.createdAt < $1.createdAt }
        let overdue = open.filter { calendar.startOfDay(for: $0.scheduledFor) < start }
        return DailyTaskDaySummary(day: start, openTasks: open, completedTasks: completed, deferredTasks: deferred, overdueTasks: overdue)
    }

    private func update(_ id: UUID, change: (inout DailyTask) -> Void) throws {
        var tasks = try load()
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { throw DailyTaskStoreError.taskNotFound }
        change(&tasks[index])
        try save(tasks)
    }
}

public struct DailyTaskDaySummary: Sendable {
    public let day: Date
    public let openTasks: [DailyTask]
    public let completedTasks: [DailyTask]
    public let deferredTasks: [DailyTask]
    public let overdueTasks: [DailyTask]

    /// Stable category totals for the open work list. Legacy tasks without a
    /// stored category are counted as Task, matching their UI fallback.
    public var openTaskCategoryCounts: [(category: DailyTaskCategory, count: Int)] {
        Self.categoryCounts(in: openTasks)
    }

    /// Stable totals across work completed today, still open, or planned for
    /// tomorrow. Useful for the end-of-day recap without implying priority.
    public var taskCategoryCounts: [(category: DailyTaskCategory, count: Int)] {
        Self.categoryCounts(in: completedTasks + openTasks + deferredTasks)
    }

    private static func categoryCounts(in tasks: [DailyTask]) -> [(category: DailyTaskCategory, count: Int)] {
        let counts = Dictionary(grouping: tasks, by: { $0.category ?? .task })
        return DailyTaskCategory.allCases.compactMap { category in
            guard let tasks = counts[category], !tasks.isEmpty else { return nil }
            return (category, tasks.count)
        }
    }
}

public enum DailyTaskStoreError: Error, Equatable {
    case emptyTitle
    case taskNotFound
    case invalidDate
}

public struct LocalTaskSuggestion: Equatable, Sendable {
    public let title: String
    public let detail: String
    public let sourceLabel: String
    public let sourceKey: String
    public let evidenceURL: URL?
    public let priority: DailyTaskPriority
    public let sourceFreshness: String?
    public let signalAt: Date?
    public let explicitCategory: DailyTaskCategory?

    /// Uses the same deterministic mapping as saving this suggestion as a
    /// Today task, so the briefing and task list show one consistent category.
    public var taskCategory: DailyTaskCategory {
        explicitCategory ?? DailyTaskCategory.forSource(sourceLabel, title: title, detail: detail)
    }

    public init(title: String, detail: String, sourceLabel: String, sourceKey: String, evidenceURL: URL?, priority: DailyTaskPriority = .normal, sourceFreshness: String? = nil, signalAt: Date? = nil, explicitCategory: DailyTaskCategory? = nil) {
        self.title = title
        self.detail = detail
        self.sourceLabel = sourceLabel
        self.sourceKey = sourceKey
        self.evidenceURL = evidenceURL
        self.priority = priority
        self.sourceFreshness = sourceFreshness
        self.signalAt = signalAt
        self.explicitCategory = explicitCategory
    }
}

public enum LocalTaskCleanupError: LocalizedError {
    case changed
    public var errorDescription: String? { "The reviewed cleanup selection changed. No tasks were removed; review a fresh selection." }
}
