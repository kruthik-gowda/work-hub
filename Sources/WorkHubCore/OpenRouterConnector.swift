import Foundation
import Security

public struct OpenRouterProfile: Codable, Sendable {
    public let label: String?
    public let isFreeTier: Bool?
    public let isManagementKey: Bool?
    public let lastRefreshed: Date
}

public struct OpenRouterLiveUsage: Sendable {
    public var connectionRevision: UInt64? = nil
    public let profile: OpenRouterProfile
    public let keyLimit: Double?
    public let keyRemaining: Double?
    public let keyUsage: Double?
    public let keyReset: String?
    public let keyExpiry: String?
    public let accountCreditsRemaining: Double?
    public let accountCreditsRequiresManagementKey: Bool
    public let accountCreditsError: String?
    public let activity: OpenRouterActivitySummary?
    public let activityRequiresManagementKey: Bool
    public let activityError: String?
}

public struct OpenRouterActivitySummary: Sendable {
    public let inputTokens: Int
    public let outputTokens: Int
    public let cachedTokens: Int
    public let reasoningTokens: Int
    public let requests: Int
    public let costUSD: Double
    public let models: [String]

    public init(inputTokens: Int, outputTokens: Int, cachedTokens: Int, reasoningTokens: Int, requests: Int, costUSD: Double, models: [String]) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cachedTokens = cachedTokens
        self.reasoningTokens = reasoningTokens
        self.requests = requests
        self.costUSD = costUSD
        self.models = models
    }

    public var totalTokens: Int {
        let (sum, overflow) = inputTokens.addingReportingOverflow(outputTokens)
        return overflow ? Int.max : sum
    }
}

public enum OpenRouterConnectorError: LocalizedError {
    case unauthorized
    case forbidden
    case http(Int)
    case invalidResponse
    case keychain(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .unauthorized: "OpenRouter rejected this key. Check that it is active."
        case .forbidden: "OpenRouter denied this request. A management key is needed for account credits and token analytics."
        case .http(let status): "OpenRouter returned HTTP \(status)."
        case .invalidResponse: "OpenRouter returned a response Work Hub could not read."
        case .keychain(let status): "macOS Keychain error (\(status))."
        }
    }
}

public enum OpenRouterConnector {
    private static let revision = ConnectionRevision()
    public static var currentRevision: UInt64 { revision.current() }
    private static let service = "com.local.workhub.openrouter"
    private static let account = "management-or-inference-key"
    private static let profileKey = "openRouterProfile"

    public static var isConnected: Bool { profile != nil }
    public static var profile: OpenRouterProfile? {
        guard let data = UserDefaults.standard.data(forKey: profileKey) else { return nil }
        return try? JSONDecoder().decode(OpenRouterProfile.self, from: data)
    }

    public static func connect(key: String) async throws -> OpenRouterLiveUsage {
        let expected = revision.beginReplacement()
        do {
            var usage = try await ProviderReadScope.$leases.withValue([revision.readLease(expected: expected)]) { try await inspect(key: key) }
            let published = try revision.completeReplacement(ifCurrent: expected) {
                try store(key); saveProfile(usage.profile)
                SourceSyncLedger.recordBestEffort(source: "OpenRouter", outcome: Self.isPartial(usage) ? .partial : .success, at: usage.profile.lastRefreshed)
            }
            usage.connectionRevision = published.revision
            return usage
        } catch {
            try? revision.perform(ifCurrent: expected) { SourceSyncLedger.recordBestEffort(source: "OpenRouter", outcome: .unavailable) }
            throw error
        }
    }

    public static func refresh() async throws -> OpenRouterLiveUsage {
        let expected = revision.current()
        do {
            var usage = try await ProviderReadScope.$leases.withValue([revision.readLease(expected: expected)]) {
                try ProviderReadScope.validate()
                let key = try await readKey()
                return try await inspect(key: key)
            }
            usage.connectionRevision = expected
            try revision.perform(ifCurrent: expected) {
                saveProfile(usage.profile)
                SourceSyncLedger.recordBestEffort(source: "OpenRouter", outcome: Self.isPartial(usage) ? .partial : .success, at: usage.profile.lastRefreshed)
            }
            return usage
        } catch {
            try? revision.perform(ifCurrent: expected) { SourceSyncLedger.recordBestEffort(source: "OpenRouter", outcome: .unavailable) }
            throw error
        }
    }

