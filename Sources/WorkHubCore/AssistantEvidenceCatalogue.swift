import Foundation

/// A host-created record. Source text never supplies references, links or task
/// targets. Links/UUIDs remain in this catalogue unless explicitly in the body.
public struct AssistantEvidenceRecord: Sendable {
    public let reference: String
    public let body: String
    public let category: LocalWorkAssistantChat.InsightCategory?
    public let link: URL?
    public let localTaskID: UUID?
    /// A specific host topic hint, distinct from a generic provider family.
    /// It only guides the visible badge, never urgency or action authority.
    public let hasSpecificTopic: Bool
    public let isLocalUnsentDraft: Bool
    public init(reference: String, body: String, category: LocalWorkAssistantChat.InsightCategory? = nil, link: URL? = nil, localTaskID: UUID? = nil, hasSpecificTopic: Bool = false, isLocalUnsentDraft: Bool = false) {
        self.reference = reference; self.body = body; self.category = category; self.link = link; self.localTaskID = localTaskID
        self.isLocalUnsentDraft = isLocalUnsentDraft
        self.hasSpecificTopic = hasSpecificTopic
    }
}

public enum AssistantEvidenceError: LocalizedError {
    case invalid, duplicate
    public var errorDescription: String? {
        switch self {
        case .invalid: "The selected source evidence could not be prepared safely. No model request was sent."
        case .duplicate: "Two selected records used the same source reference. Their links were not combined; no model request was sent."
        }
    }
}

