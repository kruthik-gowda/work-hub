import Foundation

public enum SlackMessagePermalink {
    public static func query(channel: String, timestamp: String) -> String? {
        guard channel.first == "C", channel.utf8.count <= 64,
              channel.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) }),
              timestamp.count <= 32, timestamp.split(separator: ".", omittingEmptySubsequences: false).count == 2,
              timestamp.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "channel", value: channel), URLQueryItem(name: "message_ts", value: timestamp)]
        return components.percentEncodedQuery
    }
    public static func validatedURL(_ raw: String, channel: String, timestamp: String) -> URL? {
        guard query(channel: channel, timestamp: timestamp) != nil,
              let url = URL(string: raw), url.scheme == "https", let host = url.host?.lowercased(),
              host.hasSuffix(".slack.com"), url.user == nil, url.password == nil, url.port == nil,
              url.path == "/archives/"+channel+"/p"+timestamp.replacingOccurrences(of: ".", with: "") else { return nil }
        return url
    }
}
