import Foundation

public struct SlackJoinedChannelResource: Decodable, Sendable {
    public let id: String
    public let name: String
    public let is_private: Bool?
    public let is_archived: Bool?

    /// users.conversations establishes membership; is_member is often absent.
    /// Keep private/ambiguous records out even if the API returns an extra type.
    public var publicChannel: SlackChannel? {
        guard is_private == false, is_archived != true, !id.isEmpty, !name.isEmpty else { return nil }
        return SlackChannel(id: id, name: name)
    }
}

public enum SlackJoinedChannelDirectory {
    public static func path(cursor: String? = nil) -> String {
        var query = URLComponents()
        query.queryItems = [URLQueryItem(name: "types", value: "public_channel"), URLQueryItem(name: "exclude_archived", value: "true"), URLQueryItem(name: "limit", value: "200")]
        if let cursor { query.queryItems?.append(URLQueryItem(name: "cursor", value: cursor)) }
        return "users.conversations?\((query.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B"))"
    }
}