    private static func isPartial(_ usage: OpenRouterLiveUsage) -> Bool {
        usage.activityRequiresManagementKey || usage.accountCreditsRequiresManagementKey || usage.activityError != nil || usage.accountCreditsError != nil
    }

    /// Fetches provider data without storing the supplied key or changing Keychain state.
    /// Used by the connection flow and fixture checks.
    public static func inspect(key: String, using session: URLSession = .shared) async throws -> OpenRouterLiveUsage {
        let details = try await currentKey(using: key, session: session)
        let activity: (value: OpenRouterActivitySummary?, requiresManagementKey: Bool, error: String?)
        let credits: (value: CreditData?, requiresManagementKey: Bool, error: String?)
        if details.isManagementKey == true {
            async let activityResult = Self.activity(using: key, session: session)
            async let creditsResult = Self.credits(using: key, session: session)
            (activity, credits) = await (activityResult, creditsResult)
        } else {
            // Do not probe account-wide endpoints with a regular or unknown
            // key, even if a provider currently permits an incidental read.
            activity = (nil, true, nil)
            credits = (nil, true, nil)
        }
        try ProviderReadScope.validate()
        return OpenRouterLiveUsage(
            profile: OpenRouterProfile(label: details.label, isFreeTier: details.isFreeTier, isManagementKey: details.isManagementKey, lastRefreshed: Date()),
            keyLimit: details.limit,
            keyRemaining: details.limitRemaining,
            keyUsage: details.usage,
            keyReset: details.limitReset,
            keyExpiry: details.expiresAt,
            accountCreditsRemaining: credits.value.map { max(0, $0.totalCredits - $0.totalUsage) },
            accountCreditsRequiresManagementKey: credits.requiresManagementKey,
            accountCreditsError: credits.error,
            activity: activity.value,
            activityRequiresManagementKey: activity.requiresManagementKey,
            activityError: activity.error
        )
    }

    public static func disconnect() throws {
        try revision.invalidate {
            let status = ConnectorCredentialStore.delete(keychainQuery() as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw OpenRouterConnectorError.keychain(status) }
            UserDefaults.standard.removeObject(forKey: profileKey)
        }
    }

    private static func saveProfile(_ profile: OpenRouterProfile) {
        if let data = try? JSONEncoder().encode(profile) { UserDefaults.standard.set(data, forKey: profileKey) }
    }

    private static func currentKey(using key: String, session: URLSession) async throws -> KeyData {
        let response: Envelope<KeyData> = try await get("key", key: key, session: session)
        return response.data
    }

    private static func activity(using key: String, session: URLSession) async -> (value: OpenRouterActivitySummary?, requiresManagementKey: Bool, error: String?) {
        do {
            let response: Envelope<[ActivityRow]> = try await get("activity", key: key, session: session)
            let rows = response.data
            let summary = OpenRouterActivitySummary(
                inputTokens: sumCounts(rows.map(\.promptTokens)),
                outputTokens: sumCounts(rows.map(\.completionTokens)),
                cachedTokens: sumCounts(rows.map(\.cachedTokens)),
                reasoningTokens: sumCounts(rows.map(\.reasoningTokens)),
                requests: sumCounts(rows.map(\.requests)),
                costUSD: sumCosts(rows.map(\.usage)),
                models: Array(Set(rows.compactMap(\.model))).sorted()
            )
            return (summary, false, nil)
        } catch OpenRouterConnectorError.forbidden {
            return (nil, true, nil)
        } catch {
            return (nil, false, error.localizedDescription)
        }
    }

    private static func credits(using key: String, session: URLSession) async -> (value: CreditData?, requiresManagementKey: Bool, error: String?) {
        do {
            let response: Envelope<CreditData> = try await get("credits", key: key, session: session)
            return (response.data, false, nil)
        } catch OpenRouterConnectorError.forbidden {
            return (nil, true, nil)
        }
        catch { return (nil, false, error.localizedDescription) }
    }

