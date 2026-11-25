import Foundation
import Security
import WorkHubCore

@MainActor
enum GoogleCalendarConnector {
    private static let revision = ConnectionRevision()
    private static let service = "com.local.workhub.google-calendar"
    private static let clientKey = "googleCalendarDesktopClientID"
    private static let successKey = "googleCalendarLastSuccess"
    private static var generation = 0
    static var scopeVersion: Int { generation }
    private static var refreshing = false
    private(set) static var snapshot: GoogleCalendarSnapshot?
    private(set) static var lastError: String?
    static var clientID: String? { GoogleAccountConnector.clientID ?? UserDefaults.standard.string(forKey: clientKey) }
    // Reading connection state must never trigger a Keychain dialog.
    static var isConnected: Bool { clientID != nil }
    static var lastSuccess: Date? { UserDefaults.standard.object(forKey: successKey) as? Date }

    private static let legacyScopeKey = "googleCalendarConnectionScopeID"
    private static let adoptionConsumedKey = "googleCalendarLegacyAdoptionConsumedV1"
    static var currentScopeID: String? {
        if GoogleAccountConnector.isConnected { return GoogleAccountConnector.workScopeID }
        guard UserDefaults.standard.string(forKey: clientKey) != nil else { return nil }
        if let value = UserDefaults.standard.string(forKey: legacyScopeKey) { return value }
        let value = UUID().uuidString; UserDefaults.standard.set(value, forKey: legacyScopeKey); return value
    }
    static var currentScopeDigest: String? { currentScopeID.map(SourceNotificationStateStore.digest) }
    static var currentSnapshot: GoogleCalendarSnapshot? { snapshot.flatMap { $0.scopeDigest == currentScopeDigest ? $0 : nil } }
    static func prepareIdentityNamespace() throws {
        let defaults = UserDefaults.standard
        let existing = currentScopeID
        let allowAdoption = !defaults.bool(forKey: adoptionConsumedKey)
        // Consume before I/O: a failed first write/crash must not adopt a later
        // replacement account as the owner of older unscoped local choices.
        defaults.set(true, forKey: adoptionConsumedKey)
        try CalendarSourceIdentityStore.applicationStore().prepare(existingConnectionScope: allowAdoption ? existing : nil)
    }

    struct IdentityRepairSession {
        let preview: CalendarIdentityRepairPreview
        let scopeID: String?
        let calendarGeneration: Int
        let googleGeneration: Int
    }
    static func previewIdentityRepair() throws -> IdentityRepairSession {
        let store = CalendarIdentityRepairStore(identityStore: .applicationStore())
        return .init(preview: try store.preview(), scopeID: currentScopeID, calendarGeneration: generation, googleGeneration: GoogleAccountConnector.generation)
    }
    static func repairIdentity(_ session: IdentityRepairSession) throws {
        guard session.scopeID == currentScopeID, session.calendarGeneration == generation, session.googleGeneration == GoogleAccountConnector.generation else { throw ProviderReadScopeError.changed }
        try revision.invalidate {
            // A disk error can be reported after an atomic rename. Discard
            // cached legacy IDs before attempting the metadata write, too.
            generation &+= 1; snapshot = nil
            lastError = "Calendar identity repair needs a fresh check. Review repair status before refreshing."
            try CalendarIdentityRepairStore(identityStore: .applicationStore()).repair(session.preview)
            UserDefaults.standard.set(true, forKey: adoptionConsumedKey)
            lastError = nil
        }
    }

    static func connect(clientID: String) async throws {
        let expected = revision.beginReplacement()
        try prepareIdentityNamespace()
        let tokens = try await ProviderReadScope.$leases.withValue([revision.readLease(expected: expected)]) {
            try ProviderReadScope.validate()
            return try await GoogleOAuthBrowserFlow.authorize(clientID: clientID, scope: GoogleCalendarAPIClient.readOnlyScope)
        }
        guard let refreshToken = tokens.refreshToken else { throw GmailOAuthError.missingRefreshToken }
        _ = try revision.completeReplacement(ifCurrent: expected) {
        try store(refreshToken)
        UserDefaults.standard.set(UUID().uuidString, forKey: legacyScopeKey)
        generation &+= 1
        snapshot = nil
        lastError = nil
        UserDefaults.standard.set(clientID.trimmingCharacters(in: .whitespacesAndNewlines), forKey: clientKey)
        UserDefaults.standard.removeObject(forKey: successKey)
        }
    }

