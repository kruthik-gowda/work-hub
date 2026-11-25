import Foundation
import CryptoKit

public enum SlackReadFeed: String, CaseIterable, Sendable { case publicChannels = "public_channels", privateDMs = "private_dms" }
public struct SlackReadQuery: Equatable, Sendable {
    public let feed: SlackReadFeed
    public let window: SlackAssistantWindow
    public let since: Date
    public let through: Date
    public let timeZoneIdentifier: String
    public init(feed: SlackReadFeed, window: SlackAssistantWindow, through: Date = .now, calendar: Calendar = .current) throws {
        timeZoneIdentifier = calendar.timeZone.identifier
        self.feed = feed; self.window = window; self.through = through; since = window.start(now: through, calendar: calendar)
        try SlackAssistantWindow.validate(since: since, through: through)
    }
}

/// Structured host projection, independent of text labels and model output.
public struct SlackContextMessage: Codable, Equatable, Sendable {
    public let teamID: String
    public let accountUserID: String
    public let channelID: String
    public let label: String
    public let timestamp: String
    public let root: String?
    public let excerpt: String
    public let directMessage: Bool
    public let reference: String
    public let authorID: String?
    public let isBot: Bool?
    public init(teamID: String, accountUserID: String, channelID: String, label: String, timestamp: String, root: String?, excerpt: String, directMessage: Bool, reference: String, authorID: String? = nil, isBot: Bool? = nil) {
        self.teamID = teamID; self.accountUserID = accountUserID; self.channelID = channelID; self.label = label
        self.timestamp = timestamp; self.root = root; self.excerpt = excerpt; self.directMessage = directMessage; self.reference = reference
        self.authorID = authorID; self.isBot = isBot
    }
    public var sourceURL: URL? {
        guard isValid else { return nil }
        var value = URLComponents(string: "https://app.slack.com/client/"+teamID+"/"+channelID)!
        value.queryItems = [.init(name:"message_ts", value:timestamp)]
        if let root { value.queryItems?.append(.init(name:"thread_ts",value:root)) }
        return value.url
    }
    public var isValid: Bool {
        func id(_ value: String) -> Bool { (1...64).contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) } }
        return id(teamID) && id(accountUserID) && id(channelID) && (authorID.map(id) ?? true) && (directMessage ? channelID.hasPrefix("D") : channelID.hasPrefix("C")) &&
            SlackThreadContext.isTimestamp(timestamp) && (root.map(SlackThreadContext.isTimestamp) ?? true) &&
            !label.isEmpty && label.utf8.count <= 480 && !label.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) &&
            !excerpt.isEmpty && excerpt.utf8.count <= 1600 && !excerpt.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) && ![10,9].contains($0.value) }) &&
            reference.range(of: directMessage ? #"^\[D(?:[1-9]|[12][0-9]|30)\]$"# : #"^\[S(?:[1-9]|[12][0-9]|30)\]$"#, options:.regularExpression) != nil
    }
}
public struct SlackReadResult: Sendable {
    public let query: SlackReadQuery
    public let scopeID: String
    public let context: SlackAssistantContext
    public let checkedAt: Date
    public init(query: SlackReadQuery, scopeID: String, context: SlackAssistantContext, checkedAt: Date = .now) throws {
        guard context.successfulHistoryPages > 0 else { throw WorkbenchReadError.noCompletedSlackRead }
        guard !scopeID.isEmpty, scopeID.utf8.count <= 1_000_000, context.text.utf8.count <= 8000, context.messages.count <= 30, context.references.count == context.messages.count,
              context.messages.count == context.records.count, Set(context.messages.map(\.reference)) == context.references,
              Set(context.records.map(\.reference)) == context.references,
              context.messages.allSatisfy({ $0.isValid && $0.directMessage == (query.feed == .privateDMs) && Double($0.timestamp).map { $0 >= query.since.timeIntervalSince1970 && $0 <= query.through.timeIntervalSince1970 } == true }),
              context.messages.allSatisfy({ message in context.links[message.reference] == message.sourceURL && context.records.first(where:{ $0.reference == message.reference })?.link == message.sourceURL }),
              checkedAt.timeIntervalSince1970.isFinite else { throw WorkbenchCommandError.targetChanged }
        self.query = query; self.scopeID = scopeID; self.context = context; self.checkedAt = checkedAt
    }
    public func isFresh(now: Date = .now) -> Bool { checkedAt <= now.addingTimeInterval(60) && now.timeIntervalSince(checkedAt) <= 900 }
}
public struct SlackReadSession: Sendable {
    public let id = UUID()
    public let result: SlackReadResult
    public init(result: SlackReadResult) { self.result = result }
    public func isCurrent(scopeID: String, window: SlackAssistantWindow, now: Date = .now) -> Bool { result.scopeID == scopeID && result.query.window == window && result.isFresh(now: now) && (window != .today || (result.query.timeZoneIdentifier == Calendar.current.timeZone.identifier && Calendar.current.isDate(result.query.through,inSameDayAs:now))) }
}
public struct SlackTaskCaptureSource: Codable, Equatable, Sendable {
    public let message: SlackContextMessage
    public let readScope: String
    public let lifetimeID: UUID
    public let checkedAt: Date
    public let selected: Bool
    public init(message: SlackContextMessage, readScope: String, lifetimeID: UUID, checkedAt: Date, selected: Bool, now: Date = .now) throws {
        self.message = message; self.readScope = readScope; self.lifetimeID = lifetimeID; self.checkedAt = checkedAt; self.selected = selected
        guard isUsable(now: now) else { throw WorkbenchCommandError.targetChanged }
    }
    public var id: String { "slack-capture:"+SHA256.hash(data:Data(taskSourceKey.utf8)).map { String(format:"%02x",$0) }.joined() }
    public var taskSourceKey: String { "slack:"+message.teamID+":"+message.accountUserID+":"+message.channelID+":"+message.timestamp }
    public var defaultTitle: String { String(("Follow up: "+(message.directMessage ? "DM " : "#")+message.label).prefix(120)) }
    public var defaultDetail: String { "Reviewed Slack excerpt (partial, not verified responsibility):\n"+message.excerpt }
    public func isUsable(now: Date = .now) -> Bool { message.isValid && !readScope.isEmpty && readScope.utf8.count <= 1_000_000 && checkedAt.timeIntervalSince1970.isFinite && checkedAt <= now.addingTimeInterval(60) && now.timeIntervalSince(checkedAt) <= 900 }
    public func existingTask(in tasks: [DailyTask]) -> DailyTask? { tasks.first { $0.sourceKey == taskSourceKey } }
    public func suggestion(title: String?, detail: String?, priority: DailyTaskPriority?) -> LocalTaskSuggestion {
        .init(title:title ?? defaultTitle, detail:detail ?? defaultDetail, sourceLabel:message.directMessage ? "Slack DM" : "Slack", sourceKey:taskSourceKey, evidenceURL:message.sourceURL, priority:priority ?? .normal, sourceFreshness:"Explicitly reviewed partial message sample; responsibility and urgency unverified", signalAt:Double(message.timestamp).map(Date.init(timeIntervalSince1970:)), explicitCategory:.task)
    }
}
