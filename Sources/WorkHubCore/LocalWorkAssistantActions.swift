import Foundation

/// The complete set of writes a local assistant may propose. Model output is
/// parsed into these types before the UI can show or approve it.
public enum LocalWorkAssistantAction: Equatable, Sendable {
    case addTodayTask(title: String, detail: String, priority: DailyTaskPriority, category: DailyTaskCategory)
    case editTodayTask(id: UUID, title: String?, detail: String?, priority: DailyTaskPriority?, category: DailyTaskCategory?)
    case completeTodayTask(id: UUID)
    case deferTodayTask(id: UUID)
    case setSlackStatus(text: String, emoji: String, expiresAt: Date?)
    case clearSlackStatus
    case workbench(WorkbenchCommand)
}

/// An in-memory, expiring proposal. Proposals are deliberately not Codable or
/// persisted so a relaunch can never replay a pending model action.
public struct LocalWorkAssistantProposal: Equatable, Sendable {
    public let id: UUID
    public let action: LocalWorkAssistantAction
    public let createdAt: Date
    public let expiresAt: Date
    public let targetFingerprint: String?

    fileprivate init(id: UUID = UUID(), action: LocalWorkAssistantAction, createdAt: Date, targetFingerprint: String? = nil) {
        self.id = id
        self.action = action
        self.createdAt = createdAt
        self.expiresAt = createdAt.addingTimeInterval(5 * 60)
        self.targetFingerprint = targetFingerprint
    }

    /// Call only from the explicit approval control for this proposal.
    public func approve(at date: Date = .now) throws -> LocalWorkAssistantApproval {
        guard date >= createdAt, date < expiresAt else { throw LocalWorkAssistantActionError.proposalExpired }
        return LocalWorkAssistantApproval(proposalID: id, action: action, expiresAt: expiresAt)
    }
}

/// A capability tied to one immutable proposal and its expiry. Connector/UI
/// write methods must require this value and validate it immediately before
/// making a request or changing local task state.
public struct LocalWorkAssistantApproval: Equatable, Sendable {
    public let proposalID: UUID
    public let action: LocalWorkAssistantAction
    public let expiresAt: Date

    fileprivate init(proposalID: UUID, action: LocalWorkAssistantAction, expiresAt: Date) {
        self.proposalID = proposalID
        self.action = action
        self.expiresAt = expiresAt
    }

    public func authorizes(_ proposal: LocalWorkAssistantProposal, at date: Date = .now) -> Bool {
        proposalID == proposal.id && action == proposal.action && date < expiresAt && date < proposal.expiresAt
    }
}

public enum LocalWorkAssistantActionParser {
    private static let maximumResponseBytes = 8_000
    private static let maximumActions = 3
    public static func workbenchProposal(_ command: WorkbenchCommand, snapshot: WorkbenchSnapshot, now: Date = .now) throws -> LocalWorkAssistantProposal {
        LocalWorkAssistantProposal(action: .workbench(command), createdAt: now, targetFingerprint: try snapshot.fingerprint(for: command))
    }

