import Foundation

/// Identifies raw SwiftPM launches, which do not have a stable app identity for
/// macOS privacy permissions. A signed .app bundle can use native services even
/// when it was assembled locally from this checkout.
public enum WorkHubRuntimeMode {
    public static let sourceRunEnvironmentKey = "WORKHUB_LOCAL_SOURCE_RUN"
    public static let sourceRunBundleIdentifier = "com.local.workhub.source-run"

    public static func isSourceRun(
        bundleIdentifier: String?,
        bundleURL: URL?,
        environment: [String: String]
    ) -> Bool {
        if environment[sourceRunEnvironmentKey] == "1" { return true }
        guard let bundleIdentifier, !bundleIdentifier.isEmpty,
              let bundleURL, bundleURL.pathExtension == "app" else { return true }
        return false
    }

    public static var isSourceRun: Bool {
        isSourceRun(
            bundleIdentifier: Bundle.main.bundleIdentifier,
            bundleURL: Bundle.main.bundleURL,
            environment: ProcessInfo.processInfo.environment
        )
    }

    public static var unavailableMacOSServicesMessage: String {
        "Calendar access and macOS notifications need a stable Work Hub app identity. Launch the signed local app bundle, not the raw SwiftPM executable."
    }
}