/// Render before balancing/model-window fitting. A fresh per-question tag and
/// exact complete fragment lines distinguish real retained records from labels
/// copied into untrusted message/email text. No substring reference matching.
public struct AssistantEvidenceCatalogue: Sendable {
    public struct Fitted: Sendable {
        public let references: Set<String>
        public let categories: [String: LocalWorkAssistantChat.InsightCategory]
        public let specificTopics: [String: LocalWorkAssistantChat.InsightCategory]
        public let localUnsentDraftReferences: Set<String>
        public let links: [String: URL]
        public let localTaskIDs: Set<UUID>
        public let isPartial: Bool
        public let retainedParts: Int
        public let totalParts: Int
        public let totalContentRecords: Int
    }
    private struct Rendered: Sendable {
        let record: AssistantEvidenceRecord
        let lines: [String]
        let truncated: Bool
    }
    public static let maximumRecords = 500
    public static let maximumRecordBytes = 16_000
    private let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    private var records: [String: Rendered] = [:]
    public init() {}
    public static func isReference(_ value: String) -> Bool {
        guard let range = value.range(of: #"^\[(?:SC|SF|GE|[TGMSDCPHARWVQE])[1-9][0-9]{0,3}\]$"#, options: .regularExpression) else { return false }
        return range == value.startIndex..<value.endIndex
    }
    public mutating func render(_ record: AssistantEvidenceRecord) throws -> String {
        guard Self.isReference(record.reference), records.count < Self.maximumRecords,
              !record.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              record.localTaskID == nil || record.reference.hasPrefix("[T"),
              !record.hasSpecificTopic || record.category.map({ ![.general, .uncertain, .task, .FYI].contains($0) }) == true,
              record.link.map({ $0.scheme == "https" && $0.host?.isEmpty == false && $0.user == nil && $0.password == nil }) ?? true else { throw AssistantEvidenceError.invalid }
        guard records[record.reference] == nil else { throw AssistantEvidenceError.duplicate }
        let cleaned = Self.singleLine(record.body), normalized = cleaned.text
        guard !normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AssistantEvidenceError.invalid }
        var chunks: [String] = [], chunk = "", chunkBytes = 0, keptBytes = 0, truncated = cleaned.truncated
        for scalar in normalized.unicodeScalars {
            let bytes = scalar.utf8.count
            guard keptBytes + bytes <= Self.maximumRecordBytes else { truncated = true; break }
            if chunkBytes + bytes > 128 { chunks.append(chunk); chunk = ""; chunkBytes = 0 }
            chunk.unicodeScalars.append(scalar); chunkBytes += bytes; keptBytes += bytes
        }
        if !chunk.isEmpty { chunks.append(chunk) }
        if truncated { chunks.append("PARTIAL: further text in this record was omitted before prompt fitting.") }
        let lines = chunks.enumerated().map { index, body in
            "\(record.reference) part \(index+1)/\(chunks.count) · \(body)  ‹\(nonce)›"
        }
        records[record.reference] = .init(record: record, lines: lines, truncated: truncated)
        return lines.joined(separator: "\n")
    }
    public mutating func render(_ values: [AssistantEvidenceRecord]) throws -> String {
        let blocks = try values.map { try render($0) }
        return try interleaved(blocks)
    }
    /// Give each prepared record an anchor before adding continuations. Only
    /// exact lines produced by this catalogue may enter the interleaving.
    public func interleaved(_ blocks: [String]) throws -> String {
        let known = Dictionary(uniqueKeysWithValues: records.values.flatMap { value in value.lines.map { ($0, value.record.reference) } })
        var order: [String] = [], groups: [String: [String]] = [:], seen = Set<String>()
        for block in blocks where !block.isEmpty {
            for line in block.components(separatedBy: "\n") {
                guard let ref = known[line] else { throw AssistantEvidenceError.invalid }
                guard seen.insert(line).inserted else { throw AssistantEvidenceError.duplicate }
                if groups[ref] == nil { order.append(ref) }
                groups[ref, default: []].append(line)
            }
        }
        var lines: [String] = []
        for index in 0..<(groups.values.map(\.count).max() ?? 0) {
            for ref in order { if let group = groups[ref], index < group.count { lines.append(group[index]) } }
        }
        return lines.joined(separator: "\n")
    }
    public func fitted(to context: String) -> Fitted {
        let supplied = Set(context.components(separatedBy: .newlines))
        var references = Set<String>(), categories: [String: LocalWorkAssistantChat.InsightCategory] = [:], specificTopics: [String: LocalWorkAssistantChat.InsightCategory] = [:], links: [String: URL] = [:], taskIDs = Set<UUID>()
        var localUnsentDraftReferences = Set<String>()
        var retained = 0, total = 0, partial = false
        for (reference, value) in records {
            let present = value.lines.filter(supplied.contains).count
            retained += present; total += value.lines.count
            partial = partial || value.truncated || present < value.lines.count
            // The first fragment establishes this record's identity. A later
            // fragment alone or a copied [reference] label grants no citation.
            guard let first = value.lines.first, supplied.contains(first) else { continue }
            references.insert(reference)
            if value.record.isLocalUnsentDraft { localUnsentDraftReferences.insert(reference) }
            categories[reference] = value.record.category
            if value.record.hasSpecificTopic, present == value.lines.count, !value.truncated { specificTopics[reference] = value.record.category }
            links[reference] = value.record.link
            // Legacy model task actions require the whole target record, not
            // a UUID mentioned in another source or an omitted task detail.
            if present == value.lines.count, !value.truncated, let id = value.record.localTaskID { taskIDs.insert(id) }
        }
        return .init(references: references, categories: categories, specificTopics: specificTopics, localUnsentDraftReferences: localUnsentDraftReferences, links: links, localTaskIDs: taskIDs, isPartial: partial, retainedParts: retained, totalParts: total, totalContentRecords: records.keys.filter { !$0.hasPrefix("[V") }.count)
    }
    public func removingTags(from text: String) -> String {
        let pattern = #"(?:‹|\\u2039)"#+nonce+#"(?:›|\\u203[aA])"#
        return text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
    }
    private static func singleLine(_ input: String) -> (text: String, truncated: Bool) {
        var value = "", bytes = 0
        for scalar in input.unicodeScalars {
            let addition: String
            if CharacterSet.newlines.contains(scalar) { addition = " ↵ " }
            else if scalar == "\t" { addition = " " }
            else if !CharacterSet.controlCharacters.contains(scalar) { addition = String(scalar) }
            else { continue }
            guard bytes+addition.utf8.count <= maximumRecordBytes else { return (value, true) }
            value += addition; bytes += addition.utf8.count
        }
        return (value, false)
    }
}

/// Captures the app's reviewed local records once. Provider caches, inventory,
/// alert preferences and other unselected sources cannot invalidate it.
public struct AssistantLocalWorkSelection: Sendable {
    public let snapshot: WorkbenchSnapshot
    public init(_ value: WorkbenchSnapshot) {
        let items = value.tasks.map { WorkbenchItem(id: "task:"+$0.id.uuidString, title: $0.title, kind: .task, active: $0.state == .open, version: nil) } + value.notes.map { WorkbenchItem(id: "note:"+$0.id.uuidString, title: $0.title, kind: .note, active: true, version: nil) }
        snapshot = .init(tasks: value.tasks, organization: value.organization, workflow: value.workflow,
                         items: items, notes: value.notes)
    }
    public func isCurrent(_ value: WorkbenchSnapshot) -> Bool {
        snapshot.tasks == value.tasks && snapshot.organization == value.organization && snapshot.workflow == value.workflow && snapshot.notes == value.notes
    }
}
