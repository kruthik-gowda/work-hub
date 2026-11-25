import Foundation
import CoreFoundation

enum ReviewCodeJSON {
    static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, number.doubleValue == Double(number.intValue) else { return nil }
        return number.intValue
    }
    static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }
}

public struct ReviewCodeLine: Codable, Equatable, Sendable {
    public let side: String
    public let number: Int
    public let text: String
}
public struct ReviewCodeFile: Equatable, Sendable {
    public let path: String
    public let lines: [ReviewCodeLine]
    public let partial: Bool
    public let reason: String?
    public var prompt: String { lines.map { "\($0.side):\($0.number) "+$0.text }.joined(separator:"\n") }
}
public enum ReviewCodeTarget: Sendable {
    case gitlab(GitLabConversationTarget), github(GitHubCodeTarget)
    public var url: URL { switch self { case .gitlab(let value): value.url; case .github(let value): value.url } }
}
public typealias GitLabCodeContext = ReviewCodeContext
public struct ReviewCodeContext: Sendable {
    public let target: ReviewCodeTarget
    public let head: String
    public let base: String
    public let files: [ReviewCodeFile]
    public let coverage: String
    public let checkedAt: Date
    public var headRepository: String? = nil
    public func usable(now: Date = .now) -> Bool { now >= checkedAt.addingTimeInterval(-300) && now.timeIntervalSince(checkedAt) <= 900 }
    public func link(file: ReviewCodeFile, line: ReviewCodeLine) -> URL? {
        var path: String
        switch target {
        case .gitlab:
            path = target.url.path.components(separatedBy:"/-/merge_requests/")[0]
            guard path != target.url.path else { return nil }
            path += "/-/blob/"+(line.side == "old" ? base : head)+"/"+file.path
        case .github:
            // GitHub's PR patch uses a merge-base; base.sha is the target branch
            // tip, so it cannot prove an old-side blob/line identity.
            guard line.side == "new", let repository = headRepository, GitHubCodeTarget.safeRepository(repository) else { return nil }
            path = "/"+repository+"/blob/"+head+"/"+file.path
        }
        var c = URLComponents(url:target.url,resolvingAgainstBaseURL:false); c?.path = path; c?.fragment = "L\(line.number)"; return c?.url
    }
}
public struct GitLabCodeRequest: Sendable {
    public let target: GitLabConversationTarget
    public let page: Int?
    public let timeout: TimeInterval
    public var path: String { "/api/v4/projects/\(target.projectID)/merge_requests/\(target.iid)"+(page.map { "/diffs?per_page=20&page=\($0)" } ?? "") }
    public var maximumBytes: Int { page == nil ? 512_000 : 2_000_000 }
}
public enum GitLabCodeReader {
    public static func safePath(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 500 && !value.hasPrefix("/") && !value.contains("\\") && !value.contains(":") && !value.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) && value.split(separator:"/",omittingEmptySubsequences:false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
    public static func file(path: String, diff: String, deleted: Bool, unavailable: Bool) throws -> ReviewCodeFile {
        guard safePath(path), diff.utf8.count <= 200_000 else { throw GitLabConversationError.invalidResponse }
        if unavailable || diff.isEmpty || diff.hasPrefix("Binary files ") || diff.hasPrefix("GIT binary patch") { return .init(path:path,lines:[],partial:true,reason:"Diff unavailable, collapsed, too large or binary") }
        let expression = try NSRegularExpression(pattern:#"^@@ -([0-9]+)(?:,([0-9]+))? \+([0-9]+)(?:,([0-9]+))? @@(?: .*)?$"#)
        var old = 0, new = 0, oldLeft = 0, newLeft = 0, active = false, lines: [ReviewCodeLine] = [], bytes = 0, clipped = false
        for raw in diff.components(separatedBy:"\n") {
            if raw.hasPrefix("@@") {
                if active && (oldLeft != 0 || newLeft != 0) { throw GitLabConversationError.invalidResponse }
                guard let match = expression.firstMatch(in:raw,range:NSRange(raw.startIndex...,in:raw)) else { throw GitLabConversationError.invalidResponse }
                func number(_ index: Int, fallback: Int) throws -> Int {
                    guard let range = Range(match.range(at:index),in:raw) else { return fallback }
                    guard let value = Int(raw[range]), (0...10_000_000).contains(value) else { throw GitLabConversationError.invalidResponse }; return value
                }
                old = try number(1,fallback:0); oldLeft = try number(2,fallback:1); new = try number(3,fallback:0); newLeft = try number(4,fallback:1); active = true; continue
            }
            if raw == "\\ No newline at end of file" || raw.isEmpty && oldLeft == 0 && newLeft == 0 { continue }
            guard active, let prefix = raw.first, ["+","-"," "].contains(prefix) else { throw GitLabConversationError.invalidResponse }
            let isOld = prefix != "+", isNew = prefix != "-"
            if isOld { guard oldLeft > 0 else { throw GitLabConversationError.invalidResponse }; oldLeft -= 1 }
            if isNew { guard newLeft > 0 else { throw GitLabConversationError.invalidResponse }; newLeft -= 1 }
            let body = String(raw.dropFirst()), number = deleted ? old : new
            if deleted ? isOld : isNew {
                let cost = body.utf8.count+32
                if bytes+cost > 4000 || lines.count >= 160 { clipped = true; break }
                guard number > 0, !body.unicodeScalars.contains(where:{ CharacterSet.controlCharacters.contains($0) && $0.value != 9 }) else { throw GitLabConversationError.invalidResponse }
                bytes += cost; lines.append(.init(side:deleted ? "old" : "new",number:number,text:body))
            }
            if isOld { old += 1 }; if isNew { new += 1 }
        }
        guard clipped || active && oldLeft == 0 && newLeft == 0 else { throw GitLabConversationError.invalidResponse }
        return .init(path:path,lines:lines,partial:clipped,reason:clipped ? "Only a bounded prefix of diff lines is included" : nil)
    }
    public static func read(target: GitLabConversationTarget, root: URL, validate: @Sendable () throws -> Void,
                            request: @escaping @Sendable (GitLabCodeRequest) async throws -> GitLabConversationResponse) async throws -> GitLabCodeContext {
        try target.validate(root:root)
        guard let expected = target.expectedHead, GitLabConversationTarget.isHead(expected), target.url.path.hasSuffix("/-/merge_requests/"+String(target.iid)) else { throw GitLabConversationError.invalidTarget }
        let deadline = ContinuousClock.now.advanced(by:.seconds(45))
        func get(_ page: Int?) async throws -> GitLabConversationResponse {
            try Task.checkCancellation(); try validate()
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            let duration = ContinuousClock.now.duration(to:deadline).components
            let input = GitLabCodeRequest(target:target,page:page,timeout:min(15,max(0.1,Double(duration.seconds)+Double(duration.attoseconds)/1e18)))
            let result = try await withThrowingTaskGroup(of:GitLabConversationResponse.self) { group in
                defer { group.cancelAll() }
                group.addTask { try await request(input) }; group.addTask { try await Task.sleep(for:.seconds(input.timeout)); throw URLError(.timedOut) }
                return try await group.next()!
            }
            try Task.checkCancellation(); try validate()
            guard result.data.count <= input.maximumBytes else { throw GitLabConversationError.invalidResponse }; return result
        }
        func header() async throws -> (String,String) {
            let data = try await get(nil).data
            guard let value = try JSONSerialization.jsonObject(with:data) as? [String:Any], ReviewCodeJSON.integer(value["id"]) == target.id, ReviewCodeJSON.integer(value["project_id"]) == target.projectID, ReviewCodeJSON.integer(value["iid"]) == target.iid, value["web_url"] as? String == target.url.absoluteString,
                  let head = value["sha"] as? String, head.lowercased() == expected.lowercased(), let refs = value["diff_refs"] as? [String:String], refs["head_sha"]?.lowercased() == head.lowercased(), let base = refs["base_sha"], GitLabConversationTarget.isHead(base) else { throw GitLabConversationError.changed }
            return (head.lowercased(),base.lowercased())
        }
        let first = try await header()
        var files: [ReviewCodeFile] = [], paths = Set<String>(), pages = 0, hasMore = false, omitted = 0
        for page in 1...3 {
            let response = try await get(page)
            guard let rows = try JSONSerialization.jsonObject(with:response.data) as? [[String:Any]], rows.count <= 20 else { throw GitLabConversationError.invalidResponse }
            pages += 1
            for row in rows {
                guard let old = row["old_path"] as? String, let new = row["new_path"] as? String, safePath(old), safePath(new), let deleted = ReviewCodeJSON.boolean(row["deleted_file"]) else { throw GitLabConversationError.invalidResponse }
                let path = deleted ? old : new
                guard paths.insert(path).inserted else { throw GitLabConversationError.invalidResponse }
                if files.count >= 12 { omitted += 1; continue }
                files.append(try file(path:path,diff:row["diff"] as? String ?? "",deleted:deleted,unavailable:row["too_large"] as? Bool == true || row["collapsed"] as? Bool == true || row["generated_file"] as? Bool == true))
            }
            let next = response.nextPage?.trimmingCharacters(in:.whitespacesAndNewlines)
            if let next, !next.isEmpty { guard Int(next) == page+1, String(page+1) == next else { throw GitLabConversationError.invalidResponse }; hasMore = true }
            else { hasMore = rows.count == 20 && response.nextPage == nil }
            if !hasMore || files.count >= 12 { break }
        }
        let last = try await header(); guard first == last else { throw GitLabConversationError.changed }
        let partial = hasMore || omitted > 0 || files.contains { $0.partial }
        let coverage = "\(files.count) files sampled in \(pages) page(s); \(omitted) returned files omitted. "+(partial ? "PARTIAL: more files/lines or unavailable diffs remain." : "Returned diff pages exhausted; repository context, tests and hidden server limits remain unknown.")+" Exact head/base checked before and after. No files outside these diff lines, tests or code execution."
        return .init(target:.gitlab(target),head:first.0,base:first.1,files:files,coverage:coverage,checkedAt:.now)
    }
}
