import Foundation
import Security
import WorkHubCredentialProtocol

/// No network, launch agent, file credential, provider request or persistent
/// plaintext cache. Only the same-user app with the pinned signer can connect.
final class CredentialService: NSObject, NSXPCListenerDelegate, WorkHubCredentialProtocol {
    private let lock = NSLock()
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == geteuid(),
              let requirement = CredentialServiceIdentity.peerRequirement(identifier: CredentialServiceIdentity.appIdentifier) else { return false }
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: WorkHubCredentialProtocol.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }
    func perform(_ operation: String, service: String, account: String, value: Data?, reply: @escaping (Data?, Int32) -> Void) {
        guard let caller = NSXPCConnection.current(), caller.effectiveUserIdentifier == geteuid() else { reply(nil, errSecAuthFailed); return }
        if operation == "ping" { reply(Data([1]), errSecSuccess); return }
        lock.lock(); defer { lock.unlock() }
        if operation == "authorize" {
            let (_, status) = readVault(interaction: true)
            reply(nil, status == errSecItemNotFound ? errSecSuccess : status); return
        }
        guard ["read", "write", "delete"].contains(operation), let key = CredentialServiceKey(service: service, account: account),
              value == nil || (operation == "write" && !(value?.isEmpty ?? true) && (value?.count ?? 0) <= 64_000) else { reply(nil, errSecParam); return }
        let (bytes, status) = readVault(interaction: false)
        guard status == errSecSuccess || status == errSecItemNotFound else { reply(nil, status); return }
        var document: CredentialVaultDocument
        do { document = try bytes.map(CredentialVaultDocument.decode) ?? .init() }
        catch { reply(nil, errSecDecode); return }
        if operation == "read" {
            guard let data = document.entries[key.encoded] else { reply(nil, errSecItemNotFound); return }
            reply(data, errSecSuccess); return
        }
        if operation == "write" {
            guard let value else { reply(nil, errSecParam); return }
            document.entries[key.encoded] = value
        } else { document.entries.removeValue(forKey: key.encoded) }
        do {
            let data = try document.encoded()
            var attributes = query()
            let result: OSStatus
            if status == errSecItemNotFound {
                attributes[kSecValueData as String] = data
                attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                attributes[kSecAttrLabel as String] = "Work Hub saved connections"
                // Default access is owned by this stable executable. Do not
                // change trusted-app lists, partition lists or system policy.
                result = SecItemAdd(attributes as CFDictionary, nil)
            } else { result = SecItemUpdate(attributes as CFDictionary, [kSecValueData as String: data] as CFDictionary) }
            reply(nil, result)
        } catch { reply(nil, errSecParam) }
    }
    private func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: CredentialServiceIdentity.vaultService, kSecAttrAccount as String: CredentialServiceIdentity.vaultAccount]
    }
    private func readVault(interaction: Bool) -> (Data?, OSStatus) {
        var attributes = query()
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        attributes[kSecUseAuthenticationUI as String] = interaction ? kSecUseAuthenticationUIAllow : kSecUseAuthenticationUIFail
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        return (result as? Data, status)
    }
}

let delegate = CredentialService()
let listener = NSXPCListener.service()
listener.delegate = delegate
// The service listener is bootstrapped by Foundation. Apply the incoming
// requirement to each accepted connection before resume (above); configuring
// the service listener's uninitialized backing connection can crash on macOS.
listener.resume()
