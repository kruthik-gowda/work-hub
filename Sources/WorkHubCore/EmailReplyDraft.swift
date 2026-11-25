import Foundation

/// A reviewed local document, never a Gmail draft or evidence of a sent reply.
public struct EmailReplyDraft: Codable, Equatable, Sendable {
    public let accountScope: String
    public let messageID: String
    public let threadID: String?
    public let sender: String
    public let subject: String
    public let receivedAt: Date
    public let metadataCheckedAt: Date
    public let createdAt: Date
    public let updatedAt: Date
    public let text: String
    public var sourceKey: String { "gmail:"+accountScope+":"+(threadID ?? messageID) }
    public var contextID: String { "source:"+sourceKey }
    public var sourceURL: URL { URL(string: "https://mail.google.com/mail/u/0/#all/"+messageID)! }
    public init(source: GmailTaskCaptureSource, text: String, previous: Self? = nil, now: Date = .now) throws {
        guard source.isUsable(now: now), previous == nil || previous?.sourceKey == source.taskSourceKey else { throw WorkbenchCommandError.targetChanged }
        accountScope = source.accountScope; messageID = source.messageID; threadID = source.threadID
        sender = source.sender; subject = source.subject; receivedAt = source.receivedAt; metadataCheckedAt = source.checkedAt
        createdAt = previous?.createdAt ?? now; updatedAt = now; self.text = text
        guard isValid else { throw WorkOrganizationError.invalid }
    }
    public func replacingText(_ text: String, now: Date = .now) throws -> Self {
        let value = Self(accountScope: accountScope, messageID: messageID, threadID: threadID, sender: sender, subject: subject, receivedAt: receivedAt, metadataCheckedAt: metadataCheckedAt, createdAt: createdAt, updatedAt: now, text: text)
        guard value.isValid else { throw WorkOrganizationError.invalid }; return value
    }
    private init(accountScope: String, messageID: String, threadID: String?, sender: String, subject: String, receivedAt: Date, metadataCheckedAt: Date, createdAt: Date, updatedAt: Date, text: String) {
        self.accountScope = accountScope; self.messageID = messageID; self.threadID = threadID; self.sender = sender; self.subject = subject
        self.receivedAt = receivedAt; self.metadataCheckedAt = metadataCheckedAt; self.createdAt = createdAt; self.updatedAt = updatedAt; self.text = text
    }
    public var isValid: Bool {
        func line(_ value: String, limit: Int) -> Bool { !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= limit && !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }
        return line(accountScope, limit: 1000) && line(sender, limit: 800) && line(subject, limit: 1200) &&
            GmailMessageIDPolicy.isValid(messageID, maximumLength: 256) && (threadID.map { GmailMessageIDPolicy.isValid($0, maximumLength: 256) } ?? true) &&
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.utf8.count <= 16_000 &&
            !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) && ![10, 13, 9].contains($0.value) }) &&
            [receivedAt, metadataCheckedAt, createdAt, updatedAt].allSatisfy { $0.timeIntervalSince1970.isFinite && $0 >= .distantPast && $0 <= .distantFuture } && updatedAt >= createdAt
    }
}
