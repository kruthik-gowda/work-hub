import Foundation

public enum SenseiSnapshotError: LocalizedError {
    case invalid, unsupported, targetChanged, localBackendUnavailable
    public var errorDescription: String? {
        switch self {
        case .invalid: "This is not a supported, bounded Sensei review snapshot. No saved review was changed."
        case .unsupported: "This Sensei snapshot uses an unsupported schema. Its file was left unchanged."
        case .targetChanged: "The snapshot does not match this exact review URL and checked commit. Refresh the review; a timestamp is not a commit identity."
        case .localBackendUnavailable: "The audited Sensei CLI supports Codex/Claude and automatic backend fallback, not a verified local model. Work Hub cannot launch it under its local-only policy. Import an explicitly selected review snapshot instead."
        }
    }
}

public struct SenseiFinding: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case must, nit, test }
    public let file: String
    public let line: Int
    public let confidence: Int
    public let type: Kind
    public let body: String
    public var id: String { SourceNotificationStateStore.digest(type.rawValue+"|"+file+"|"+String(line)+"|"+body) }
    public var location: String { file+(line > 0 ? ":"+String(line) : " · no line specified") }
    public var localDraft: String { "Sensei finding to verify · "+location+"\n"+body }
}

/// Sensei review_cache.py schema_version 1. Import is explicit; Work Hub never
/// scans Sensei's config/cache, discovers credentials or runs its AI backend.
public struct SenseiSnapshot: Codable, Equatable, Sendable {
    public struct Refs: Codable, Equatable, Sendable { public let base_sha: String; public let head_sha: String; public let start_sha: String }
    public let schema_version: Int
    public let created_at: String
    public let mr_url: String
    public let project_path: String
    public let mr_iid: Int
    public let title: String
    public let diff_refs: Refs
    public let comments: [SenseiFinding]
    public let test_summary: String?
    public static func isCommit(_ value: String) -> Bool { [40, 64].contains(value.count) && value.allSatisfy { "0123456789abcdefABCDEF".contains($0) } }
    public static func parse(_ data: Data, expectedURL: URL, expectedHead: String, now: Date = .now) throws -> Self {
        guard data.count <= 60_000, SenseiReviewCommand.arguments(for: expectedURL) != nil else { throw SenseiSnapshotError.invalid }
        // Version is checked before decoding the rest so newer formats have a
        // useful error, and no partial/misinterpreted findings are accepted.
        struct Header: Decodable { let schema_version: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw SenseiSnapshotError.invalid }
        guard header.schema_version == 1 else { throw SenseiSnapshotError.unsupported }
        guard let value = try? JSONDecoder().decode(Self.self, from: data) else { throw SenseiSnapshotError.invalid }
        guard isCommit(expectedHead), isCommit(value.diff_refs.head_sha), value.diff_refs.head_sha.caseInsensitiveCompare(expectedHead) == .orderedSame,
              value.mr_url == expectedURL.absoluteString, value.mr_iid > 0,
              expectedURL.path.split(separator: "/").last.flatMap({ Int($0) }) == value.mr_iid else { throw SenseiSnapshotError.targetChanged }
        let parts = expectedURL.path.split(separator: "/").map(String.init)
        let project = expectedURL.host?.lowercased() == "github.com" ? parts.prefix(2).joined(separator: "/") : parts.dropLast(3).joined(separator: "/")
        let fractional = ISO8601DateFormatter(); fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = fractional.date(from: value.created_at) ?? ISO8601DateFormatter().date(from: value.created_at)
        guard project == value.project_path, let date, date <= now.addingTimeInterval(300), value.title.utf8.count <= 2000,
              [value.diff_refs.base_sha, value.diff_refs.start_sha].allSatisfy({ $0.isEmpty || isCommit($0) }),
              value.comments.count <= 128, Set(value.comments.map(\.id)).count == value.comments.count,
              (value.test_summary?.utf8.count ?? 0) <= 20_000,
              value.comments.allSatisfy({ finding in
                  let path = finding.file.split(separator: "/", omittingEmptySubsequences: false)
                  return !finding.file.isEmpty && finding.file.utf8.count <= 1000 && !finding.file.hasPrefix("/") && !finding.file.contains("\\") && !finding.file.contains(":") && !path.contains("..") && !path.contains(".") && !path.contains("") && !finding.file.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) && finding.line >= 0 && finding.line <= 10_000_000 && (80...100).contains(finding.confidence) && !finding.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && finding.body.utf8.count <= 8000
              }) else { throw SenseiSnapshotError.invalid }
        return value
    }
    public func encoded() throws -> Data { let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]; return try encoder.encode(self) }
}
