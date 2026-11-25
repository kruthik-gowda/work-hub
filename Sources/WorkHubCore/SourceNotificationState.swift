import Foundation
import CryptoKit

public enum SourceNotificationProvider: String, Codable, Sendable { case gitlab = "GitLab", github = "GitHub", slack = "Slack", gmail = "Gmail", rootly = "Rootly" }

/// Transient, already-permitted source metadata. Text/URLs and route IDs never
/// enter the persisted notification ledger or the OS notification payload.
public struct SourceNotificationEvent: Sendable {
    public let id: String
    public let version: String
    public let provider: SourceNotificationProvider
    public let category: DailyTaskCategory
    public let priority: DailyTaskPriority
    public let occurredAt: Date?
    public let localActionAt: Date?
    public let eligible: Bool
    public let routeID: String
    public init(id: String, version: String, provider: SourceNotificationProvider, category: DailyTaskCategory, priority: DailyTaskPriority, occurredAt: Date?, localActionAt: Date? = nil, eligible: Bool = true, routeID: String) {
        self.id = id; self.version = version; self.provider = provider; self.category = category; self.priority = priority; self.occurredAt = occurredAt; self.localActionAt = localActionAt; self.eligible = eligible; self.routeID = routeID
    }
    public func token(scope: String) -> String { SourceNotificationStateStore.digest(SourceNotificationStateStore.digest(scope)+"|"+SourceNotificationStateStore.digest(id)+"|"+SourceNotificationStateStore.digest(version)+"|"+String(priority.rawValue)) }
    public var representedByLocalAction: Bool {
        guard let action = localActionAt else { return false }
        guard let occurredAt else { return true } // Unknown event age cannot resurrect handled work.
        return occurredAt <= action
    }
}
public struct SourceNotificationFeed: Sendable {
    public let scope: String
    public let events: [SourceNotificationEvent]
    public let fresh: Bool
    public init(scope: String, events: [SourceNotificationEvent], fresh: Bool) { self.scope = scope; self.events = events; self.fresh = fresh }
}
public struct SourceNotificationCandidate: Sendable {
    public let token: String
    public let event: SourceNotificationEvent
}

public enum SourceNotificationStateError: LocalizedError {
    case invalid, newerVersion, changed
    public var errorDescription: String? {
        switch self {
        case .invalid: "Notification history is invalid or too large. Alerts were skipped; source data remains in Inbox. The saved file was not reset."
        case .newerVersion: "Notification history belongs to a newer Work Hub. Alerts are paused; its file was left unchanged."
        case .changed: "These source updates changed before notification delivery. Review the latest Inbox."
        }
    }
}

/// Owner-only hashes, priorities, generation and dates. No source IDs, titles,
/// bodies, URLs, account names or credentials are persisted.
public struct SourceNotificationDocument: Codable, Equatable, Sendable {
    public struct Observation: Codable, Equatable, Sendable { var version: String; var token: String; var priority: DailyTaskPriority; var seenAt: Date }
    public struct Scope: Codable, Equatable, Sendable { var generation: Int; var baselineAt: Date; var checkedAt: Date; var observations: [String: Observation] }
    public struct Pending: Codable, Equatable, Sendable { var scope: String; var item: String; var detectedAt: Date }
    public var schemaVersion = 1
    var generation = 0
    var enabled = false
    var scopes: [String: Scope] = [:]
    var pending: [String: Pending] = [:]
    var delivered: [String: Date] = [:]
    public init() {}
    public var baselineCount: Int { scopes.count }
    public var pendingCount: Int { pending.count }
    public var deliveredCount: Int { delivered.count }
    public var pendingTokens: Set<String> { Set(pending.keys) }
}

