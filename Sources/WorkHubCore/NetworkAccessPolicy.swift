import Foundation

public enum NetworkAccessError: LocalizedError, Equatable {
    case offlineOnly

    public var errorDescription: String? {
        switch self {
        case .offlineOnly: "Offline mode is on. Turn it off in Connections before contacting providers."
        }
    }
}

/// A local-only switch shared by every external provider adapter. Loopback-only
/// Ollama discovery and generation do not use this policy.
public enum NetworkAccessPolicy {
    public static let offlineOnlyDefaultsKey = "networkOfflineOnly"

    public static var isOfflineOnly: Bool {
        UserDefaults.standard.bool(forKey: offlineOnlyDefaultsKey)
    }

    public static func setOfflineOnly(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: offlineOnlyDefaultsKey)
    }

    public static func requireOnline() throws {
        try requireOnline(offlineOnly: isOfflineOnly)
    }

    public static func requireOnline(offlineOnly: Bool) throws {
        if offlineOnly { throw NetworkAccessError.offlineOnly }
    }
}
