import AppKit
import Foundation
import Network
import Security
import WorkHubCore

enum GmailConnectionError: LocalizedError {
    case keychain(OSStatus)
    case listener(String)
    case callbackTimeout
    case invalidCallback

    var errorDescription: String? {
        switch self {
        case .keychain(let status): "macOS Keychain error (\(status))."
        case .listener(let reason): "Could not start Google’s local sign-in callback: \(reason)"
        case .callbackTimeout: "Google sign-in did not finish. Try connecting Google again."
        case .invalidCallback: "Google returned an incomplete local sign-in callback. No credentials were saved."
        }
    }
}

@MainActor
enum GmailConnector {
    private static let revision = ConnectionRevision()
    private static var readLeases: [ConnectionReadLease] { [revision.readLease(), GoogleAccountConnector.readLease] }
    private static let service = "com.local.workhub.gmail"
    private static let refreshTokenAccount = "refresh-token"
    private static let assistantContentAccount = "assistant-content-refresh-token"
    private static let clientIDDefaultsKey = "gmailOAuthDesktopClientID"
    private static let lastSuccessKey = "gmailAttentionLastSuccess"
    private static var generation = 0
    static var scopeVersion: Int { generation }
    static var workScopeID: String {
        if GoogleAccountConnector.isConnected { return GoogleAccountConnector.workScopeID }
        let key = "gmailLegacyWorkScopeID"
        if let value = UserDefaults.standard.string(forKey: key) { return value }
        // Preserve the namespace used by existing separate Gmail connections.
        let value = UserDefaults.standard.string(forKey: "googleAccountWorkScopeID") ?? UUID().uuidString
        UserDefaults.standard.set(value, forKey: key)
        return value
    }
    static var readScope: String { String(revision.current())+"|"+String(GoogleAccountConnector.scopeVersion)+"|"+workScopeID }

    static var clientID: String? { GoogleAccountConnector.clientID ?? UserDefaults.standard.string(forKey: clientIDDefaultsKey) }
    static var isConnected: Bool { clientID != nil }
    static var hasAssistantContentAccess: Bool { UserDefaults.standard.bool(forKey: "gmailAssistantContentEnabled") }
    static var lastSuccess: Date? { UserDefaults.standard.object(forKey: lastSuccessKey) as? Date }

    @MainActor
    static func connect(clientID: String) async throws {
        try await authorize(clientID: clientID, scope: GmailAPIClient.metadataScope, account: refreshTokenAccount)
    }

    @MainActor
    static func connectAssistantContent(clientID: String) async throws {
        guard isConnected else { throw GmailOAuthError.assistantContentAccessRequired }
        try await authorize(clientID: clientID, scope: GmailAPIClient.readOnlyScope, account: assistantContentAccount)
    }

    @MainActor
    private static func authorize(clientID: String, scope: String, account: String) async throws {
        let expected = revision.beginReplacement()
        try await ProviderReadScope.$leases.withValue([revision.readLease(expected: expected), GoogleAccountConnector.readLease]) {
        try ProviderReadScope.validate()
        let expectedMailbox = account == assistantContentAccount ? try await GmailAPIClient.mailboxIdentity(accessToken: accessToken(account: refreshTokenAccount)) : nil
        let secret = GoogleAccountConnector.isConnected ? try await GoogleAccountConnector.clientSecretForAuthorization() : nil
        let tokens = try await GoogleOAuthBrowserFlow.authorize(clientID: clientID, scope: scope, clientSecret: secret)
        guard let refreshToken = tokens.refreshToken else { throw GmailOAuthError.missingRefreshToken }
        if let expectedMailbox {
            guard try await GmailAPIClient.mailboxIdentity(accessToken: tokens.accessToken) == expectedMailbox else { throw GmailAPIError.accountMismatch }
        }
        try ProviderReadScope.validate()
        _ = try revision.completeReplacement(ifCurrent: expected) {
        try store(refreshToken, account: account)
        generation &+= 1
        if account == assistantContentAccount { UserDefaults.standard.set(true, forKey: "gmailAssistantContentEnabled") }
        else { UserDefaults.standard.set(UUID().uuidString, forKey: "gmailLegacyWorkScopeID") }
        UserDefaults.standard.set(clientID.trimmingCharacters(in: .whitespacesAndNewlines), forKey: clientIDDefaultsKey)
        }
        }
    }