    /// Parses only a small allowlist of structured actions. Unknown action
    /// names, extra fields, malformed values, and task IDs outside the current
    /// Today list are rejected before a proposal reaches the UI.
    public static func parse(
        _ json: String,
        existingTodayTaskIDs: Set<UUID>,
        now: Date = .now
    ) throws -> [LocalWorkAssistantProposal] {
        guard json.utf8.count <= maximumResponseBytes,
              let data = json.data(using: .utf8),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(root.keys) == ["actions"],
              let rawActions = root["actions"] as? [[String: Any]],
              rawActions.count <= maximumActions else {
            throw LocalWorkAssistantActionError.invalidResponse
        }

        return try rawActions.map { raw in
            guard let type = raw["type"] as? String else { throw LocalWorkAssistantActionError.invalidAction }
            let action: LocalWorkAssistantAction
            switch type {
            case "add_today_task":
                let legacyKeys: Set<String> = ["type", "title", "detail", "priority"]
                let categorizedKeys = legacyKeys.union(["category"])
                guard Set(raw.keys) == legacyKeys || Set(raw.keys) == categorizedKeys,
                      let title = boundedString(raw["title"], maximum: 120), !title.isEmpty,
                      let detail = boundedString(raw["detail"], maximum: 240),
                      let rawPriority = raw["priority"] as? String,
                      let priority = parsePriority(rawPriority) else {
                    throw LocalWorkAssistantActionError.invalidAction
                }
                let category: DailyTaskCategory
                if let rawCategory = raw["category"] {
                    guard let value = rawCategory as? String, let parsed = DailyTaskCategory(rawValue: value) else {
                        throw LocalWorkAssistantActionError.invalidAction
                    }
                    category = parsed
                } else {
                    category = .task
                }
                action = .addTodayTask(title: title, detail: detail, priority: priority, category: category)
            case "complete_today_task":
                guard Set(raw.keys) == ["type", "task_id"],
                      let rawID = raw["task_id"] as? String,
                      let id = UUID(uuidString: rawID), existingTodayTaskIDs.contains(id) else {
                    throw LocalWorkAssistantActionError.invalidAction
                }
                action = .completeTodayTask(id: id)
            case "edit_today_task":
                let allowed: Set<String> = ["type", "task_id", "title", "detail", "priority", "category"]
                guard Set(raw.keys).isSubset(of: allowed),
                      Set(raw.keys).isSuperset(of: ["type", "task_id"]),
                      let rawID = raw["task_id"] as? String,
                      let id = UUID(uuidString: rawID), existingTodayTaskIDs.contains(id) else {
                    throw LocalWorkAssistantActionError.invalidAction
                }
                let title: String?
                if let value = raw["title"] {
                    guard let parsed = boundedString(value, maximum: 120), !parsed.isEmpty else { throw LocalWorkAssistantActionError.invalidAction }
                    title = parsed
                } else { title = nil }
                let detail: String?
                if let value = raw["detail"] {
                    guard let parsed = boundedString(value, maximum: 240) else { throw LocalWorkAssistantActionError.invalidAction }
                    detail = parsed
                } else { detail = nil }
                let priority: DailyTaskPriority?
                if let value = raw["priority"] {
                    guard let rawPriority = value as? String, let parsed = parsePriority(rawPriority) else { throw LocalWorkAssistantActionError.invalidAction }
                    priority = parsed
                } else { priority = nil }
                let category: DailyTaskCategory?
                if let value = raw["category"] {
                    guard let rawCategory = value as? String, let parsed = DailyTaskCategory(rawValue: rawCategory) else { throw LocalWorkAssistantActionError.invalidAction }
                    category = parsed
                } else { category = nil }
                guard title != nil || detail != nil || priority != nil || category != nil else { throw LocalWorkAssistantActionError.invalidAction }
                action = .editTodayTask(id: id, title: title, detail: detail, priority: priority, category: category)
            case "defer_today_task":
                guard Set(raw.keys) == ["type", "task_id"],
                      let rawID = raw["task_id"] as? String,
                      let id = UUID(uuidString: rawID), existingTodayTaskIDs.contains(id) else {
                    throw LocalWorkAssistantActionError.invalidAction
                }
                action = .deferTodayTask(id: id)
            case "set_slack_status":
                guard Set(raw.keys) == ["type", "text", "emoji", "expires_at"],
                      let text = boundedString(raw["text"], maximum: 100), !text.isEmpty,
                      let emoji = boundedString(raw["emoji"], maximum: 32),
                      let expiration = raw["expires_at"] else {
                    throw LocalWorkAssistantActionError.invalidAction
                }
                let expiresAt: Date?
                if expiration is NSNull { expiresAt = nil }
                else if let timestamp = expiration as? NSNumber, timestamp.doubleValue.isFinite, timestamp.doubleValue > now.timeIntervalSince1970 {
                    expiresAt = Date(timeIntervalSince1970: timestamp.doubleValue)
                } else { throw LocalWorkAssistantActionError.invalidAction }
                action = .setSlackStatus(text: text, emoji: emoji, expiresAt: expiresAt)
            case "clear_slack_status":
                guard Set(raw.keys) == ["type"] else { throw LocalWorkAssistantActionError.invalidAction }
                action = .clearSlackStatus
            default:
                throw LocalWorkAssistantActionError.invalidAction
            }
            return LocalWorkAssistantProposal(action: action, createdAt: now)
        }
    }

    private static func boundedString(_ value: Any?, maximum: Int) -> String? {
        guard let value = value as? String,
              value == value.trimmingCharacters(in: .whitespacesAndNewlines),
              value.count <= maximum,
              !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return value
    }

    private static func parsePriority(_ value: String) -> DailyTaskPriority? {
        switch value {
        case "routine": .routine
        case "normal": .normal
        case "high": .high
        case "urgent": .urgent
        default: nil
        }
    }
}

public enum LocalWorkAssistantActionError: LocalizedError {
    case invalidResponse
    case invalidAction
    case proposalExpired

    public var errorDescription: String? {
        switch self {
        case .invalidResponse: "The local assistant returned an invalid or oversized action response."
        case .invalidAction: "The local assistant proposed an unsupported or invalid action."
        case .proposalExpired: "This action preview expired. Ask the local assistant to propose it again."
        }
    }
}
