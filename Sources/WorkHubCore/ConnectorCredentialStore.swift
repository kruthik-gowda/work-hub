import Foundation
import Security

public enum ConnectorCredentialError: LocalizedError {
    case keychain(OSStatus)
    case migrationRequired

    public var errorDescription: String? {
        switch self {
        case .migrationRequired:
            return "Saved access needs its one-time move to Work Hub’s stable credential service. Open Connections → Saved access. Existing credentials are retained; no token re-entry is needed."
        case .keychain(let status):
            if status == errSecUserCanceled || status == errSecAuthFailed || status == errSecInteractionNotAllowed {
                if CredentialBrokerClient.isInstalled {
                    return "Saved access is locked or authorization was declined. Open Connections → Saved access → Authorize saved access. Your connections were retained. Enter any Mac password only in the native macOS dialog."
                }
                return "Saved credential is locked or access was declined. Use Connections → Retry saved credentials. In the macOS Keychain dialog, Always Allow remembers access for this signed Work Hub app."
            }
            return "macOS Keychain error (\(status)). Your saved connection has not been reset."
        }
    }
}

/// Serializes Keychain reads and holds authorized credentials only in process
/// memory. No files, defaults, logs, or changes to an item's access list.
public final class ConnectorCredentialStore: @unchecked Sendable {
    public static let shared = ConnectorCredentialStore()
    public struct Key: Hashable, Sendable {
        public let service: String
        public let account: String
        public init(service: String, account: String) { self.service = service; self.account = account }
    }
    private let lock = NSRecursiveLock()
    private let loaderLock = NSLock()
    private var values: [Key: Data] = [:]
    private var failures: [Key: Error] = [:]
    private var suspended = false
    private var epoch: UInt64 = 0
    private var revisions: [Key: UInt64] = [:]
    private let loader: @Sendable (Key) throws -> Data

    /// Injected loaders allow checks to exercise concurrency and invalidation
    /// without reading any real Keychain item.
    public init(loader: @escaping @Sendable (Key) throws -> Data = ConnectorCredentialStore.loadSaved) {
        self.loader = loader
    }

    public func read(service: String, account: String) throws -> Data {
        // Only worker callers take this lock. Cache mutations and lock/sleep
        // notifications stay responsive while Security waits for native UI.
        loaderLock.lock(); defer { loaderLock.unlock() }
        lock.lock()
        guard !suspended else { lock.unlock(); throw ConnectorCredentialError.keychain(errSecInteractionNotAllowed) }
        let key = Key(service: service, account: account)
        if let value = values[key] { lock.unlock(); return value }
        if let failure = failures[key] { lock.unlock(); throw failure }
        let requestEpoch = epoch
        let revision = revisions[key, default: 0]
        lock.unlock()
        do {
            let value = try loader(key)
            lock.lock(); defer { lock.unlock() }
            guard !suspended, epoch == requestEpoch, revisions[key, default: 0] == revision else { throw CancellationError() }
            values[key] = value
            return value
        } catch {
            lock.lock(); defer { lock.unlock() }
            // Do not make a declined prompt reappear at every polling tick.
            if epoch == requestEpoch, revisions[key, default: 0] == revision { failures[key] = error }
            throw error
        }
    }

