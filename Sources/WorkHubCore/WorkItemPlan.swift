import Foundation
import CoreFoundation

public struct WorkPlanStep: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var title: String
    public var completedAt: Date?
    public init(id: UUID = UUID(), title: String, completedAt: Date? = nil) {
        self.id = id; self.title = title; self.completedAt = completedAt
    }
}

/// Optional local work breakdown. Dependencies name local task identities;
/// source state, provider completion and ownership are never inferred.
public struct WorkItemPlan: Codable, Equatable, Sendable {
    public var steps: [WorkPlanStep]
    public var dependsOn: [UUID]
    public init(steps: [WorkPlanStep] = [], dependsOn: [UUID] = []) { self.steps = steps; self.dependsOn = dependsOn }
    public var isEmpty: Bool { steps.isEmpty && dependsOn.isEmpty }
    public var completedSteps: Int { steps.filter { $0.completedAt != nil }.count }
    public static let maximumSteps = 64
    public static let maximumDependencies = 20
    public func validate() throws {
        guard steps.count <= Self.maximumSteps, dependsOn.count <= Self.maximumDependencies,
              Set(steps.map(\.id)).count == steps.count, Set(dependsOn).count == dependsOn.count,
              steps.allSatisfy({ !$0.title.isEmpty && $0.title == $0.title.trimmingCharacters(in: .whitespacesAndNewlines) && $0.title.count <= 120 && $0.title.rangeOfCharacter(from: .controlCharacters) == nil && ($0.completedAt?.timeIntervalSince1970.isFinite ?? true) }) else { throw WorkPlanError.invalid }
    }
    public func commandObject() -> [String: Any] {
        ["steps": steps.map { ["id": $0.id.uuidString, "title": $0.title, "completed_at": $0.completedAt.map { $0.timeIntervalSince1970 as Any } ?? NSNull()] }, "depends_on": dependsOn.map(\.uuidString)]
    }
    public static func parseCommandObject(_ raw: Any, now: Date = .now) throws -> Self {
        guard let raw = raw as? [String: Any], Set(raw.keys) == ["steps", "depends_on"], let rows = raw["steps"] as? [[String: Any]], rows.count <= maximumSteps,
              let dependencies = raw["depends_on"] as? [String], dependencies.count <= maximumDependencies else { throw WorkPlanError.invalid }
        var steps: [WorkPlanStep] = []
        for row in rows {
            guard Set(row.keys) == ["id", "title", "completed_at"], let id = row["id"] as? String, let id = UUID(uuidString: id), let title = row["title"] as? String else { throw WorkPlanError.invalid }
            var completedAt: Date?
            if !(row["completed_at"] is NSNull) {
                guard let value = row["completed_at"] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(), value.doubleValue.isFinite, value.doubleValue <= now.addingTimeInterval(60).timeIntervalSince1970 else { throw WorkPlanError.invalid }
                completedAt = Date(timeIntervalSince1970: value.doubleValue)
            }
            steps.append(.init(id: id, title: title, completedAt: completedAt))
        }
        let ids = dependencies.compactMap(UUID.init(uuidString:))
        guard ids.count == dependencies.count else { throw WorkPlanError.invalid }
        let value = Self(steps: steps, dependsOn: ids); try value.validate(); return value
    }
}

public enum WorkPlanError: LocalizedError {
    case invalid, cycle, changed
    public var errorDescription: String? {
        switch self {
        case .invalid: "Use up to 64 named steps and 20 different local task dependencies. Existing work was kept."
        case .cycle: "These dependencies would create a cycle. Choose a task that can finish independently."
        case .changed: "The work plan or selected task changed. Reload it before saving; newer work was kept."
        }
    }
}

public enum WorkPlanGraph {
    public static func protectedTaskIDs(contexts: [String: WorkContext]) -> Set<UUID> {
        var ids = Set<UUID>()
        for (key, context) in contexts {
            guard let plan = context.plan, !plan.isEmpty else { continue }
            ids.formUnion(plan.dependsOn)
            if key.hasPrefix("task:"), let id = UUID(uuidString: String(key.dropFirst(5))) { ids.insert(id) }
        }
        return ids
    }
    /// Iterative cycle detection also handles a long imported chain without
    /// recursion. Missing targets remain unresolved, never implicitly done.
    public static func validate(contexts: [String: WorkContext]) throws {
        var graph: [UUID: [UUID]] = [:]
        for (key, context) in contexts {
            guard let plan = context.plan else { continue }
            try plan.validate()
            guard key.hasPrefix("task:") else { continue }
            guard let id = UUID(uuidString: String(key.dropFirst(5))), graph[id] == nil else { throw WorkPlanError.invalid }
            graph[id] = plan.dependsOn
        }
        var indegree = Dictionary(uniqueKeysWithValues: graph.keys.map { ($0, 0) })
        for dependencies in graph.values { for target in dependencies where graph[target] != nil { indegree[target, default: 0] += 1 } }
        var queue = indegree.filter { $0.value == 0 }.map(\.key), visited = 0, index = 0
        while index < queue.count {
            let id = queue[index]; index += 1; visited += 1
            for target in graph[id] ?? [] where graph[target] != nil {
                indegree[target, default: 0] -= 1
                if indegree[target] == 0 { queue.append(target) }
            }
        }
        guard visited == graph.count else { throw WorkPlanError.cycle }
    }
    public static func unresolved(_ plan: WorkItemPlan, tasks: [DailyTask]) -> [UUID] {
        let completed = Set(tasks.filter { $0.state == .completed }.map(\.id))
        return plan.dependsOn.filter { !completed.contains($0) }
    }
}
