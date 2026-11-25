import Foundation

public enum ProviderURLPolicy {
    /// Accept links on the configured HTTPS origin without embedded credentials.
    public static func isSameOriginHTTPS(_ candidate: URL, as root: URL) -> Bool {
        guard candidate.scheme?.lowercased() == "https",
              root.scheme?.lowercased() == "https",
              candidate.user == nil, candidate.password == nil,
              root.user == nil, root.password == nil,
              let candidateHost = candidate.host?.lowercased(),
              let rootHost = root.host?.lowercased(),
              candidateHost == rootHost else { return false }
        return (candidate.port ?? 443) == (root.port ?? 443)
    }
}

/// Provider responses contain private work metadata. Keep authenticated and
/// account-context requests out of URLSession's local cache.
public enum ProviderRequestPolicy {
    public static func disableCaching(for request: inout URLRequest) {
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
    }
}
