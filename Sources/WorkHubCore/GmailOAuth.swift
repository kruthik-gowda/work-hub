import CryptoKit
import Foundation

public struct GmailOAuthAuthorization: Equatable, Sendable {
    public let clientID: String
    public let redirectURI: URL
    public let state: String
    public let verifier: String
    public let challenge: String
    public let scope: String

    public init(clientID: String, redirectURI: URL, state: String, verifier: String, challenge: String, scope: String = GmailAPIClient.metadataScope) {
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.state = state
        self.verifier = verifier
        self.challenge = challenge
        self.scope = scope
    }

    public var authorizationURL: URL? {
        guard var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth") else { return nil }
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI.absoluteString),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        return components.url
    }
}

public enum GmailOAuthError: LocalizedError, Equatable {
    case invalidClientID
    case invalidClientSecret
    case invalidRedirect
    case invalidCallback
    case stateMismatch
    case accessDenied
    case assistantContentAccessRequired
    case reconnectRequired
    case tokenExchangeFailed(String)
    case tokenResponseTooLarge
    case missingRefreshToken

    public var errorDescription: String? {
        switch self {
        case .invalidClientID: "Enter a Google OAuth Desktop client ID."
        case .invalidClientSecret: "Paste the Google Desktop client secret into the secure field. It is stored only in Keychain after sign-in."
        case .invalidRedirect: "Could not create a secure local Google sign-in callback."
        case .invalidCallback: "Google returned an invalid sign-in callback. Try connecting this Google source again."
        case .stateMismatch: "Google sign-in state did not match. No credentials were saved."
        case .accessDenied: "Google access was not granted. No credentials were saved."
        case .assistantContentAccessRequired: "Local email Q&A needs its separate Google gmail.readonly consent. Enable it from Connections."
        case .reconnectRequired: "Google authorization expired or was revoked. Disconnect this Google source, then connect it again."
        case .tokenExchangeFailed(let reason): "Google could not complete authorization: \(reason)"
        case .tokenResponseTooLarge: "Google returned an unusually large Google authorization response. No credentials were saved; try connecting again."
        case .missingRefreshToken: "Google did not return a refresh token. Disconnect this Google source, then connect again and approve the requested access."
        }
    }
}

public enum GmailOAuthFlow {
    public static func makeAuthorization(clientID: String, redirectURI: URL, randomBytes: Data, scope: String = GmailAPIClient.metadataScope) throws -> GmailOAuthAuthorization {
        let normalized = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.count <= 512,
              normalized.hasSuffix(".apps.googleusercontent.com"),
              !normalized.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            throw GmailOAuthError.invalidClientID
        }
        guard redirectURI.scheme == "http",
              redirectURI.host == "127.0.0.1",
              redirectURI.port != nil,
              redirectURI.path.isEmpty || redirectURI.path == "/",
              redirectURI.query == nil,
              redirectURI.fragment == nil else {
            throw GmailOAuthError.invalidRedirect
        }
        guard randomBytes.count >= 32 else { throw GmailOAuthError.invalidCallback }
        let verifier = randomBytes.base64URLEncodedString()
        let state = Data(SHA256.hash(data: randomBytes + Data("work-hub-gmail-state".utf8))).base64URLEncodedString()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
        guard GoogleOAuthScopes.isSupported(scope) else { throw GmailOAuthError.invalidClientID }
        return GmailOAuthAuthorization(clientID: normalized, redirectURI: redirectURI, state: state, verifier: verifier, challenge: challenge, scope: scope)
    }

    public static func authorizationCode(from callbackURL: URL, expectedRedirectURI: URL, expectedState: String) throws -> String {
        guard callbackURL.scheme == expectedRedirectURI.scheme,
              callbackURL.host == expectedRedirectURI.host,
              callbackURL.port == expectedRedirectURI.port,
              callbackURL.path == expectedRedirectURI.path, callbackURL.user == nil, callbackURL.password == nil, callbackURL.fragment == nil else {
            throw GmailOAuthError.invalidCallback
        }
        let values = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard ["state", "code", "error"].allSatisfy({ name in values.filter { $0.name == name }.count <= 1 }) else { throw GmailOAuthError.invalidCallback }
        guard let returnedState = values.first(where: { $0.name == "state" })?.value,
              returnedState == expectedState else { throw GmailOAuthError.stateMismatch }
        if values.contains(where: { $0.name == "error" && $0.value == "access_denied" }) {
            throw GmailOAuthError.accessDenied
        }
        guard let code = values.first(where: { $0.name == "code" })?.value,
              !code.isEmpty, code.count <= 4_096 else { throw GmailOAuthError.invalidCallback }
        return code
    }
}

