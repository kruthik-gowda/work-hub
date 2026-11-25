import Darwin
import Foundation

public enum SenseiReviewCommand {
    public static func arguments(for url: URL) -> [String]? {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, let host = url.host?.lowercased(),
              !host.isEmpty, let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.port == nil else { return nil }
        let path = url.path.split(separator: "/")
        let validGitHub = host == "github.com" && path.count == 4 && path[2] == "pull" && Int(path[3]) != nil
        let validGitLab = path.count >= 5 && path[path.count - 3] == "-" && path[path.count - 2] == "merge_requests" && Int(path[path.count - 1]) != nil
        guard validGitHub || validGitLab else { return nil }
        return ["review", "--dry-run", url.absoluteString]
    }
}

public enum SenseiReviewRunner {
    /// The audited CLI cannot guarantee local inference. Enforce this in Core,
    /// not just at a button; an old caller must not silently launch a cloud CLI.
    public static func run(executablePath: String, url: URL, timeout: TimeInterval = 180) throws -> String {
        throw SenseiSnapshotError.localBackendUnavailable
    }
}

public enum SenseiReviewError: LocalizedError {
    case invalidRequest, couldNotStart, timedOut, outputTooLarge, failed(String)
    public var errorDescription: String? {
        switch self {
        case .invalidRequest: "Sensei or the pull request URL is unavailable or unsafe."
        case .couldNotStart: "Work Hub could not start Sensei."
        case .timedOut: "Sensei did not finish within three minutes."
        case .outputTooLarge: "Sensei returned too much output to display safely."
        case .failed(let detail): "Sensei dry run failed: \(detail)"
        }
    }
}
