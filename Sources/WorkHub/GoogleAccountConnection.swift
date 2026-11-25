import Foundation
import Security
import WorkHubCore

/// One explicit Google grant for Gmail metadata and primary-calendar events.
/// Optional email-content consent remains a separate Keychain item.
@MainActor
enum GoogleAccountConnector {
    private static let revision = ConnectionRevision()
    static var readLease: ConnectionReadLease { revision.readLease() }
    static var scopeVersion: UInt64 { revision.current() }
    private static let service = "com.local.workhub.google-account"
    private static let clientKey = "googleAccountDesktopClientID"
    private(set) static var generation = 0
    private(set) static var lastError: String?
    static var clientID: String? { UserDefaults.standard.string(forKey: clientKey) }
    static var isConnected: Bool { clientID != nil }
    static var workScopeID: String {
        let key = "googleAccountWorkScopeID"
        if let value = UserDefaults.standard.string(forKey: key) { return value }
        let value = UUID().uuidString
        UserDefaults.standard.set(value, forKey: key)
        return value
    }

    private struct Credentials: Codable { let refreshToken: String; let clientSecret: String }

    static func connect(clientID: String, clientSecret: String) async throws {
        let expected = revision.beginReplacement()
        do {
            try GoogleCalendarConnector.prepareIdentityNamespace()
            let clientSecret = try GmailOAuthTokenClient.validatedClientSecret(clientSecret)
            let tokens = try await ProviderReadScope.$leases.withValue([revision.readLease(expected: expected)]) {
                try ProviderReadScope.validate()
                return try await GoogleOAuthBrowserFlow.authorize(clientID: clientID, scope: GoogleOAuthScopes.workReadOnly, clientSecret: clientSecret)
            }
            guard let refreshToken = tokens.refreshToken else { throw GmailOAuthError.missingRefreshToken }
            try revision.readLease(expected: expected).validate()
            // A newly consented account replaces older separate connections.
            // In particular, never carry email-content access to another account.
            try GmailConnector.disconnect()
            try GoogleCalendarConnector.disconnect()
            _ = try revision.completeReplacement(ifCurrent: expected) {
                try store(Credentials(refreshToken: refreshToken, clientSecret: clientSecret))
                UserDefaults.standard.set(clientID.trimmingCharacters(in: .whitespacesAndNewlines), forKey: clientKey)
                UserDefaults.standard.set(UUID().uuidString, forKey: "googleAccountWorkScopeID")
                generation &+= 1
                lastError = nil
            }
        } catch {
            try? revision.perform(ifCurrent: expected) { lastError = error.localizedDescription }
            throw error
        }
    }

    static func accessToken() async throws -> String {
        try await ProviderReadScope.$leases.withValue(ProviderReadScope.leases + [readLease]) { try await accessTokenScoped() }
    }
    private static func accessTokenScoped() async throws -> String {
        try ProviderReadScope.validate()
        try NetworkAccessPolicy.requireOnline()
        guard let clientID else { throw GmailOAuthError.invalidClientID }
        let requestGeneration = generation
        let credentials = try await readCredentials()
        let tokens = try await GmailOAuthTokenClient.refresh(clientID: clientID, refreshToken: credentials.refreshToken, clientSecret: credentials.clientSecret)
        try ProviderReadScope.validate()
        guard generation == requestGeneration, isConnected else { throw CancellationError() }
        return tokens.accessToken
    }

    static func clientSecretForAuthorization() async throws -> String { try await readCredentials().clientSecret }

    static func disconnect() throws {
        let expected = revision.beginReplacement()
        try GmailConnector.disconnect()
        try GoogleCalendarConnector.disconnect()
        try revision.perform(ifCurrent: expected) {
        let status = ConnectorCredentialStore.delete(query() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw GmailConnectionError.keychain(status) }
        UserDefaults.standard.removeObject(forKey: clientKey)
        UserDefaults.standard.removeObject(forKey: "googleAccountWorkScopeID")
        generation &+= 1
        lastError = nil
        }
    }

    private static func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "refresh-token"]
    }

    private static func store(_ credentials: Credentials) throws {
        var item = query()
        let data = try JSONEncoder().encode(credentials)
        let lookup = SecItemCopyMatching(item as CFDictionary, nil)
        let status: OSStatus
        if lookup == errSecSuccess {
            status = ConnectorCredentialStore.update(item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        } else if lookup == errSecItemNotFound {
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = ConnectorCredentialStore.add(item as CFDictionary, nil)
        } else { throw GmailConnectionError.keychain(lookup) }
        guard status == errSecSuccess else { throw GmailConnectionError.keychain(status) }
    }

    private static func readCredentials() async throws -> Credentials {
        let data = try await ConnectorCredentialStore.shared.readAsync(service: service, account: "refresh-token")
        guard let credentials = try? JSONDecoder().decode(Credentials.self, from: data),
              !credentials.refreshToken.isEmpty, !credentials.clientSecret.isEmpty else { throw GmailOAuthError.reconnectRequired }
        return credentials
    }
}