    public func readAsync(service: String, account: String) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { continuation.resume(returning: try self.read(service: service, account: account)) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    public func remember(_ data: Data, service: String, account: String) {
        lock.lock(); defer { lock.unlock() }
        guard !suspended else { return }
        let key = Key(service: service, account: account)
        revisions[key, default: 0] &+= 1
        values[key] = data
        failures.removeValue(forKey: key)
    }

    public func forget(service: String, account: String) {
        lock.lock(); defer { lock.unlock() }
        let key = Key(service: service, account: account)
        revisions[key, default: 0] &+= 1
        values.removeValue(forKey: key)
        failures.removeValue(forKey: key)
    }

    public func clear() {
        lock.lock(); defer { lock.unlock() }
        values.removeAll()
        failures.removeAll()
        epoch &+= 1
    }

    public func discardCachedValues() {
        lock.lock(); defer { lock.unlock() }
        values.removeAll()
        epoch &+= 1
    }

    public func retryFailedReads() {
        lock.lock(); defer { lock.unlock() }
        failures.removeAll()
        epoch &+= 1
    }

    public func suspend() {
        lock.lock(); defer { lock.unlock() }
        suspended = true
        values.removeAll()
        epoch &+= 1
    }

    public func resume() {
        lock.lock(); defer { lock.unlock() }
        suspended = false
    }

    private static func key(in query: CFDictionary) -> Key? {
        let query = query as NSDictionary
        guard let service = query[kSecAttrService] as? String, service.hasPrefix("com.local.workhub."),
              let account = query[kSecAttrAccount] as? String else { return nil }
        return Key(service: service, account: account)
    }

    public static func add(_ attributes: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
        let status: OSStatus
        if CredentialBrokerClient.isInstalled, let key = key(in: attributes), let data = (attributes as NSDictionary)[kSecValueData] as? Data {
            status = CredentialBrokerClient.write(data, service: key.service, account: key.account)
        } else { status = SecItemAdd(attributes, result) }
        if status == errSecSuccess, let key = key(in: attributes),
           let data = (attributes as NSDictionary)[kSecValueData] as? Data {
            shared.remember(data, service: key.service, account: key.account)
        }
        return status
    }

    public static func update(_ query: CFDictionary, _ attributes: CFDictionary) -> OSStatus {
        if let key = key(in: query) { shared.forget(service: key.service, account: key.account) }
        let status: OSStatus
        if CredentialBrokerClient.isInstalled, let key = key(in: query), let data = (attributes as NSDictionary)[kSecValueData] as? Data {
            status = CredentialBrokerClient.write(data, service: key.service, account: key.account)
        } else { status = SecItemUpdate(query, attributes) }
        if let key = key(in: query) {
            if status == errSecSuccess, let data = (attributes as NSDictionary)[kSecValueData] as? Data {
                shared.remember(data, service: key.service, account: key.account)
            }
        }
        return status
    }

    public static func delete(_ query: CFDictionary) -> OSStatus {
        if let key = key(in: query) { shared.forget(service: key.service, account: key.account) }
        if let key = key(in: query), CredentialBrokerClient.routes(service: key.service, account: key.account) {
            let status = CredentialBrokerClient.delete(service: key.service, account: key.account)
            guard status == errSecSuccess || status == errSecItemNotFound else { return status }
            let legacy = SecItemDelete(query)
            guard legacy == errSecSuccess || legacy == errSecItemNotFound else { return legacy }
            CredentialBrokerClient.forget(service: key.service, account: key.account)
            return errSecSuccess
        }
        return SecItemDelete(query)
    }

    public static func loadKeychain(_ key: Key) throws -> Data {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: key.service,
            kSecAttrAccount as String: key.account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { throw ConnectorCredentialError.keychain(status) }
        return data
    }

    public static func loadSaved(_ key: Key) throws -> Data {
        if CredentialBrokerClient.routes(service: key.service, account: key.account) {
            // A locked/missing migrated item must not fall back to a legacy
            // prompt or an older credential silently.
            return try CredentialBrokerClient.read(service: key.service, account: key.account)
        }
        if CredentialBrokerClient.isInstalled {
            // Do not cause one legacy approval prompt per provider at startup.
            // Legacy secrets are read only by the explicit migration action.
            throw ConnectorCredentialError.migrationRequired
        }
        return try loadKeychain(key)
    }

    /// Attribute-only lookup. Rendering a connection must never decrypt a token.
    public static func contains(service: String, account: String) -> Bool {
        if CredentialBrokerClient.routes(service: service, account: account) { return true }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }
}
