import AppKit
import Foundation
import Network
import Security
import WorkHubCore

/// Shared, bounded loopback sign-in. Each connector stores its own grant.
enum GoogleOAuthBrowserFlow {
    @MainActor static func authorize(clientID: String, scope: String, clientSecret: String? = nil) async throws -> GmailOAuthTokens {
        try ProviderReadScope.validate()
        try NetworkAccessPolicy.requireOnline()
        let listener = try makeLoopbackListener()
        let port = try await start(listener)
        defer { listener.cancel() }

        let redirect = URL(string: "http://127.0.0.1:\(port)/")!
        var random = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else {
            throw GmailConnectionError.invalidCallback
        }
        let authorization = try GmailOAuthFlow.makeAuthorization(clientID: clientID, redirectURI: redirect, randomBytes: Data(random), scope: scope)
        guard let url = authorization.authorizationURL else { throw GmailConnectionError.invalidCallback }
        try ProviderReadScope.validate()
        let callback = try await receiveCallback(from: listener, authorizationURL: url, redirectURI: redirect)
        let code = try GmailOAuthFlow.authorizationCode(from: callback, expectedRedirectURI: redirect, expectedState: authorization.state)
        try ProviderReadScope.validate()
        let tokens = try await GmailOAuthTokenClient.exchange(authorizationCode: code, authorization: authorization, clientSecret: clientSecret)
        try ProviderReadScope.validate()
        guard let refreshToken = tokens.refreshToken, !refreshToken.isEmpty else { throw GmailOAuthError.missingRefreshToken }
        if let granted = tokens.scope, !GoogleOAuthScopes.includesRequested(scope, in: granted) { throw GmailOAuthError.accessDenied }
        return tokens
    }

    private static func makeLoopbackListener() throws -> NWListener {
        do { return try GoogleOAuthLoopback.makeListener() }
        catch { throw GmailConnectionError.listener(error.localizedDescription) }
    }

    private static func start(_ listener: NWListener) async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            let gate = GoogleCallbackGate()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard let port = listener.port?.rawValue else {
                        if gate.claim() { continuation.resume(throwing: GmailConnectionError.listener("no local port was assigned")) }
                        return
                    }
                    if gate.claim() { continuation.resume(returning: port) }
                case .failed(let error):
                    if gate.claim() { continuation.resume(throwing: GmailConnectionError.listener(error.localizedDescription)) }
                default: break
                }
            }
            listener.start(queue: DispatchQueue(label: "com.local.workhub.google-oauth-loopback"))
        }
    }

    @MainActor
    private static func receiveCallback(from listener: NWListener, authorizationURL: URL, redirectURI: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let gate = GoogleCallbackGate()
            let timeout = Task {
                do { try await Task.sleep(for: .seconds(180)) } catch { return }
                if gate.claim() {
                    listener.cancel()
                    continuation.resume(throwing: GmailConnectionError.callbackTimeout)
                }
            }
            listener.newConnectionHandler = { connection in
                connection.start(queue: DispatchQueue(label: "com.local.workhub.google-oauth-request"))
                receiveHTTPRequest(from: connection, accumulated: Data()) { data in
                    guard !gate.isClaimed else { connection.cancel(); return }
                    guard let data, let request = String(data: data, encoding: .utf8),
                          let firstLine = request.components(separatedBy: "\r\n").first,
                          let parts = Optional(firstLine.split(separator: " ")),
                          parts.count == 3, parts[0] == "GET", parts[2].hasPrefix("HTTP/1."),
                          parts[1].hasPrefix("/"),
                          let path = parts.dropFirst().first,
                          let callback = try? GoogleOAuthCallback.url(requestTarget: String(path), redirectURI: redirectURI) else {
                        if gate.claim() {
                            timeout.cancel()
                            connection.cancel()
                            continuation.resume(throwing: GmailConnectionError.invalidCallback)
                        }
                        return
                    }
                    guard gate.claim() else { connection.cancel(); return }
                    timeout.cancel()
                    let body = Data("Work Hub sign-in received. You can return to the app.".utf8)
                    let header = "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nConnection: close\r\nContent-Length: \(body.count)\r\n\r\n"
                    connection.send(content: Data(header.utf8) + body, completion: .contentProcessed { _ in
                        connection.cancel()
                        continuation.resume(returning: callback)
                    })
                }
            }
            if !NSWorkspace.shared.open(authorizationURL) {
                if gate.claim() {
                    timeout.cancel()
                    continuation.resume(throwing: GmailConnectionError.invalidCallback)
                }
            }
        }
    }

    private static func receiveHTTPRequest(from connection: NWConnection, accumulated: Data, completion: @escaping @Sendable (Data?) -> Void) {
        let remaining = 16_384 - accumulated.count
        guard remaining > 0 else { completion(nil); return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: remaining) { data, _, isComplete, error in
            guard error == nil, let data else { completion(nil); return }
            let combined = accumulated + data
            if combined.range(of: Data("\r\n\r\n".utf8)) != nil {
                completion(combined)
            } else if isComplete {
                completion(nil)
            } else {
                receiveHTTPRequest(from: connection, accumulated: combined, completion: completion)
            }
        }
    }

}

private final class GoogleCallbackGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    var isClaimed: Bool {
        lock.lock(); defer { lock.unlock() }
        return claimed
    }

    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !claimed else { return false }
        claimed = true
        return true
    }
}
