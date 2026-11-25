import Foundation
import CryptoKit

/// Temporary, host-owned metadata for an explicit local capture. Never part of
/// local-knowledge/model context merely because Local work is selected.
public struct GmailTaskCaptureSource: Codable, Equatable, Identifiable, Sendable {
    public let accountScope: String
    public let readScope: String
    public let lifetimeID: String
    public let messageID: String
    public let threadID: String?
    public let sender: String
    public let subject: String
    public let receivedAt: Date
    public let checkedAt: Date
    public let searchReference: String?
    public let selected: Bool
    public var id: String { "email-capture:"+Self.digest(accountScope+"|"+messageID) }
    public var taskSourceKey: String { "gmail:"+accountScope+":"+(threadID ?? messageID) }
    public func existingTask(in tasks: [DailyTask]) -> DailyTask? {
        tasks.first { $0.sourceKey == taskSourceKey } ?? tasks.first { $0.sourceKey == "gmail:"+accountScope+":"+messageID }
    }
    public var sourceURL: URL { URL(string: "https://mail.google.com/mail/u/0/#all/"+messageID)! }
    public var defaultTitle: String { String(("Review email: "+subject).prefix(120)) }
    public var defaultDetail: String { "From "+sender+" · reported message time "+receivedAt.formatted(.iso8601)+"\nHeader metadata only. Check the original email before deciding responsibility or a reply."
    }
    public init(item: GmailAttentionItem, accountScope: String, readScope: String, lifetimeID: String, checkedAt: Date, searchReference: String? = nil, selected: Bool = false, now: Date = .now) throws {
        self.accountScope = accountScope; self.readScope = readScope; self.lifetimeID = lifetimeID
        messageID = item.id; threadID = item.threadID; sender = item.sender; subject = item.subject; receivedAt = item.receivedAt
        self.checkedAt = checkedAt; self.searchReference = searchReference; self.selected = selected
        guard isUsable(now: now) else { throw WorkbenchCommandError.targetChanged }
    }
    public func isUsable(now: Date = .now) -> Bool {
        func scope(_ value: String) -> Bool { !value.isEmpty && value.utf8.count <= 1000 && !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }
        return scope(accountScope) && scope(readScope) && scope(lifetimeID) && GmailMessageIDPolicy.isValid(messageID, maximumLength: 256) &&
            (threadID.map { GmailMessageIDPolicy.isValid($0, maximumLength: 256) } ?? true) &&
            !sender.isEmpty && sender.utf8.count <= 800 && !subject.isEmpty && subject.utf8.count <= 1200 &&
            ![sender, subject].contains(where: { $0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }) &&
            receivedAt.timeIntervalSince1970.isFinite && receivedAt >= .distantPast && receivedAt <= .distantFuture &&
            checkedAt.timeIntervalSince1970.isFinite && checkedAt <= now.addingTimeInterval(60) && now.timeIntervalSince(checkedAt) <= 900 &&
            (searchReference.map { $0.range(of: #"^GE(?:[1-9]|1[0-9]|20)$"#, options: .regularExpression) != nil } ?? true)
    }
    public func suggestion(title: String?, detail: String?, priority: DailyTaskPriority?) -> LocalTaskSuggestion {
        .init(title: title ?? defaultTitle, detail: detail ?? defaultDetail, sourceLabel: "Gmail", sourceKey: taskSourceKey, evidenceURL: sourceURL, priority: priority ?? .normal, sourceFreshness: "User-selected header metadata; browser account routing unverified", signalAt: receivedAt, explicitCategory: .importantEmail)
    }
    private static func digest(_ value: String) -> String { SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined() }
}
