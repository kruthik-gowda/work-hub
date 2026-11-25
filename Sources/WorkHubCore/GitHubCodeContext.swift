import Foundation

public struct GitHubCodeTarget: Sendable, Equatable {
    public let url: URL
    public let expectedUpdatedAt: String
    public var repository: String { url.path.split(separator:"/").prefix(2).joined(separator:"/") }
    public var number: Int { Int(url.lastPathComponent) ?? 0 }
    public init(url: URL, expectedUpdatedAt: String) throws {
        let path = url.path.split(separator:"/")
        guard url.scheme == "https", url.host == "github.com", url.user == nil, url.password == nil, url.port == nil || url.port == 443, url.query == nil, url.fragment == nil,
              path.count == 4, path[2] == "pull", Int(path[3]).map({ $0 > 0 }) == true, Self.safeRepository(path.prefix(2).joined(separator:"/")), !expectedUpdatedAt.isEmpty, expectedUpdatedAt.utf8.count <= 100 else { throw GitLabConversationError.invalidTarget }
        self.url = url; self.expectedUpdatedAt = expectedUpdatedAt
    }
    public static func safeRepository(_ value: String) -> Bool {
        let parts = value.split(separator:"/",omittingEmptySubsequences:false)
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 100 && $0.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45,46,95].contains($0) } }
    }
}
public struct GitHubCodeRequest: Sendable {
    public let target: GitHubCodeTarget
    public let page: Int?
    public let timeout: TimeInterval
    public var url: URL { URL(string:"https://api.github.com/repos/"+target.repository+"/pulls/"+String(target.number)+(page.map { "/files?per_page=20&page=\($0)" } ?? ""))! }
    public var maximumBytes: Int { page == nil ? 512_000 : 2_000_000 }
}
public enum GitHubCodeReader {
    private struct Frame: Equatable { let head: String; let base: String; let headRepo: String?; let total: Int? }
    public static func read(target: GitHubCodeTarget, validate: @Sendable () throws -> Void, request: @escaping @Sendable (GitHubCodeRequest) async throws -> GitLabConversationResponse) async throws -> ReviewCodeContext {
        let deadline = ContinuousClock.now.advanced(by:.seconds(45))
        func get(_ page: Int?) async throws -> GitLabConversationResponse {
            try Task.checkCancellation(); try validate()
            let d = ContinuousClock.now.duration(to:deadline).components, seconds = Double(d.seconds)+Double(d.attoseconds)/1e18
            guard seconds > 0 else { throw URLError(.timedOut) }
            let input = GitHubCodeRequest(target:target,page:page,timeout:min(15,seconds))
            let response = try await withThrowingTaskGroup(of:GitLabConversationResponse.self) { group in
                defer { group.cancelAll() }; group.addTask { try await request(input) }; group.addTask { try await Task.sleep(for:.seconds(input.timeout)); throw URLError(.timedOut) }; return try await group.next()!
            }
            try Task.checkCancellation(); try validate(); guard response.data.count <= input.maximumBytes else { throw GitLabConversationError.invalidResponse }; return response
        }
        func header() async throws -> Frame {
            let data = try await get(nil).data
            guard let root = try JSONSerialization.jsonObject(with:data) as? [String:Any], ReviewCodeJSON.integer(root["number"]) == target.number, root["html_url"] as? String == target.url.absoluteString, root["updated_at"] as? String == target.expectedUpdatedAt,
                  let head = root["head"] as? [String:Any], let base = root["base"] as? [String:Any], let headSHA = head["sha"] as? String, let baseSHA = base["sha"] as? String,
                  GitLabConversationTarget.isHead(headSHA), GitLabConversationTarget.isHead(baseSHA), let baseRepo = base["repo"] as? [String:Any], baseRepo["full_name"] as? String == target.repository else { throw GitLabConversationError.changed }
            let headRepo = (head["repo"] as? [String:Any])?["full_name"] as? String
            guard headRepo.map(GitHubCodeTarget.safeRepository) ?? true else { throw GitLabConversationError.invalidResponse }
            let count = ReviewCodeJSON.integer(root["changed_files"])
            guard root["changed_files"] == nil || count.map({ $0 >= 0 && $0 <= 1_000_000 }) == true else { throw GitLabConversationError.invalidResponse }
            return .init(head:headSHA.lowercased(),base:baseSHA.lowercased(),headRepo:headRepo,total:count)
        }
        let before = try await header()
        var files: [ReviewCodeFile] = [], names = Set<String>(), inspected = 0, pages = 0, more = false
        for page in 1...3 {
            let response = try await get(page)
            guard let rows = try JSONSerialization.jsonObject(with:response.data) as? [[String:Any]], rows.count <= 20 else { throw GitLabConversationError.invalidResponse }
            pages += 1; inspected += rows.count
            for row in rows {
                guard let path = row["filename"] as? String, GitLabCodeReader.safePath(path), names.insert(path).inserted, let status = row["status"] as? String, ["added","removed","modified","renamed","copied","changed","unchanged"].contains(status) else { throw GitLabConversationError.invalidResponse }
                if files.count < 12 { files.append(try GitLabCodeReader.file(path:path,diff:row["patch"] as? String ?? "",deleted:status == "removed",unavailable:row["patch"] == nil)) }
            }
            var linkedNext = false
            if let link = response.link {
                guard link.utf8.count <= 16_000 else { throw GitLabConversationError.invalidResponse }
                for part in link.components(separatedBy:",") where part.contains("rel=\"next\"") {
                    guard let left = part.firstIndex(of:"<"), let right = part.firstIndex(of:">"), left < right,
                          let url = URL(string:String(part[part.index(after:left)..<right])), url.scheme == "https", url.host == "api.github.com", url.user == nil, url.password == nil, url.fragment == nil,
                          url.path == "/repos/"+target.repository+"/pulls/"+String(target.number)+"/files", let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems,
                          query.count == 2, query.contains(URLQueryItem(name:"per_page",value:"20")), query.contains(URLQueryItem(name:"page",value:String(page+1))) else { throw GitLabConversationError.invalidResponse }
                    linkedNext = true
                }
            }
            more = linkedNext || rows.count == 20
            if !more || files.count >= 12 { break }
        }
        guard try await header() == before else { throw GitLabConversationError.changed }
        let partial = more || inspected > files.count || (before.total.map({ $0 > files.count }) ?? true) || files.contains { $0.partial }
        let coverage = "\(files.count) files sampled in \(pages) page(s), \(inspected) rows inspected. "+(partial ? "PARTIAL: omitted/binary/truncated files or unknown total remain." : "Returned file sample exhausted; repository context and tests remain unknown.")+" GitHub head/target-base and loaded PR identity checked before/after. Old-side patch lines use a merge-base not verified here; deleted-file links return to the PR instead of a guessed blob. No code execution or source writes."
        return .init(target:.github(target),head:before.head,base:before.base,files:files,coverage:coverage,checkedAt:.now,headRepository:before.headRepo)
    }
}
