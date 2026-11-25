import Foundation
import Security
import WorkHubCredentialProtocol
import CryptoKit

public enum CredentialBrokerClient {
    private static let indexKey = "workHubBrokerCredentialIndexV1"
    private static let indexLock = NSLock()
    public static var isInstalled: Bool {
        Bundle.main.bundleIdentifier == CredentialServiceIdentity.appIdentifier &&
        FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/\(CredentialServiceIdentity.identifier).xpc/Contents/MacOS/WorkHubCredentialService").path)
    }
    public static var savedCount: Int { indexLock.lock(); defer { indexLock.unlock() }; return index().filter { !$0.hasPrefix("com.local.workhub.credential-probe\n") }.count }
    private static func index() -> [String] { UserDefaults.standard.stringArray(forKey: indexKey) ?? [] }
    public static func routes(service: String, account: String) -> Bool {
        guard isInstalled, let key = CredentialServiceKey(service: service, account: account) else { return false }
        indexLock.lock(); defer { indexLock.unlock() }; return index().contains(key.encoded)
    }
    private static func remember(_ key: CredentialServiceKey) {
        indexLock.lock(); defer { indexLock.unlock() }
        var keys = index(); if !keys.contains(key.encoded) { keys.append(key.encoded) }
        UserDefaults.standard.set(keys, forKey: indexKey)
    }
    public static func forget(service: String, account: String) {
        guard let key = CredentialServiceKey(service: service, account: account) else { return }
        indexLock.lock(); defer { indexLock.unlock() }
        UserDefaults.standard.set(index().filter { $0 != key.encoded }, forKey: indexKey)
    }
    public static func read(service: String, account: String) throws -> Data {
        let (data, status) = call("read", service: service, account: account)
        guard status == errSecSuccess, let data else { throw ConnectorCredentialError.keychain(status) }
        return data
    }
    public static func write(_ value: Data, service: String, account: String) -> OSStatus {
        guard let key = CredentialServiceKey(service: service, account: account) else { return errSecParam }
        let (_, status) = call("write", service: service, account: account, value: value)
        if status == errSecSuccess { remember(key) }
        return status
    }
    public static func delete(service: String, account: String) -> OSStatus { call("delete", service: service, account: account).1 }
    public static func authorize() -> OSStatus { call("authorize", timeout: 120).1 }
    public static func ping() -> Bool { call("ping").0 == Data([1]) }