    static func refresh() async throws -> GoogleCalendarSnapshot {
        try await ProviderReadScope.$leases.withValue([revision.readLease(), GoogleAccountConnector.readLease]) {
            try ProviderReadScope.validate()
            return try await refreshScoped()
        }
    }
    private static func refreshScoped() async throws -> GoogleCalendarSnapshot {
        try NetworkAccessPolicy.requireOnline()
        guard let clientID else { throw GmailOAuthError.invalidClientID }
        let scope = currentScopeID
        guard !refreshing else { throw GoogleCalendarConnectionError.refreshInProgress }
        refreshing = true
        let requestGeneration = generation
        let googleGeneration = GoogleAccountConnector.generation
        defer { refreshing = false }
        do {
            try prepareIdentityNamespace()
            guard let scope else { throw CalendarSourceIdentityError.notPrepared }
            let identity = try CalendarSourceIdentityStore.applicationStore().identity(for: scope)
            let accessToken: String
            if GoogleAccountConnector.isConnected { accessToken = try await GoogleAccountConnector.accessToken() }
            else { accessToken = try await GmailOAuthTokenClient.refresh(clientID: clientID, refreshToken: readToken()).accessToken }
            let result = try await GoogleCalendarAPIClient.fetch(accessToken: accessToken, identity: identity)
            try ProviderReadScope.validate()
            guard generation == requestGeneration, GoogleAccountConnector.generation == googleGeneration, currentScopeID == scope, isConnected else { throw CancellationError() }
            snapshot = result
            lastError = nil
            UserDefaults.standard.set(result.refreshedAt, forKey: successKey)
            SourceSyncLedger.recordBestEffort(source: "Google Calendar", outcome: result.isPartial ? .partial : .success, at: result.refreshedAt)
            return result
        } catch {
            if ProviderReadScope.isCurrent, generation == requestGeneration, GoogleAccountConnector.generation == googleGeneration, isConnected {
                lastError = String(error.localizedDescription.prefix(240))
                SourceSyncLedger.recordBestEffort(source: "Google Calendar", outcome: .unavailable)
            }
            throw error
        }
    }

    static func disconnect() throws {
        try? prepareIdentityNamespace() // Credential removal must remain available on a metadata error.
        try revision.invalidate {
        let status = ConnectorCredentialStore.delete(query() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw GmailConnectionError.keychain(status) }
        generation &+= 1
        snapshot = nil
        lastError = nil
        UserDefaults.standard.removeObject(forKey: clientKey)
        UserDefaults.standard.removeObject(forKey: legacyScopeKey)
        UserDefaults.standard.removeObject(forKey: successKey)
        }
    }

    private static func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "refresh-token"]
    }
    private static func store(_ token: String) throws {
        var item = query()
        let value = Data(token.utf8)
        let lookup = SecItemCopyMatching(item as CFDictionary, nil)
        let status: OSStatus
        if lookup == errSecSuccess { status = ConnectorCredentialStore.update(item as CFDictionary, [kSecValueData as String: value] as CFDictionary) }
        else if lookup == errSecItemNotFound {
            item[kSecValueData as String] = value
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = ConnectorCredentialStore.add(item as CFDictionary, nil)
        } else { throw GmailConnectionError.keychain(lookup) }
        guard status == errSecSuccess else { throw GmailConnectionError.keychain(status) }
    }
    private static func readToken() async throws -> String {
        let data = try await ConnectorCredentialStore.shared.readAsync(service: service, account: "refresh-token")
        guard let token = String(data: data, encoding: .utf8), !token.isEmpty else { throw ConnectorCredentialError.keychain(errSecDecode) }
        return token
    }
}

enum GoogleCalendarConnectionError: LocalizedError {
    case refreshInProgress
    var errorDescription: String? { "A Google Calendar refresh is already running." }
}

/// A single active meeting source prevents duplicate Google meetings from EventKit sync.
@MainActor
enum MeetingCalendar {
    static var isConnected: Bool { GoogleCalendarConnector.isConnected || (CalendarConnector.isEnabled && CalendarConnector.hasFullAccess) }
    static var sourceName: String { GoogleCalendarConnector.isConnected ? "Google Calendar" : "Calendar" }
    static var hasSnapshot: Bool { GoogleCalendarConnector.isConnected ? GoogleCalendarConnector.currentSnapshot != nil : isConnected }
    static var permitsAttention: Bool {
        guard GoogleCalendarConnector.isConnected else { return isConnected }
        guard let snapshot = GoogleCalendarConnector.currentSnapshot else { return false }
        return GoogleCalendarConnector.lastError == nil && !snapshot.isPartial && !SourceFreshness.isStale(lastSuccess: snapshot.refreshedAt, staleAfter: ReadOnlySourceRefreshDisclosure.staleAfter(offlineOnly: NetworkAccessPolicy.isOfflineOnly))
    }
    static var status: String {
        guard GoogleCalendarConnector.isConnected else { return "macOS Calendar · read locally" }
        let cached = GoogleCalendarConnector.currentSnapshot.map { " · last checked \($0.refreshedAt.formatted(date: .abbreviated, time: .shortened))" } ?? " · refresh to load events on this launch"
        if let error = GoogleCalendarConnector.lastError { return "Google Calendar unavailable: \(error). Cached events may be stale\(cached)" }
        let partial = GoogleCalendarConnector.currentSnapshot?.isPartial == true ? " · partial coverage" : ""
        let stale = GoogleCalendarConnector.currentSnapshot.map {
            SourceFreshness.isStale(lastSuccess: $0.refreshedAt, staleAfter: ReadOnlySourceRefreshDisclosure.staleAfter(offlineOnly: NetworkAccessPolicy.isOfflineOnly))
        } == true ? " · stale; refresh before relying on this schedule" : ""
        return "Google Calendar · primary calendar\(cached)\(partial)\(stale)"
    }
    static func upcomingEvents(from start: Date = .now, through end: Date? = nil) -> [MeetingSummary] {
        if GoogleCalendarConnector.isConnected {
            let horizon = end ?? start.addingTimeInterval(24 * 60 * 60)
            return (GoogleCalendarConnector.currentSnapshot?.meetings ?? []).filter { $0.endsAt > start && $0.startsAt < horizon }
        }
        return CalendarConnector.upcomingEvents(from: start, through: end)
    }
}
