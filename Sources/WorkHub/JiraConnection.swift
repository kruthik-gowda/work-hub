import Foundation
import Security
import LocalAuthentication
import WorkHubCore

/// New, explicit Jira access only. Existing provider vault/helper bytes and
/// credentials are untouched. Automatic reads never open Keychain dialogs.
enum JiraConnection {
    struct Account: Codable, Equatable, Sendable {
        let site: JiraReadSite
        let email: String
        let userID: String
        let credentialID: UUID
    }
    struct Checks: Sendable {
        let scope: String
        let accountID: String?
        let issues: [String: JiraIssueStatus]
        let note: String
    }
    private static let revision = ConnectionRevision()
    private static let metadataKey = "jiraReadOnlyAccountV1"
    private static let service = "com.local.workhub.jira-explicit-v1"
    static var account: Account? {
        guard let data = UserDefaults.standard.data(forKey: metadataKey), let value = try? JSONDecoder().decode(Account.self, from: data),
              (try? JiraReadSite(origin: value.site.origin, cloudID: value.site.cloudID)) == value.site,
              !value.userID.isEmpty, value.userID.utf8.count <= 200 else { return nil }
        return value
    }
    static var scope: String { account.map { $0.site.origin+"|"+$0.site.cloudID+"|"+$0.userID+"|"+$0.credentialID.uuidString+"|"+String(revision.current()) } ?? "jira-disconnected" }
    private static func query(_ id: UUID) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: id.uuidString] }
    private static func credential(_ account: Account, allowUI: Bool = false) async throws -> String {
        try await Task.detached {
            var q = query(account.credentialID); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
            let authentication = LAContext(); authentication.interactionNotAllowed = !allowUI
            q[kSecUseAuthenticationContext as String] = authentication
            var result: CFTypeRef?; let status = SecItemCopyMatching(q as CFDictionary, &result)
            guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8), !value.isEmpty else { throw ConnectorCredentialError.keychain(status) }
            return value
        }.value
    }
    static func authorizeSavedAccess() async throws { guard let account else { throw JiraReadError.unavailable }; _ = try await credential(account, allowUI: true) }
    static func connect(origin: String, cloudID: String, email: String, token: String) async throws {
        try NetworkAccessPolicy.requireOnline()
        guard (3...254).contains(email.utf8.count), email.contains("@"), !email.contains(":"), !email.contains(where: \.isWhitespace),
              (1...16_000).contains(token.utf8.count), !token.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw JiraReadError.invalid }
        let expected = revision.beginReplacement(), old = account
        try await ProviderReadScope.$leases.withValue(ProviderReadScope.leases+[revision.readLease(expected: expected)]) {
            let probe = try JiraReadSite(origin: origin, cloudID: "00000000-0000-0000-0000-000000000001")
            var resolvedID = cloudID.trimmingCharacters(in: .whitespacesAndNewlines)
            if resolvedID.isEmpty {
                let request = URLRequest(url: URL(string: probe.origin+"/_edge/tenant_info")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
                let data = try await read(request, email: nil, token: nil)
                struct Tenant: Decodable { let cloudId: String }
                resolvedID = try JSONDecoder().decode(Tenant.self, from: data).cloudId
            }
            let site = try JiraReadSite(origin: origin, cloudID: resolvedID)
            let userID = try JiraIssueStatus.accountID(await read(site.request(), email: email, token: token))
            let next = Account(site: site, email: email, userID: userID, credentialID: UUID())
            try ProviderReadScope.commit {
                var q = query(next.credentialID); q[kSecValueData as String] = Data(token.utf8); q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                let status = SecItemAdd(q as CFDictionary, nil)
                guard status == errSecSuccess else { throw ConnectorCredentialError.keychain(status) }
                do { let encoded = try JSONEncoder().encode(next); UserDefaults.standard.set(encoded, forKey: metadataKey) }
                catch { SecItemDelete(query(next.credentialID) as CFDictionary); throw error }
            }
            if let old { _ = SecItemDelete(query(old.credentialID) as CFDictionary) }
        }
    }
    static func disconnect() throws {
        try revision.invalidate {
            if let value = account { let status = SecItemDelete(query(value.credentialID) as CFDictionary); guard status == errSecSuccess || status == errSecItemNotFound else { throw ConnectorCredentialError.keychain(status) } }
            UserDefaults.standard.removeObject(forKey: metadataKey)
        }
    }
    static func checks(keys: [String], expectedScope: String) async throws -> Checks {
        try ProviderReadScope.validate(); guard scope == expectedScope else { throw JiraReadError.changed }
        guard !keys.isEmpty else { return .init(scope: scope, accountID: account?.userID, issues: [:], note: "No Jira issue key in this sample.") }
        guard let account else { return .init(scope: scope, accountID: nil, issues: [:], note: JiraReadError.unavailable.localizedDescription) }
        let expected = revision.current()
        return try await ProviderReadScope.$leases.withValue(ProviderReadScope.leases+[revision.readLease(expected: expected)]) {
            var issues: [String: JiraIssueStatus] = [:]
            do {
                try NetworkAccessPolicy.requireOnline(); let token = try await credential(account)
                issues = try await JiraStatusBatch.read(site: account.site, accountID: account.userID, keys: keys, validate: {
                    try ProviderReadScope.validate(); guard scope == expectedScope else { throw JiraReadError.changed }
                }, request: { try await read($0, email: account.email, token: token) })
                return .init(scope: expectedScope, accountID: account.userID, issues: issues, note: "Jira: \(issues.count)/\(keys.count) issue statuses checked directly; maximum 8 issues/25 seconds. Missing or failed checks stay unavailable.")
            } catch {
                try ProviderReadScope.validate(); guard scope == expectedScope else { throw JiraReadError.changed }
                return .init(scope: expectedScope, accountID: account.userID, issues: [:], note: "Jira status unavailable. Check Settings → Jira access; automatic reads never prompt for credentials.")
            }
        }
    }
    private static func read(_ input: URLRequest, email: String?, token: String?) async throws -> Data {
        try NetworkAccessPolicy.requireOnline(); try ProviderReadScope.validate()
        guard input.httpMethod == nil || input.httpMethod == "GET", let url = input.url, url.scheme == "https", url.user == nil, url.password == nil,
              (url.host == "api.atlassian.com" || (email == nil && url.path == "/_edge/tenant_info" && (try? JiraReadSite(origin: "https://"+(url.host ?? ""), cloudID: "00000000-0000-0000-0000-000000000001")) != nil)) else { throw JiraReadError.invalid }
        var request = input; request.httpMethod = "GET"; request.httpShouldHandleCookies = false; ProviderRequestPolicy.disableCaching(for: &request)
        if let email, let token { request.setValue("Basic "+Data((email+":"+token).utf8).base64EncodedString(), forHTTPHeaderField: "Authorization") }
        let config = URLSessionConfiguration.ephemeral; config.urlCredentialStorage = nil; config.httpCookieStorage = nil; config.urlCache = nil
        config.timeoutIntervalForRequest = input.timeoutInterval; config.timeoutIntervalForResource = input.timeoutInterval
        let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
        let (data, response) = try await BoundedHTTPResponseReader.read(request, using: session, maximumBytes: 65_536, delegate: JiraNoRedirect())
        try ProviderReadScope.validate(); guard response.url == input.url else { throw JiraReadError.invalid }
        guard response.statusCode == 200 else { throw JiraReadError.http(response.statusCode) }
        return data
    }
}
private final class JiraNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
