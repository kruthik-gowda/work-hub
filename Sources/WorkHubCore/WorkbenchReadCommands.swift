import Foundation
import CoreFoundation

/// An explicit user read, resolved by the host before any model runs. This is
/// deliberately separate from local writes and the model's action schema.
public enum WorkbenchReadCommand: Equatable, Sendable {
    case searchGmail(GmailSearchQuery)
    case readSlack(SlackReadQuery)

    public static func parse(_ raw: [String: Any], now: Date = .now) throws -> Self {
        if raw["type"] as? String == "read_selected_slack" {
            guard Set(raw.keys) == ["type","feed","window"], let feed = (raw["feed"] as? String).flatMap(SlackReadFeed.init(rawValue:)), let window = (raw["window"] as? String).flatMap(SlackAssistantWindow.init(rawValue:)) else { throw WorkbenchCommandError.invalid }
            return .readSlack(try .init(feed:feed,window:window,through:now))
        }
        guard Set(raw.keys) == ["type", "query", "days"], raw["type"] as? String == "search_gmail",
              let text = raw["query"] as? String, let days = raw["days"] as? NSNumber,
              CFGetTypeID(days) != CFBooleanGetTypeID(), days.doubleValue == Double(days.intValue), let window = GmailSearchWindow(rawValue: days.intValue) else { throw WorkbenchCommandError.invalid }
        return .searchGmail(try GmailSearchQuery(text: text, window: window, through: now))
    }
}

public enum WorkbenchReadResult: Sendable { case gmailSearch(GmailSearchResult), slackRead(SlackReadResult) }

public enum WorkbenchReadError: LocalizedError {
    case unavailable, fixture, noCompletedSlackRead
    public var errorDescription: String? {
        switch self {
        case .noCompletedSlackRead: "None of the selected Slack conversations could be read. This is unavailable, not a checked-empty sample. Check the selected source permissions/state and retry."
        case .unavailable: "This source read is unavailable here. No read was started; use Connections to check its read-only setup."
        case .fixture: "Synthetic fixture · provider reading is disabled. No account or source was accessed."
        }
    }
}

/// A host-authored result of a completed read, not a model claim of execution.
public struct WorkbenchReadReply: Sendable {
    public let reply: LocalWorkAssistantChat.Reply
    public let links: [String: URL]
    public let coverage: String
    public static func slackRead(_ result: SlackReadResult) -> Self {
        var usedBytes = 0
        let shown = result.context.records.prefix(5).filter { row in
            guard usedBytes+row.body.utf8.count <= 6000 else { return false }; usedBytes += row.body.utf8.count; return true
        }
        let rows = shown.map { $0.reference+" "+$0.body }.joined(separator:"\n")
        let kind = result.query.feed == .privateDMs ? "selected DMs" : "selected public channels"
        let next = shown.isEmpty ? "No selectable message was retained. Omitted history and relevant work remain unknown." : "All retained choices are in the picker. Choose one to review a local task, or name message S1/D1 from latest Slack read."
        let answer = "Slack read completed for "+kind+" · "+result.query.window.title+"\n"+result.query.since.formatted()+" – "+result.query.through.formatted()+"\n\(result.context.messages.count) bounded messages retained; showing \(shown.count) here. This is partial, not a full history or count of outstanding obligations.\n\n"+rows+"\n\n"+next+" Urgency and ownership are unverified. This exchange stays display-only; model questions still need separately selected Slack context. No task, message, read flag or provider state was changed."
        return .init(reply:.init(answer:answer,category:shown.isEmpty ? .uncertain : .FYI,citations:shown.map(\.reference),actions:[],formatWarning:false),links:Dictionary(uniqueKeysWithValues:shown.compactMap { row in row.link.map { (row.reference,$0) } }),coverage:result.context.coverage)
    }
    public static func gmailSearch(_ result: GmailSearchResult) -> Self {
        let shown = Array(result.records.prefix(5))
        let rows = shown.map { $0.reference+" "+$0.body }.joined(separator: "\n")
        let next = shown.isEmpty ? "No selectable header was retained. Change the query/window or refresh; this does not establish no relevant email." : "All retained choices are in the email picker. Refer to GE1 from the latest search, or choose an email, to prepare a reviewed local task."
        let answer = "Gmail search metadata read completed.\nQuery: \(result.query.text)\nWindow: \(result.query.since.formatted()) – \(result.query.through.formatted())\n\(result.matches.count) bounded headers retained; showing \(shown.count) here. This is not a mailbox total.\n\n"+rows+"\n\n"+next+" Header/text inclusion for model questions remains separate and off until you choose it. No email body, task, reply, read flag or provider state was changed."
        return .init(reply: .init(answer: answer, category: result.matches.isEmpty ? .uncertain : .importantEmail, citations: shown.map(\.reference), actions: [], formatWarning: false), links: Dictionary(uniqueKeysWithValues: shown.compactMap { record in record.link.map { (record.reference, $0) } }), coverage: result.coverage)
    }
}
