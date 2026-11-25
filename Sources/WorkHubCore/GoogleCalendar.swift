import Foundation

public enum GoogleOAuthCallback {
    /// Preserve the listener's ephemeral port; never interpret the request target as a host.
    public static func url(requestTarget: String, redirectURI: URL) throws -> URL {
        guard requestTarget.utf8.count <= 16_384,
              requestTarget == "/" || requestTarget.hasPrefix("/?"),
              !requestTarget.contains("#"),
              redirectURI.scheme == "http", redirectURI.host == "127.0.0.1", redirectURI.port != nil,
              redirectURI.user == nil, redirectURI.password == nil,
              let url = URL(string: "http://127.0.0.1:\(redirectURI.port!)\(requestTarget)", encodingInvalidCharacters: false),
              url.host == redirectURI.host, url.port == redirectURI.port, url.path == "/" else { throw GmailOAuthError.invalidCallback }
        return url
    }
}

public struct GoogleCalendarSnapshot: Sendable {
    public let meetings: [MeetingSummary]
    public let scopeDigest: String
    public let refreshedAt: Date
    public let isPartial: Bool
}

public enum GoogleCalendarError: LocalizedError {
    case unauthorized, forbidden, invalidResponse, redirect, http(Int)
    public var errorDescription: String? {
        switch self {
        case .unauthorized: "Google Calendar rejected this authorization. Disconnect and connect Google Calendar again."
        case .forbidden: "Google Calendar denied access. Enable Calendar API in the OAuth project and approve calendar.events.readonly; your Workspace administrator may need to allow the app."
        case .invalidResponse: "Google Calendar returned an invalid event response. Try refreshing again."
        case .redirect: "Google Calendar redirected the request. Work Hub blocked it to protect your token."
        case .http(let status): "Google Calendar returned HTTP \(status). Wait before refreshing if your account is rate limited."
        }
    }
}

public enum GoogleCalendarAPIClient {
    public static let readOnlyScope = "https://www.googleapis.com/auth/calendar.events.readonly"
    public static let maximumResponseBytes = 1_000_000
    public static let maximumPages = 3
    public static let fields = "nextPageToken,items(id,status,summary,start,end,hangoutLink,conferenceData(entryPoints(entryPointType,uri)))"

    /// Primary calendar only. No attendee lists, descriptions, email, or attachments are requested.
    public static func fetch(accessToken: String, identity: CalendarEventIdentity, now: Date = .now, using session: URLSession = .shared) async throws -> GoogleCalendarSnapshot {
        try NetworkAccessPolicy.requireOnline()
        guard !accessToken.isEmpty else { throw GoogleCalendarError.unauthorized }
        var meetings: [String: MeetingSummary] = [:]
        var pageToken: String?
        var seenTokens = Set<String>()
        var partial = false
        let start = MeetingEventQueryWindow.start(now: now)
        let end = now.addingTimeInterval(24 * 60 * 60)
        let formatter = ISO8601DateFormatter()
        for page in 0..<maximumPages {
            var components = URLComponents(string: "https://www.googleapis.com/calendar/v3/calendars/primary/events")!
            components.queryItems = [
                URLQueryItem(name: "timeMin", value: formatter.string(from: start)),
                URLQueryItem(name: "timeMax", value: formatter.string(from: end)),
                URLQueryItem(name: "timeZone", value: TimeZone.current.identifier),
                URLQueryItem(name: "singleEvents", value: "true"),
                URLQueryItem(name: "orderBy", value: "startTime"),
                URLQueryItem(name: "showDeleted", value: "false"),
                URLQueryItem(name: "maxResults", value: "250"),
                URLQueryItem(name: "fields", value: fields)
            ]
            if let pageToken { components.queryItems?.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            var request = URLRequest(url: components.url!)
            ProviderRequestPolicy.disableCaching(for: &request)
            request.httpShouldHandleCookies = false
            request.timeoutInterval = 20
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            do {
                let (data, response) = try await BoundedHTTPResponseReader.read(request, using: session, maximumBytes: maximumResponseBytes, delegate: GoogleCalendarRedirectBlocker())
                switch response.statusCode {
                case 200: break
                case 300..<400: throw GoogleCalendarError.redirect
                case 401: throw GoogleCalendarError.unauthorized
                case 403: throw GoogleCalendarError.forbidden
                default: throw GoogleCalendarError.http(response.statusCode)
                }
                let payload = try JSONDecoder().decode(EventPage.self, from: data)
                guard payload.items.count <= 250 else { throw GoogleCalendarError.invalidResponse }
                for event in payload.items {
                    if event.status == "cancelled" { continue }
                    guard let meeting = event.meeting(identity: identity), meeting.endsAt > start, meeting.startsAt < end else { partial = true; continue }
                    meetings[meeting.id] = meeting
                }
                guard let next = payload.nextPageToken, !next.isEmpty else { break }
                guard next.utf8.count <= 4096, !next.contains(where: { $0.isNewline || $0.isWhitespace }), seenTokens.insert(next).inserted,
                      page + 1 < maximumPages else { partial = true; break }
                pageToken = next
            } catch {
                // An auth/transport failure on the first page is unavailable; later failures preserve bounded partial results.
                if page == 0 { throw error }
                partial = true
                break
            }
        }
        try ProviderReadScope.validate()
        return GoogleCalendarSnapshot(meetings: meetings.values.sorted { $0.startsAt < $1.startsAt }, scopeDigest: identity.scopeDigest, refreshedAt: now, isPartial: partial)
    }

    private struct EventPage: Decodable { let items: [Event]; let nextPageToken: String? }
    private struct Event: Decodable {
        let id: String
        let status: String?
        let summary: String?
        let start: EventTime?
        let end: EventTime?
        let hangoutLink: String?
        let conferenceData: Conference?

        func meeting(identity: CalendarEventIdentity) -> MeetingSummary? {
            guard !id.isEmpty, id.utf8.count <= 1024, let start, let end,
                  let startsAt = start.value, let endsAt = end.value, endsAt > startsAt,
                  (start.date != nil) == (end.date != nil) else { return nil }
            let video = conferenceData?.entryPoints?.first { $0.entryPointType == "video" }?.uri
            let join = [hangoutLink, video].compactMap { $0 }.compactMap { URL(string: $0) }.first {
                $0.scheme == "https" && $0.host != nil && $0.user == nil && $0.password == nil && $0.port == nil
            }
            return MeetingSummary(id: identity.occurrenceID(eventID: id, startsAt: startsAt, endsAt: endsAt), title: summary ?? "Untitled meeting", startsAt: startsAt, endsAt: endsAt, joinURL: join, isAllDay: start.date != nil)
        }
    }
    private struct Conference: Decodable { let entryPoints: [EntryPoint]? }
    private struct EntryPoint: Decodable { let entryPointType: String?; let uri: String? }
    private struct EventTime: Decodable {
        let dateTime: String?
        let date: String?
        var value: Date? {
            if let dateTime {
                let formatter = ISO8601DateFormatter()
                if let result = formatter.date(from: dateTime) { return result }
                formatter.formatOptions.insert(.withFractionalSeconds)
                return formatter.date(from: dateTime)
            }
            guard let date else { return nil }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = .current
            formatter.dateFormat = "yyyy-MM-dd"
            formatter.isLenient = false
            guard let result = formatter.date(from: date), formatter.string(from: result) == date else { return nil }
            return result
        }
    }
}

private final class GoogleCalendarRedirectBlocker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
