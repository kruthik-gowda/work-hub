import Foundation
import Network

public enum GoogleOAuthScopes {
    public static let workReadOnly = GmailAPIClient.metadataScope + " " + GoogleCalendarAPIClient.readOnlyScope

    public static func isSupported(_ scope: String) -> Bool {
        [GmailAPIClient.metadataScope, GmailAPIClient.readOnlyScope, GoogleCalendarAPIClient.readOnlyScope, workReadOnly].contains(scope)
    }

    public static func includesRequested(_ requested: String, in granted: String) -> Bool {
        Set(requested.split(separator: " ")).isSubset(of: Set(granted.split(separator: " ")))
    }
}

public enum GoogleOAuthLoopback {
    public static func makeListener() throws -> NWListener {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .init("127.0.0.1"), port: .any)
        let listener = try NWListener(using: parameters, on: .any)
        // Network.framework fails with EINVAL if start() has no connection
        // handler. Reject early traffic until the browser-flow handler is set.
        listener.newConnectionHandler = { $0.cancel() }
        return listener
    }
}
