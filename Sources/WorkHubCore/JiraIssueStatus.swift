import Foundation

public enum JiraReadError: LocalizedError {
    case invalid, unavailable, changed, http(Int)
    public var errorDescription: String? {
        switch self {
        case .invalid: "Jira returned invalid or mismatched issue metadata. No status was accepted."
        case .unavailable: "Connect Jira in Settings to check current issue status. Codex's Jira connection is separate from Work Hub."
        case .changed: "Jira access or issue state changed. Read Slack again before saving these suggestions."
        case .http(let code): "Jira status is unavailable (HTTP \(code)). Check read permissions or retry; unavailable does not mean open or completed."
        }
    }
}
public struct JiraReadSite: Codable, Equatable, Sendable {
    public let origin: String
    public let cloudID: String
    private enum CodingKeys: String, CodingKey { case origin, cloudID }
    public init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: CodingKeys.self); try self.init(origin: c.decode(String.self, forKey: .origin), cloudID: c.decode(String.self, forKey: .cloudID)) }
    public init(origin: String, cloudID: String) throws {
        guard origin.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let u = URLComponents(string: origin), u.scheme == "https", u.user == nil, u.password == nil, u.port == nil, u.query == nil, u.fragment == nil,
              ["", "/"].contains(u.path), let host = u.host?.lowercased(), host.range(of: #"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.atlassian\.net$"#, options: .regularExpression) != nil,
              let id = UUID(uuidString: cloudID) else { throw JiraReadError.invalid }
        self.origin = "https://"+host; self.cloudID = id.uuidString.lowercased()
    }
    public static func validKey(_ value: String) -> Bool { value.range(of: #"\A[A-Z][A-Z0-9]{1,14}-[1-9][0-9]{0,8}\z"#, options: .regularExpression) != nil }
    public func request(key: String? = nil) throws -> URLRequest {
        if let key, !Self.validKey(key) { throw JiraReadError.invalid }
        let suffix = key.map { "issue/"+$0+"?fields=status,assignee,resolution,updated&updateHistory=false" } ?? "myself"
        let url = URL(string: "https://api.atlassian.com/ex/jira/"+cloudID+"/rest/api/3/"+suffix)!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpMethod = "GET"; request.httpShouldHandleCookies = false; request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
    public func browse(_ key: String) -> URL? { Self.validKey(key) ? URL(string: origin+"/browse/"+key) : nil }
}
public struct JiraIssueStatus: Equatable, Sendable {
    public enum State: String, Sendable { case open, done, unknown }
    public let key: String
    public let state: State
    public let assigneeID: String?
    public let checkedAt: Date
    public init(key: String, state: State, assigneeID: String?, checkedAt: Date = .now) { self.key = key; self.state = state; self.assigneeID = assigneeID; self.checkedAt = checkedAt }
    public func fresh(now: Date = .now) -> Bool { checkedAt <= now.addingTimeInterval(60) && now.timeIntervalSince(checkedAt) <= 300 }
    public static func parse(_ data: Data, key: String, checkedAt: Date = .now) throws -> Self {
        struct Issue: Decodable {
            struct Fields: Decodable {
                struct Status: Decodable { struct Category: Decodable { let key: String }; let statusCategory: Category }
                struct User: Decodable { let accountId: String }
                let status: Status; let assignee: User?
            }
            let key: String; let fields: Fields
        }
        guard data.count <= 65_536, JiraReadSite.validKey(key) else { throw JiraReadError.invalid }
        let issue = try JSONDecoder().decode(Issue.self, from: data)
        // Moved issues are returned under a different key. Require a fresh
        // explicit identity rather than silently treating the old link as it.
        guard issue.key == key, ["new", "indeterminate", "done"].contains(issue.fields.status.statusCategory.key),
              issue.fields.assignee.map({ !$0.accountId.isEmpty && $0.accountId.utf8.count <= 200 && $0.accountId.rangeOfCharacter(from: .controlCharacters) == nil }) ?? true else { throw JiraReadError.invalid }
        return .init(key: key, state: issue.fields.status.statusCategory.key == "done" ? .done : .open, assigneeID: issue.fields.assignee?.accountId, checkedAt: checkedAt)
    }
    public static func accountID(_ data: Data) throws -> String {
        struct User: Decodable { let accountId: String; let active: Bool }
        guard data.count <= 65_536 else { throw JiraReadError.invalid }
        let user = try JSONDecoder().decode(User.self, from: data)
        guard user.active, !user.accountId.isEmpty, user.accountId.utf8.count <= 200, user.accountId.rangeOfCharacter(from: .controlCharacters) == nil else { throw JiraReadError.invalid }
        return user.accountId
    }
}
