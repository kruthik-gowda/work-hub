import Foundation
import Security
import WorkHubCore

struct GitHubAccount: Codable, Sendable {
    let connectedAt: Date
}

enum GitHubConnection {
    private static let revision = ConnectionRevision()
    static var currentRevision: UInt64 { revision.current() }
    private static let service = "com.local.workhub.github"
    private static let accountName = "github.com"
    private static let accountDefaultsKey = "githubAccount"
    private static let lastSuccessKey = "githubReviewQueueLastSuccess"
    private static let checksEnabledKey = "githubChecksEnabled"

    static var isConnected: Bool { account != nil }
    static var account: GitHubAccount? {
        guard let data = UserDefaults.standard.data(forKey: accountDefaultsKey) else { return nil }
        return try? JSONDecoder().decode(GitHubAccount.self, from: data)
    }
    static var lastSuccess: Date? { UserDefaults.standard.object(forKey: lastSuccessKey) as? Date }
    static var checksEnabled: Bool { UserDefaults.standard.bool(forKey: checksEnabledKey) }

    static func setChecksEnabled(_ enabled: Bool) {
        if enabled != checksEnabled { revision.invalidate { UserDefaults.standard.set(enabled, forKey: checksEnabledKey) } }
    }

    static func connect(token: String) async throws -> GitHubReviewQueue {
        let expected = revision.beginReplacement()
        return try await ProviderReadScope.$leases.withValue([revision.readLease(expected: expected)]) {
            do {
                var queue = try await GitHubReviewClient.load(token: token, includeChecks: checksEnabled)
                queue.connectionRevision = expected
                let committed = try revision.completeReplacement(ifCurrent: expected) {
                    try store(token); saveAccount(GitHubAccount(connectedAt: .now))
                    UserDefaults.standard.set(Date(), forKey: lastSuccessKey)
                    SourceSyncLedger.recordBestEffort(source: "GitHub", outcome: Self.isPartial(queue) ? .partial : .success)
                    return queue
                }
                queue = committed.value; queue.connectionRevision = committed.revision
                return queue
            } catch {
                try? revision.perform(ifCurrent: expected) { SourceSyncLedger.recordBestEffort(source: "GitHub", outcome: .unavailable) }
                throw error
            }
        }
    }
    static func refresh() async throws -> GitHubReviewQueue {
        let expected = revision.current()
        return try await ProviderReadScope.$leases.withValue([revision.readLease(expected: expected)]) {
            do {
                var queue = try await GitHubReviewClient.load(token: readToken(), includeChecks: checksEnabled)
                queue.connectionRevision = expected
                return try revision.perform(ifCurrent: expected) {
                    UserDefaults.standard.set(Date(), forKey: lastSuccessKey)
                    SourceSyncLedger.recordBestEffort(source: "GitHub", outcome: Self.isPartial(queue) ? .partial : .success)
                    return queue
                }
            } catch {
                try? revision.perform(ifCurrent: expected) { SourceSyncLedger.recordBestEffort(source: "GitHub", outcome: .unavailable) }
                throw error
            }
        }
    }

    static func fetchCodeContext(_ target: GitHubCodeTarget, expectedRevision: UInt64) async throws -> ReviewCodeContext {
        try Task.checkCancellation(); try ProviderReadScope.validate()
        guard expectedRevision == currentRevision, isConnected else { throw ProviderReadScopeError.changed }
        return try await ProviderReadScope.$leases.withValue(ProviderReadScope.leases+[revision.readLease(expected:expectedRevision)]) {
            try ProviderReadScope.validate(); try NetworkAccessPolicy.requireOnline()
            let token = try await readToken()
            let config = URLSessionConfiguration.ephemeral; config.urlCredentialStorage = nil; config.httpCookieStorage = nil; config.urlCache = nil
            let session = URLSession(configuration:config); defer { session.invalidateAndCancel() }
            return try await GitHubCodeReader.read(target:target,validate:{ try ProviderReadScope.validate() },request:{ input in
                try NetworkAccessPolicy.requireOnline(); try ProviderReadScope.validate()
                var request = URLRequest(url:input.url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:input.timeout)
                request.httpMethod = "GET"; request.httpShouldHandleCookies = false; ProviderRequestPolicy.disableCaching(for:&request)
                request.setValue("Bearer \(token)",forHTTPHeaderField:"Authorization"); request.setValue("application/vnd.github+json",forHTTPHeaderField:"Accept"); request.setValue("2022-11-28",forHTTPHeaderField:"X-GitHub-Api-Version"); request.setValue("WorkHub local-first macOS app",forHTTPHeaderField:"User-Agent")
                let (data,response) = try await BoundedHTTPResponseReader.read(request,using:session,maximumBytes:input.maximumBytes,delegate:CodeRedirectBlocker())
                guard response.url == input.url else { throw GitHubReviewClientError.insecureRedirect }
                guard response.statusCode == 200 else { throw GitHubReviewClientError.http(response.statusCode) }
                return .init(data:data,link:response.value(forHTTPHeaderField:"Link"))
            })
        }
    }

    private static func isPartial(_ queue: GitHubReviewQueue) -> Bool {
        if case .partial = queue.pagination { return true }
        return queue.authoredPRActivity.isPartial || queue.authoredPRActivity.unavailableReason != nil
    }

    static func disconnect() throws {
        try revision.invalidate {
        let status = ConnectorCredentialStore.delete(keychainQuery() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw GitHubConnectionError.keychain(status) }
        UserDefaults.standard.removeObject(forKey: accountDefaultsKey)
        UserDefaults.standard.removeObject(forKey: lastSuccessKey)
        }
    }

    private static func saveAccount(_ account: GitHubAccount) {
        guard let data = try? JSONEncoder().encode(account) else { return }
        UserDefaults.standard.set(data, forKey: accountDefaultsKey)
    }

    private static func keychainQuery() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: accountName]
    }

    private static func store(_ token: String) throws {
        var query = keychainQuery()
        let lookup = SecItemCopyMatching(query as CFDictionary, nil)
        let secret = Data(token.utf8)
        let status: OSStatus
        if lookup == errSecSuccess { status = ConnectorCredentialStore.update(query as CFDictionary, [kSecValueData as String: secret] as CFDictionary) }
        else if lookup == errSecItemNotFound {
            query[kSecValueData as String] = secret
            query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = ConnectorCredentialStore.add(query as CFDictionary, nil)
        } else { throw GitHubConnectionError.keychain(lookup) }
        guard status == errSecSuccess else { throw GitHubConnectionError.keychain(status) }
    }

    private static func readToken() async throws -> String {
        let data = try await ConnectorCredentialStore.shared.readAsync(service: service, account: accountName)
        guard let token = String(data: data, encoding: .utf8), !token.isEmpty else { throw ConnectorCredentialError.keychain(errSecDecode) }
        return token
    }
}

enum GitHubConnectionError: LocalizedError {
    case keychain(OSStatus)
    var errorDescription: String? {
        switch self { case .keychain(let status): "macOS Keychain error (\(status))." }
    }
}

private final class CodeRedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