public struct GmailOAuthTokens: Decodable, Sendable {
    public let accessToken: String
    public let refreshToken: String?
    public let expiresIn: Int
    public let scope: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case scope
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        refreshToken = try container.decodeIfPresent(String.self, forKey: .refreshToken)
        expiresIn = try container.decode(Int.self, forKey: .expiresIn)
        scope = try container.decodeIfPresent(String.self, forKey: .scope)
        guard !accessToken.isEmpty, expiresIn > 0 else { throw GmailOAuthError.invalidCallback }
    }
}

public enum GmailOAuthTokenClient {
    private static let endpoint = URL(string: "https://oauth2.googleapis.com/token")!
    public static let maximumTokenResponseBytes = 64_000

    public static func exchange(authorizationCode: String, authorization: GmailOAuthAuthorization, clientSecret: String? = nil, using session: URLSession = .shared) async throws -> GmailOAuthTokens {
        var fields = [
            "client_id": authorization.clientID,
            "code": authorizationCode,
            "code_verifier": authorization.verifier,
            "grant_type": "authorization_code",
            "redirect_uri": authorization.redirectURI.absoluteString
        ]
        if let clientSecret { fields["client_secret"] = try validatedClientSecret(clientSecret) }
        return try await post(fields, using: session)
    }

    public static func refresh(clientID: String, refreshToken: String, clientSecret: String? = nil, using session: URLSession = .shared) async throws -> GmailOAuthTokens {
        guard !refreshToken.isEmpty else { throw GmailOAuthError.missingRefreshToken }
        var fields = [
            "client_id": clientID,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token"
        ]
        if let clientSecret { fields["client_secret"] = try validatedClientSecret(clientSecret) }
        return try await post(fields, using: session)
    }

    public static func validatedClientSecret(_ value: String) throws -> String {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 512, !value.contains(where: { $0.isWhitespace }),
              !value.hasSuffix(".apps.googleusercontent.com") else { throw GmailOAuthError.invalidClientSecret }
        return value
    }

    private static func post(_ fields: [String: String], using session: URLSession) async throws -> GmailOAuthTokens {
        try ProviderReadScope.validate()
        try NetworkAccessPolicy.requireOnline()
        var request = URLRequest(url: endpoint)
        ProviderRequestPolicy.disableCaching(for: &request)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.timeoutInterval = 20
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var components = URLComponents()
        components.queryItems = fields.keys.sorted().map { URLQueryItem(name: $0, value: fields[$0]) }
        request.httpBody = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (bytes, response) = try await session.bytes(for: request, delegate: GmailOAuthRedirectBlocker())
        try ProviderReadScope.validate()
        if response.expectedContentLength > Int64(maximumTokenResponseBytes) {
            throw GmailOAuthError.tokenResponseTooLarge
        }
        var data = Data()
        if response.expectedContentLength > 0 {
            data.reserveCapacity(min(Int(response.expectedContentLength), maximumTokenResponseBytes))
        }
        for try await byte in bytes {
            guard data.count < maximumTokenResponseBytes else { throw GmailOAuthError.tokenResponseTooLarge }
            data.append(byte)
            if data.count & 4095 == 0 { try ProviderReadScope.validate() }
        }
        try ProviderReadScope.validate()
        guard let response = response as? HTTPURLResponse else { throw GmailOAuthError.tokenExchangeFailed("invalid response") }
        guard (200..<300).contains(response.statusCode) else {
            let tokenError = try? JSONDecoder().decode(TokenError.self, from: data)
            if tokenError?.code == "invalid_grant" { throw GmailOAuthError.reconnectRequired }
            var message = tokenError?.errorDescription ?? "HTTP \(response.statusCode)"
            for key in ["client_secret", "code", "code_verifier", "refresh_token"] {
                if let value = fields[key], !value.isEmpty { message = message.replacingOccurrences(of: value, with: "[redacted]") }
            }
            throw GmailOAuthError.tokenExchangeFailed(String(message.prefix(240)))
        }
        return try JSONDecoder().decode(GmailOAuthTokens.self, from: data)
    }

    private struct TokenError: Decodable {
        let code: String?
        let errorDescription: String?
        enum CodingKeys: String, CodingKey {
            case code = "error"
            case errorDescription = "error_description"
        }
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

private final class GmailOAuthRedirectBlocker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
