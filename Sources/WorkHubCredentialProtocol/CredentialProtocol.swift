import Foundation
import Security
import CryptoKit

@objc public protocol WorkHubCredentialProtocol {
    func perform(_ operation: String, service: String, account: String, value: Data?, reply: @escaping (Data?, Int32) -> Void)
}

public enum CredentialServiceIdentity {
    public static let identifier = "com.local.workhub.credentials"
    public static let appIdentifier = "com.local.workhub"
    public static let vaultService = "com.local.workhub.credential-vault.v1"
    public static let vaultAccount = "saved-connections"
    /// Pin the exact signing certificate, not an Apple root shared by other teams.
    public static func peerRequirement(identifier: String) -> String? {
        guard [Self.identifier, appIdentifier].contains(identifier) else { return nil }
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let certs = (information as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = certs.first else { return nil }
        let fingerprint = Insecure.SHA1.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02x", $0) }.joined()
        return "identifier \"\(identifier)\" and certificate leaf = H\"\(fingerprint)\""
    }
}

public struct CredentialServiceKey: Hashable, Sendable {
    public static let services: Set<String> = [
        "com.local.workhub.gitlab", "com.local.workhub.github", "com.local.workhub.slack",
        "com.local.workhub.slack-private-read", "com.local.workhub.slack-status-write", "com.local.workhub.rootly",
        "com.local.workhub.google-account", "com.local.workhub.google-calendar", "com.local.workhub.gmail",
        "com.local.workhub.openrouter", "com.local.workhub.credential-probe"
    ]
    public let service: String
    public let account: String
    public var encoded: String { service+"\n"+account }
    public init?(service: String, account: String) {
        guard Self.services.contains(service), !account.isEmpty, account.utf8.count <= 2048,
              account.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        self.service = service; self.account = account
    }
    public init?(encoded: String) {
        let parts = encoded.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        self.init(service: String(parts[0]), account: String(parts[1]))
    }
}

public enum CredentialVaultError: Error { case invalid }

/// This document is serialized only into the helper-owned macOS Keychain item.
/// It is never written to application support, defaults, a log, or the bundle.
public struct CredentialVaultDocument: Codable, Sendable {
    public var schemaVersion = 1
    public var entries: [String: Data] = [:]
    public init() {}
    public static func decode(_ bytes: Data) throws -> Self {
        guard bytes.count <= 512_000 else { throw CredentialVaultError.invalid }
        let value = try JSONDecoder().decode(Self.self, from: bytes)
        try value.validate(); return value
    }
    public func encoded() throws -> Data {
        try validate()
        let bytes = try JSONEncoder().encode(self)
        guard bytes.count <= 512_000 else { throw CredentialVaultError.invalid }
        return bytes
    }
    public func validate() throws {
        guard schemaVersion == 1, entries.count <= 64,
              entries.allSatisfy({ CredentialServiceKey(encoded: $0.key) != nil && !$0.value.isEmpty && $0.value.count <= 64_000 }) else { throw CredentialVaultError.invalid }
    }
}