    static func refreshImportantUnread() async throws -> GmailAttentionFetch {
        try await ProviderReadScope.$leases.withValue(readLeases) {
            try ProviderReadScope.validate()
            return try await refreshImportantUnreadScoped()
        }
    }
    private static func refreshImportantUnreadScoped() async throws -> GmailAttentionFetch {
        let requestGeneration = generation
        let googleGeneration = GoogleAccountConnector.generation
        do {
            let token = try await accessToken(account: refreshTokenAccount)
            let result = try await GmailAPIClient.fetchImportantUnread(accessToken: token)
            try ProviderReadScope.validate()
            guard generation == requestGeneration, GoogleAccountConnector.generation == googleGeneration, isConnected else { throw CancellationError() }
            UserDefaults.standard.set(result.refreshedAt, forKey: lastSuccessKey)
            SourceSyncLedger.recordBestEffort(source: "Gmail", outcome: result.isPartial ? .partial : .success, at: result.refreshedAt)
            return result
        } catch {
            if ProviderReadScope.isCurrent, generation == requestGeneration, GoogleAccountConnector.generation == googleGeneration {
                SourceSyncLedger.recordBestEffort(source: "Gmail", outcome: .unavailable)
            }
            throw error
        }
    }

    static func fetchAssistantContent(for message: GmailAttentionItem, expectedScope: String) async throws -> GmailAssistantContent {
        try await ProviderReadScope.$leases.withValue(ProviderReadScope.leases + readLeases) {
            try ProviderReadScope.validate()
            guard expectedScope == readScope else { throw ProviderReadScopeError.changed }
            return try await fetchAssistantContentScoped(for: message)
        }
    }
    private static func fetchAssistantContentScoped(for message: GmailAttentionItem) async throws -> GmailAssistantContent {
        let requestGeneration = generation
        let googleGeneration = GoogleAccountConnector.generation
        let token = try await verifiedContentToken()
        let result = try await GmailAPIClient.fetchAssistantContent(messageID: message.id, accessToken: token)
        try ProviderReadScope.validate()
        guard generation == requestGeneration, GoogleAccountConnector.generation == googleGeneration, hasAssistantContentAccess else { throw CancellationError() }
        return result
    }

    static func fetchAssistantThread(for message: GmailAttentionItem, expectedScope: String) async throws -> GmailThreadAssistantContext {
        try await ProviderReadScope.$leases.withValue(ProviderReadScope.leases + readLeases) {
            try ProviderReadScope.validate()
            guard let thread = message.threadID else { throw GmailThreadError.invalidSelection }
            let target = GmailThreadTarget(messageID: message.id, threadID: thread)
            try target.validate()
            guard expectedScope == readScope else { throw ProviderReadScopeError.changed }
            try NetworkAccessPolicy.requireOnline()
            let requestGeneration = generation, googleGeneration = GoogleAccountConnector.generation
            let token = try await verifiedContentToken()
            let result = try await GmailAPIClient.fetchAssistantThread(target: target, accessToken: token)
            try ProviderReadScope.validate()
            guard generation == requestGeneration, GoogleAccountConnector.generation == googleGeneration, hasAssistantContentAccess else { throw CancellationError() }
            return result
        }
    }

