import Foundation

/// Bounded profile payload for the one explicitly supported Slack write.
public struct SlackStatusProfile: Codable, Equatable, Sendable {
    public let status_text: String
    public let status_emoji: String
    public let status_expiration: Int

    public init(text: String, emoji: String, expiration: Date?, now: Date = .now) throws {
        guard text.count <= 100, emoji.count <= 32,
              !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !emoji.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              expiration.map({ $0 > now && $0.timeIntervalSince1970 < Double(Int.max) }) ?? true else {
            throw SlackStatusProfileError.invalidValue
        }
        self.status_text = text
        self.status_emoji = emoji
        self.status_expiration = expiration.map { Int($0.timeIntervalSince1970) } ?? 0
    }
}

public enum SlackStatusProfileError: LocalizedError {
    case invalidValue
    public var errorDescription: String? { "Slack status text, emoji, or expiration is invalid." }
}

public enum SlackStatusAPIError: LocalizedError {
    case invalidRequest
    case unavailable
    case missingScope
    case rejected(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRequest: "The Slack status request was invalid."
        case .unavailable: "Slack could not be reached or returned an invalid response."
        case .missingScope: "Slack denied the write. Grant users.profile:write to the separate status token."
        case .rejected(let error): "Slack rejected the status update (\(error))."
        }
    }
}

public enum SlackStatusAPIClient {
    public static let endpoint = URL(string: "https://slack.com/api/users.profile.set")!

    public static func makeRequest(profile: SlackStatusProfile, token: String) throws -> URLRequest {
        guard !token.isEmpty else { throw SlackStatusAPIError.invalidRequest }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        ProviderRequestPolicy.disableCaching(for: &request)
        let profileData = try JSONEncoder().encode(profile)
        guard let profileJSON = String(data: profileData, encoding: .utf8) else { throw SlackStatusAPIError.invalidRequest }
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "profile", value: profileJSON)]
        guard let body = form.percentEncodedQuery else { throw SlackStatusAPIError.invalidRequest }
        request.httpBody = Data(body.utf8)
        return request
    }

    public static func set(profile: SlackStatusProfile, token: String, using session: URLSession = .shared) async throws {
        let request = try makeRequest(profile: profile, token: token)
        do {
            let (data, response) = try await BoundedHTTPResponseReader.read(request, using: session, maximumBytes: 256 * 1_024, delegate: SlackStatusRedirectBlocker())
            guard response.statusCode == 200,
                  response.url?.absoluteString == endpoint.absoluteString else { throw SlackStatusAPIError.unavailable }
            let payload = try JSONDecoder().decode(StatusResponse.self, from: data)
            guard payload.ok else {
                if payload.error == "missing_scope" { throw SlackStatusAPIError.missingScope }
                throw SlackStatusAPIError.rejected(payload.error ?? "unknown_error")
            }
        } catch let error as SlackStatusAPIError {
            throw error
        } catch {
            throw SlackStatusAPIError.unavailable
        }
    }

    private struct StatusResponse: Decodable { let ok: Bool; let error: String? }
}

private final class SlackStatusRedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