public struct SourceNotificationStateStore: Sendable {
    public let fileURL: URL
    public init(fileURL: URL) { self.fileURL = fileURL }
    public static func applicationStore() -> Self { .init(fileURL: DailyTaskStore.applicationStore().fileURL.deletingLastPathComponent().appendingPathComponent("source-notification-state.json")) }
    public static func digest(_ value: String) -> String { SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined() }
    public static func validToken(_ value: String) -> Bool { value.count == 64 && value.allSatisfy { "0123456789abcdef".contains($0) } }
    public func load() throws -> SourceNotificationDocument {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .init() }
        let data = try PrivateLocalStorage.readData(at: fileURL)
        guard data.count <= 4_000_000 else { throw SourceNotificationStateError.invalid }
        let doc: SourceNotificationDocument
        do { doc = try JSONDecoder().decode(SourceNotificationDocument.self, from: data) }
        catch { throw SourceNotificationStateError.invalid }
        guard doc.schemaVersion == 1 else { throw SourceNotificationStateError.newerVersion }
        try validate(doc); return doc
    }
    /// Explicit enable/re-enable resets baselines, not source/task history.
    public func setEnabled(_ enabled: Bool) throws {
        var doc = try load()
        if enabled { guard doc.generation < Int.max else { throw SourceNotificationStateError.invalid }; doc.generation += 1 }
        doc.enabled = enabled; doc.pending = [:]
        try write(doc)
    }
    public func observe(_ feeds: [SourceNotificationFeed], enabled: Bool, now: Date = .now, limit: Int = 50) throws -> [SourceNotificationCandidate] {
        var doc = try load()
        if !enabled {
            if doc.enabled || !doc.pending.isEmpty { doc.enabled = false; doc.pending = [:]; try write(doc) }
            return []
        }
        if !doc.enabled { guard doc.generation < Int.max else { throw SourceNotificationStateError.invalid }; doc.enabled = true; doc.generation += 1 }
        guard now.timeIntervalSince1970.isFinite, feeds.count <= 128, Set(feeds.map(\.scope)).count == feeds.count else { throw SourceNotificationStateError.invalid }
        doc.pending = doc.pending.filter { $0.value.detectedAt <= now && now.timeIntervalSince($0.value.detectedAt) < 86_400 }
        doc.delivered = doc.delivered.filter { $0.value <= now && now.timeIntervalSince($0.value) < 30*86_400 }
        var candidates: [SourceNotificationCandidate] = []
        for feed in feeds where feed.fresh {
            guard !feed.scope.isEmpty, feed.scope.utf8.count <= 16_000, feed.events.count <= 5000, Set(feed.events.map(\.id)).count == feed.events.count else { throw SourceNotificationStateError.invalid }
            let scopeID = Self.digest(feed.scope)
            let currentItems = Set(feed.events.map { Self.digest($0.id) })
            doc.pending = doc.pending.filter { $0.value.scope != scopeID || currentItems.contains($0.value.item) }
            var scope = doc.scopes[scopeID] ?? .init(generation: -1, baselineAt: now, checkedAt: now, observations: [:])
            let baseline = scope.generation != doc.generation || scope.baselineAt > now
            if baseline {
                scope = .init(generation: doc.generation, baselineAt: now, checkedAt: now, observations: [:])
                doc.pending = doc.pending.filter { $0.value.scope != scopeID }
            }
            for event in feed.events {
                guard !event.id.isEmpty, event.id.utf8.count <= 16_000, !event.version.isEmpty, event.version.utf8.count <= 16_000,
                      event.occurredAt.map({ $0.timeIntervalSince1970.isFinite }) ?? true, event.localActionAt.map({ $0.timeIntervalSince1970.isFinite }) ?? true else { throw SourceNotificationStateError.invalid }
                let itemID = Self.digest(event.id), version = Self.digest(event.version), token = event.token(scope: feed.scope)
                let before = scope.observations[itemID]
                let actionable = event.eligible && event.priority >= .high && !event.representedByLocalAction && (event.occurredAt.map { $0 <= now.addingTimeInterval(300) } ?? true)
                if !actionable || before?.token != token { doc.pending = doc.pending.filter { !($0.value.scope == scopeID && $0.value.item == itemID) } }
                let changed = before.map { $0.version != version || event.priority > $0.priority } ?? false
                // Unknown items may be older pagination/expanded report
                // coverage, or an observation evicted by the bounded ledger.
                // Only a date after the previous successful scope observation
                // can establish a newly arriving item without prior identity.
                let newlyDated = before == nil && (event.occurredAt.map { $0 > max(scope.baselineAt, scope.checkedAt) && $0 <= now.addingTimeInterval(300) } ?? false)
                if !baseline && actionable && (changed || newlyDated) && doc.delivered[token] == nil {
                    if doc.pending[token] == nil { doc.pending[token] = .init(scope: scopeID, item: itemID, detectedAt: now) }
                }
                scope.observations[itemID] = .init(version: version, token: token, priority: event.priority, seenAt: now)
                if !baseline && actionable && doc.pending[token] != nil && doc.delivered[token] == nil { candidates.append(.init(token: token, event: event)) }
            }
            scope.checkedAt = now; doc.scopes[scopeID] = scope
        }
        trim(&doc, now: now); try write(doc)
        return Array(candidates.filter { doc.pending[$0.token] != nil }.sorted {
            if $0.event.priority != $1.event.priority { return $0.event.priority > $1.event.priority }
            if $0.event.occurredAt != $1.event.occurredAt { return ($0.event.occurredAt ?? .distantPast) > ($1.event.occurredAt ?? .distantPast) }
            return $0.token < $1.token
        }.prefix(max(0, min(50, limit))))
    }
    public func revalidate(tokens: Set<String>, feeds: [SourceNotificationFeed], now: Date = .now) throws -> [SourceNotificationCandidate] {
        let doc = try load()
        guard doc.enabled else { return [] }
        return feeds.filter(\.fresh).flatMap { feed in feed.events.compactMap { event -> SourceNotificationCandidate? in
            let token = event.token(scope: feed.scope)
            guard tokens.contains(token), let pending = doc.pending[token], pending.detectedAt <= now, now.timeIntervalSince(pending.detectedAt) < 86_400,
                  pending.scope == Self.digest(feed.scope), pending.item == Self.digest(event.id),
                  event.eligible, event.priority >= .high, !event.representedByLocalAction,
                  event.occurredAt.map({ $0 <= now.addingTimeInterval(300) }) ?? true,
                  doc.scopes[pending.scope]?.observations[pending.item]?.token == token else { return nil }
            return .init(token: token, event: event)
        } }
    }
    /// Call only after the notification center accepted the exact batch. A
    /// concurrent replacement/local decision must not consume a newer event.
    public func markDelivered(tokens: Set<String>, now: Date = .now) throws {
        var doc = try load()
        guard doc.enabled, !tokens.isEmpty, tokens.count <= 50, tokens.allSatisfy({ token in
            guard let pending = doc.pending[token] else { return false }
            return pending.detectedAt <= now && now.timeIntervalSince(pending.detectedAt) < 86_400 && doc.scopes[pending.scope]?.observations[pending.item]?.token == token
        }) else { throw SourceNotificationStateError.changed }
        for token in tokens { doc.pending.removeValue(forKey: token); doc.delivered[token] = now }
        trim(&doc, now: now); try write(doc)
    }
    private func trim(_ doc: inout SourceNotificationDocument, now: Date) {
        let scopeIDs = Set(doc.scopes.sorted { $0.value.checkedAt > $1.value.checkedAt }.prefix(128).filter { now.timeIntervalSince($0.value.checkedAt) < 30*86_400 }.map(\.key))
        doc.scopes = doc.scopes.filter { scopeIDs.contains($0.key) }
        var observationKeys = doc.scopes.flatMap { scope, value in value.observations.map { (scope, $0.key, $0.value.seenAt) } }
        observationKeys.sort { $0.2 > $1.2 }
        let retained = Set(observationKeys.prefix(8192).map { $0.0+"|"+$0.1 })
        for key in Array(doc.scopes.keys) {
            let observations = doc.scopes[key]?.observations.filter { retained.contains(key+"|"+$0.key) } ?? [:]
            doc.scopes[key]?.observations = observations
        }
        doc.pending = doc.pending.filter { token, entry in doc.scopes[entry.scope]?.observations[entry.item]?.token == token }
        if doc.pending.count > 8192 { doc.pending = Dictionary(uniqueKeysWithValues: doc.pending.sorted { $0.value.detectedAt > $1.value.detectedAt }.prefix(8192).map { ($0.key, $0.value) }) }
        if doc.delivered.count > 8192 { doc.delivered = Dictionary(uniqueKeysWithValues: doc.delivered.sorted { $0.value > $1.value }.prefix(8192).map { ($0.key, $0.value) }) }
    }
    private func write(_ doc: SourceNotificationDocument) throws {
        try validate(doc)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(doc); guard data.count <= 4_000_000 else { throw SourceNotificationStateError.invalid }
        try PrivateLocalStorage.writeData(data, to: fileURL)
    }
    private func validate(_ doc: SourceNotificationDocument) throws {
        func date(_ date: Date) -> Bool { date.timeIntervalSince1970.isFinite }
        guard doc.schemaVersion == 1, doc.generation >= 0, doc.scopes.count <= 128, doc.pending.count <= 8192, doc.delivered.count <= 8192,
              doc.scopes.reduce(0, { $0+$1.value.observations.count }) <= 8192,
              doc.scopes.allSatisfy({ key, scope in Self.validToken(key) && scope.generation >= 0 && scope.generation <= doc.generation && date(scope.baselineAt) && date(scope.checkedAt) && scope.observations.allSatisfy { item, value in Self.validToken(item) && Self.validToken(value.version) && Self.validToken(value.token) && date(value.seenAt) } }),
              doc.pending.allSatisfy({ key, value in Self.validToken(key) && Self.validToken(value.scope) && Self.validToken(value.item) && date(value.detectedAt) }),
              doc.delivered.allSatisfy({ Self.validToken($0.key) && date($0.value) }) else { throw SourceNotificationStateError.invalid }
    }
}