    static func searchAssistantMetadata(text: String, window: GmailSearchWindow, expectedScope: String, through: Date = .now) async throws -> GmailSearchResult {
        let query = try GmailSearchQuery(text: text, window: window, through: through)
        return try await ProviderReadScope.$leases.withValue(ProviderReadScope.leases + readLeases) {
            try ProviderReadScope.validate()
            guard expectedScope == readScope else { throw ProviderReadScopeError.changed }
            let requestGeneration = generation, googleGeneration = GoogleAccountConnector.generation
            let token = try await verifiedContentToken()
            let result = try await GmailAPIClient.searchAssistantMetadata(query: query, accessToken: token)
            try ProviderReadScope.validate()
            guard generation == requestGeneration, GoogleAccountConnector.generation == googleGeneration, hasAssistantContentAccess else { throw CancellationError() }
            return result
        }
    }

    private static func verifiedContentToken() async throws -> String {
        try ProviderReadScope.validate(); try NetworkAccessPolicy.requireOnline()
        guard hasAssistantContentAccess else { throw GmailOAuthError.assistantContentAccessRequired }
        let token = try await accessToken(account: assistantContentAccount)
        // Older optional grants were not identity-bound. Verify both grants
        // before every explicitly selected content read, without reconsent.
        let metadataIdentity = try await GmailAPIClient.mailboxIdentity(accessToken: accessToken(account: refreshTokenAccount))
        guard try await GmailAPIClient.mailboxIdentity(accessToken: token) == metadataIdentity else { throw GmailAPIError.accountMismatch }
        try ProviderReadScope.validate()
        return token
    }

    static func disableAssistantContent() throws {
        try revision.invalidate {
        let status = ConnectorCredentialStore.delete(query(account: assistantContentAccount) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw GmailConnectionError.keychain(status) }
        UserDefaults.standard.removeObject(forKey: "gmailAssistantContentEnabled")
        generation &+= 1
        }
    }

    static func disconnect() throws {
        try revision.invalidate {
        for account in [refreshTokenAccount, assistantContentAccount] {
            let status = ConnectorCredentialStore.delete(query(account: account) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw GmailConnectionError.keychain(status) }
        }
        UserDefaults.standard.removeObject(forKey: "gmailAssistantContentEnabled")
        UserDefaults.standard.removeObject(forKey: clientIDDefaultsKey)
        UserDefaults.standard.removeObject(forKey: lastSuccessKey)
        UserDefaults.standard.removeObject(forKey: "gmailLegacyWorkScopeID")
        generation &+= 1
        }
    }

    private static func accessToken(account: String) async throws -> String {
        if account == refreshTokenAccount, GoogleAccountConnector.isConnected {
            return try await GoogleAccountConnector.accessToken()
        }
        guard let clientID else { throw GmailOAuthError.invalidClientID }
        let refreshToken = try await readRefreshToken(account: account)
        let secret = GoogleAccountConnector.isConnected ? try await GoogleAccountConnector.clientSecretForAuthorization() : nil
        let tokens = try await GmailOAuthTokenClient.refresh(clientID: clientID, refreshToken: refreshToken, clientSecret: secret)
        return tokens.accessToken
    }

    private static func query(account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func store(_ token: String, account: String) throws {
        var item = query(account: account)
        let current = SecItemCopyMatching(item as CFDictionary, nil)
        let value = Data(token.utf8)
        let status: OSStatus
        if current == errSecSuccess {
            status = ConnectorCredentialStore.update(item as CFDictionary, [kSecValueData as String: value] as CFDictionary)
        } else if current == errSecItemNotFound {
            item[kSecValueData as String] = value
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = ConnectorCredentialStore.add(item as CFDictionary, nil)
        } else { throw GmailConnectionError.keychain(current) }
        guard status == errSecSuccess else { throw GmailConnectionError.keychain(status) }
    }

    private static func readRefreshToken(account: String = refreshTokenAccount) async throws -> String {
        let data = try await ConnectorCredentialStore.shared.readAsync(service: service, account: account)
        guard let token = String(data: data, encoding: .utf8), !token.isEmpty else { throw ConnectorCredentialError.keychain(errSecDecode) }
        return token
    }
}