    /// Only attribute queries for the exact Work Hub service allowlist. Secret
    /// data is read separately, after the user chooses the migration action.
    public static func legacyKeys() throws -> [CredentialServiceKey] {
        var keys: [CredentialServiceKey] = []
        for service in CredentialServiceKey.services.sorted() where !service.hasSuffix("credential-probe") {
            let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll, kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail]
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw ConnectorCredentialError.keychain(status) }
            for attributes in result as? [[String: Any]] ?? [] {
                if let account = attributes[kSecAttrAccount as String] as? String, let key = CredentialServiceKey(service: service, account: account) { keys.append(key) }
            }
        }
        return keys
    }
    public static func migrateSavedCredentials() throws -> Int {
        guard isInstalled, ping() else { throw ConnectorCredentialError.keychain(errSecNotAvailable) }
        let authorization = authorize()
        guard authorization == errSecSuccess else { throw ConnectorCredentialError.keychain(authorization) }
        let keys = try legacyKeys()
        var migrated = 0
        for key in keys {
            do {
                _ = try read(service: key.service, account: key.account)
                remember(key); migrated += 1; continue // Never overwrite a newer broker credential with a legacy copy.
            } catch ConnectorCredentialError.keychain(let status) where status == errSecItemNotFound { }
            let data = try ConnectorCredentialStore.loadKeychain(.init(service: key.service, account: key.account))
            let status = write(data, service: key.service, account: key.account)
            guard status == errSecSuccess else { throw ConnectorCredentialError.keychain(status) }
            guard try read(service: key.service, account: key.account) == data else { throw ConnectorCredentialError.keychain(errSecDecode) }
            migrated += 1
        }
        return migrated
    }
    public static func syntheticCheck() throws {
        let account = "qa-"+UUID().uuidString
        let service = "com.local.workhub.credential-probe"
        let value = Data(UUID().uuidString.utf8)
        defer { _ = delete(service: service, account: account); forget(service: service, account: account) }
        let status = write(value, service: service, account: account)
        guard status == errSecSuccess else { throw ConnectorCredentialError.keychain(status) }
        guard try read(service: service, account: account) == value else { throw ConnectorCredentialError.keychain(errSecDecode) }
    }
    /// A fixed, public test value verifies that a later UI binary can use the
    /// unchanged helper. Defaults hold its code hash only, never a credential.
    public static func continuityCheck() throws -> String {
        let service = "com.local.workhub.credential-probe", account = "continuity-v1"
        let publicValue = Data("Work Hub public credential-service continuity fixture v1".utf8)
        guard let executable = Bundle.main.executableURL else { throw ConnectorCredentialError.keychain(errSecNotAvailable) }
        let codeHash = SHA256.hash(data: try Data(contentsOf: executable)).map { String(format: "%02x", $0) }.joined()
        do {
            guard try read(service: service, account: account) == publicValue else { throw ConnectorCredentialError.keychain(errSecDecode) }
            let previous = UserDefaults.standard.string(forKey: "workHubCredentialProbeCodeHashV1")
            UserDefaults.standard.set(codeHash, forKey: "workHubCredentialProbeCodeHashV1")
            return previous != nil && previous != codeHash ? "Cross-build synthetic continuity passed." : "Same-build synthetic continuity passed."
        } catch ConnectorCredentialError.keychain(let status) where status == errSecItemNotFound {
            let result = write(publicValue, service: service, account: account)
            guard result == errSecSuccess else { throw ConnectorCredentialError.keychain(result) }
            UserDefaults.standard.set(codeHash, forKey: "workHubCredentialProbeCodeHashV1")
            return "Public continuity fixture prepared for the next app build."
        }
    }
    private final class Reply: @unchecked Sendable {
        let lock = NSLock()
        let semaphore = DispatchSemaphore(value: 0)
        var result: (Data?, OSStatus)?
        func finish(_ data: Data?, _ status: OSStatus) { lock.lock(); defer { lock.unlock() }; guard result == nil else { return }; result = (data, status); semaphore.signal() }
        func value() -> (Data?, OSStatus) { lock.lock(); defer { lock.unlock() }; return result ?? (nil, errSecNotAvailable) }
    }
    private static func call(_ operation: String, service: String = "", account: String = "", value: Data? = nil, timeout: TimeInterval = 12) -> (Data?, OSStatus) {
        guard isInstalled, let requirement = CredentialServiceIdentity.peerRequirement(identifier: CredentialServiceIdentity.identifier) else { return (nil, errSecNotAvailable) }
        let response = Reply()
        let connection = NSXPCConnection(serviceName: CredentialServiceIdentity.identifier)
        connection.remoteObjectInterface = NSXPCInterface(with: WorkHubCredentialProtocol.self)
        connection.setCodeSigningRequirement(requirement)
        connection.invalidationHandler = { response.finish(nil, errSecNotAvailable) }
        connection.interruptionHandler = { response.finish(nil, errSecNotAvailable) }
        connection.resume()
        defer { connection.invalidate() }
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in response.finish(nil, errSecNotAvailable) }) as? WorkHubCredentialProtocol else { return (nil, errSecNotAvailable) }
        proxy.perform(operation, service: service, account: account, value: value) { data, status in response.finish(data, status) }
        guard response.semaphore.wait(timeout: .now()+timeout) == .success else { return (nil, errSecNotAvailable) }
        return response.value()
    }
}