    private static func sumCounts(_ values: [Int?]) -> Int {
        values.compactMap { $0 }.reduce(into: 0) { total, value in
            guard value > 0 else { return }
            let (sum, overflow) = total.addingReportingOverflow(value)
            total = overflow ? Int.max : sum
        }
    }

    private static func sumCosts(_ values: [Double?]) -> Double {
        values.compactMap { $0 }.reduce(into: 0.0) { total, value in
            guard value.isFinite, value > 0 else { return }
            let sum = total + value
            total = sum.isFinite ? sum : Double.greatestFiniteMagnitude
        }
    }

    private static func get<T: Decodable & Sendable>(_ path: String, key: String, session: URLSession) async throws -> T {
        try NetworkAccessPolicy.requireOnline()
        guard let url = URL(string: "https://openrouter.ai/api/v1/\(path)") else { throw OpenRouterConnectorError.invalidResponse }
        var request = URLRequest(url: url)
        ProviderRequestPolicy.disableCaching(for: &request)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        let (data, response) = try await BoundedHTTPResponseReader.read(request, using: session, maximumBytes: 2 * 1_024 * 1_024, delegate: OpenRouterRedirectBlocker())
        switch response.statusCode {
        case 200..<300: return try JSONDecoder().decode(T.self, from: data)
        case 401: throw OpenRouterConnectorError.unauthorized
        case 403: throw OpenRouterConnectorError.forbidden
        default: throw OpenRouterConnectorError.http(response.statusCode)
        }
    }

    private static func keychainQuery() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private static func store(_ key: String) throws {
        var query = keychainQuery()
        let lookup = SecItemCopyMatching(query as CFDictionary, nil)
        let data = Data(key.utf8)
        let status: OSStatus
        if lookup == errSecSuccess { status = ConnectorCredentialStore.update(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) }
        else if lookup == errSecItemNotFound {
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = ConnectorCredentialStore.add(query as CFDictionary, nil)
        } else { throw OpenRouterConnectorError.keychain(lookup) }
        guard status == errSecSuccess else { throw OpenRouterConnectorError.keychain(status) }
    }

    private static func readKey() async throws -> String {
        let data = try await ConnectorCredentialStore.shared.readAsync(service: service, account: account)
        guard let token = String(data: data, encoding: .utf8), !token.isEmpty else { throw ConnectorCredentialError.keychain(errSecDecode) }
        return token
    }

    private struct Envelope<T: Decodable & Sendable>: Decodable, Sendable { let data: T }
    private struct KeyData: Decodable, Sendable {
        let label: String?
        let isFreeTier: Bool?
        let isManagementKey: Bool?
        let limit: Double?
        let limitRemaining: Double?
        let limitReset: String?
        let usage: Double?
        let expiresAt: String?
        enum CodingKeys: String, CodingKey {
            case label, limit, usage
            case isFreeTier = "is_free_tier"
            case isManagementKey = "is_management_key"
            case limitRemaining = "limit_remaining"
            case limitReset = "limit_reset"
            case expiresAt = "expires_at"
        }
    }
    private struct CreditData: Decodable, Sendable {
        let totalCredits: Double
        let totalUsage: Double
        enum CodingKeys: String, CodingKey { case totalCredits = "total_credits", totalUsage = "total_usage" }
    }
    private struct ActivityRow: Decodable, Sendable {
        let model: String?
        let promptTokens: Int?
        let completionTokens: Int?
        let cachedTokens: Int?
        let reasoningTokens: Int?
        let requests: Int?
        let usage: Double?
        enum CodingKeys: String, CodingKey {
            case model, requests, usage
            case promptTokens = "prompt_tokens"
            case completionTokens = "completion_tokens"
            case cachedTokens = "cached_tokens"
            case reasoningTokens = "reasoning_tokens"
        }
    }
}

private final class OpenRouterRedirectBlocker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
