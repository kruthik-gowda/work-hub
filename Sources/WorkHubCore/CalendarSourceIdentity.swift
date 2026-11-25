import Foundation

public enum CalendarSourceIdentityError: LocalizedError {
    case invalid, newerVersion, notPrepared
    public var errorDescription: String? {
        switch self {
        case .invalid: "Saved Calendar identity is invalid or unreadable. Calendar reads were skipped; existing tasks and choices were kept."
        case .newerVersion: "Saved Calendar identity belongs to a newer Work Hub. Calendar reads are paused and its file was left unchanged."
        case .notPrepared: "Calendar's account namespace has not been prepared. No event choices were reassigned."
        }
    }
}

/// Only the scope store may enable the legacy namespace. New callers can
/// construct a scoped identity, never accidentally default to unscoped IDs.
public struct CalendarEventIdentity: Sendable {
    public let scopeDigest: String
    public let usesLegacyNamespace: Bool
    fileprivate init(scopeDigest: String, legacy: Bool) { self.scopeDigest = scopeDigest; usesLegacyNamespace = legacy }
    public static func scoped(scopeID: String) throws -> Self {
        guard !scopeID.isEmpty, scopeID.utf8.count <= 4096 else { throw CalendarSourceIdentityError.invalid }
        return .init(scopeDigest: SourceNotificationStateStore.digest(scopeID), legacy: false)
    }
    public func occurrenceID(eventID: String, startsAt: Date, endsAt: Date) -> String {
        let prefix = usesLegacyNamespace ? "google-primary:" : "google-primary@"+scopeDigest+":"
        return MeetingSummary.occurrenceID(eventIdentifier: prefix+eventID, calendarItemIdentifier: nil, startsAt: startsAt, endsAt: endsAt)
    }
}

/// One owner-only binding of the pre-scope Calendar namespace to the exact
/// configured connection present on upgrade. No event IDs, names or accounts
/// are stored here, and existing work/action stores are never rewritten.
public struct CalendarSourceIdentityDocument: Codable, Equatable, Sendable {
    public var schemaVersion = 1
    public var initialized = false
    public var legacyScopeDigest: String?
    public init() {}
}
public struct CalendarSourceIdentityStore: Sendable {
    public let fileURL: URL
    public init(fileURL: URL) { self.fileURL = fileURL }
    public static func applicationStore() -> Self { .init(fileURL: DailyTaskStore.applicationStore().fileURL.deletingLastPathComponent().appendingPathComponent("calendar-source-identity.json")) }
    public func load() throws -> CalendarSourceIdentityDocument {
        try LocalWorkRecoveryGate.locked {
            let data: Data
            do { guard let value = try OwnerLocalFileIO.read(fileURL, maximumBytes: 128_000) else { return .init() }; data = value }
            catch { throw CalendarSourceIdentityError.invalid }
            struct Header: Decodable { let schemaVersion: Int }
            guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw CalendarSourceIdentityError.invalid }
            guard header.schemaVersion == 1 else { throw CalendarSourceIdentityError.newerVersion }
            guard data.count <= 16_000,
                  let value = try? JSONDecoder().decode(CalendarSourceIdentityDocument.self, from: data),
                  value.legacyScopeDigest.map(SourceNotificationStateStore.validToken) ?? true,
                  value.initialized || value.legacyScopeDigest == nil else { throw CalendarSourceIdentityError.invalid }
            return value
        }
    }
    public func prepare(existingConnectionScope: String?) throws {
        try LocalWorkRecoveryGate.locked {
            var value = try load()
            guard !value.initialized else { return }
            if let scope = existingConnectionScope { value.legacyScopeDigest = try CalendarEventIdentity.scoped(scopeID: scope).scopeDigest }
            value.initialized = true
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            try PrivateLocalStorage.writeData(encoder.encode(value), to: fileURL)
        }
    }
    public func identity(for scopeID: String) throws -> CalendarEventIdentity {
        let value = try load(), scoped = try CalendarEventIdentity.scoped(scopeID: scopeID)
        guard value.initialized else { throw CalendarSourceIdentityError.notPrepared }
        return .init(scopeDigest: scoped.scopeDigest, legacy: value.legacyScopeDigest == scoped.scopeDigest)
    }
}
