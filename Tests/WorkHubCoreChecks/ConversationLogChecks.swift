import Foundation
import WorkHubCore

private struct ConversationLogCheckError: Error { let message: String }
extension WorkHubCoreChecks {
    private static func logExpect(_ condition: Bool, _ message: String) throws { if !condition { throw ConversationLogCheckError(message: message) } }
    private static func logTurn(_ number: Int, answer: String = "Synthetic answer") -> LocalWorkAssistantChat.ConversationTurn {
        .init(question: "Synthetic question \(number)", answer: answer, category: .mergeRequestReview, citations: ["[Q1]"], citationLinks: ["[Q1]": URL(string: "https://gitlab.example/review#note_\(number)")!], answeredAt: Date(timeIntervalSince1970: Double(number)), coverageNotice: "Synthetic partial sample \(number)")
    }
    static func testConversationPerTurnLinks() throws {
        var log = LocalWorkAssistantChat.ConversationLog()
        try log.append(logTurn(1)); try log.append(logTurn(2))
        try logExpect(log.count == 2 && log[0].citations == ["[Q1]"] && log[1].citations == ["[Q1]"] && log[0].citationLinks["[Q1]"]?.fragment == "note_1" && log[1].citationLinks["[Q1]"]?.fragment == "note_2", "a repeated per-question reference must keep its own source URL on both answers")
        try logExpect(log[0].coverageNotice == "Synthetic partial sample 1" && log[1].answeredAt == Date(timeIntervalSince1970: 2), "historical coverage and answer time must belong to the answer, not the latest question")
    }
    static func testConversationLinkBounds() throws {
        let refs = (1...12).map { "[Q\($0)]" }
        let links = Dictionary(uniqueKeysWithValues: refs.map { ($0, URL(string: "https://gitlab.example/review#"+$0.dropFirst().dropLast())!) })
        let capped = LocalWorkAssistantChat.ConversationTurn(question: "Q", answer: "A", category: .mergeRequestReview, citations: refs, citationLinks: links)
        try logExpect(capped.citations.count == 10 && capped.citationLinks.count == 10 && capped.citations.last == "[Q10]" && capped.citationLinks["[Q11]"] == nil, "retention must keep at most ten cited links in answer order")
        let filtered = LocalWorkAssistantChat.ConversationTurn(question: "Q", answer: "A", category: .mergeRequestReview, citations: ["[Q1]", "[Q1]", "[Q2]", "[T1]", "[Z1]"], citationLinks: ["[Q1]": URL(string: "https://gitlab.example/review")!, "[Q2]": URL(string: "http://gitlab.example/unsafe")!, "[T1]": URL(fileURLWithPath: "/tmp/not-a-provider"), "[Q99]": URL(string: "https://gitlab.example/uncited")!])
        try logExpect(filtered.citations == ["[Q1]", "[Q2]", "[T1]"] && Set(filtered.citationLinks.keys) == ["[Q1]"], "duplicate/unknown references and non-HTTPS/uncited links must not gain a button")
        for url in [URL(string: "https://user:password@gitlab.example/review")!, URL(string: "https://gitlab.example/"+String(repeating: "a", count: 2048))!] {
            let rejected = LocalWorkAssistantChat.ConversationTurn(question: "Q", answer: "A", category: .mergeRequestReview, citations: ["[Q1]"], citationLinks: ["[Q1]": url])
            try logExpect(rejected.citationLinks.isEmpty, "credential-bearing or oversized URLs must not be retained for navigation")
        }
    }
    static func testConversationLongAnswerDisplay() throws {
        var log = LocalWorkAssistantChat.ConversationLog()
        let prior = logTurn(1), large = logTurn(2, answer: String(repeating: "Long synthetic answer. ", count: 250))
        try log.append(prior)
        let retained = try log.append(large)
        try logExpect(!retained && log.count == 2 && log[1] == large && log.modelTurns == [prior], "a valid answer over the model-history limit must remain fully visible with sources while earlier history remains bounded")
        try log.append(logTurn(3))
        try logExpect(log.count == 3 && log[1].citationLinks["[Q1]"]?.fragment == "note_2" && log.modelTurns == [prior, logTurn(3)], "a later question must not remove the large answer's own links or send it as unpreviewed history")
    }
    static func testConversationDisplayBudget() throws {
        var log = LocalWorkAssistantChat.ConversationLog()
        for i in 1...7 { try log.append(logTurn(i)) }
        try logExpect(log.count == 6 && log.first?.question == "Synthetic question 2" && log.last?.question == "Synthetic question 7" && log.flatMap { $0.citationLinks.values }.allSatisfy { $0.fragment != "note_1" }, "evicting an old display turn must evict its navigation metadata too")
        log.removeAll()
        for i in 1...6 { try log.append(logTurn(i, answer: String(repeating: "a", count: 7900))) }
        let bytes = log.reduce(0) { $0+$1.question.utf8.count+$1.answer.utf8.count }
        try logExpect(bytes <= LocalWorkAssistantChat.maximumDisplayedConversationBytes && log.last?.question == "Synthetic question 6" && log.count == 4 && log.modelTurns.isEmpty, "display-byte pruning must keep the newest valid answer without exceeding the separate model budget")
    }
    static func testConversationInvalidExchange() throws {
        var log = LocalWorkAssistantChat.ConversationLog(); try log.append(logTurn(1)); let before = log
        for question in [" ", String(repeating: "q", count: 2001)] {
            do { try log.append(.init(question: question, answer: "Valid", category: .general)); throw ConversationLogCheckError(message: "invalid question changed display") } catch LocalWorkAssistantChat.ChatError.invalidInput {}
            try logExpect(log == before, "invalid display input must leave prior answers and sources intact")
        }
        for answer in [" ", String(repeating: "a", count: 8001), String(repeating: "🛠️", count: 1200)] {
            do { try log.append(.init(question: "Q", answer: answer, category: .general)); throw ConversationLogCheckError(message: "invalid answer changed display") } catch LocalWorkAssistantChat.ChatError.invalidResponse {}
            try logExpect(log == before, "oversized UTF-8/blank output must not erase earlier work")
        }
    }
    static func testConversationMetadataBounds() throws {
        let invalid = LocalWorkAssistantChat.ConversationTurn(question: "Q", answer: "A", category: .uncertain, answeredAt: Date(timeIntervalSince1970: .infinity), coverageNotice: String(repeating: "x", count: 1001))
        try logExpect(invalid.answeredAt == nil && invalid.coverageNotice?.contains("unavailable") == true, "invalid time/overlong coverage cannot become trusted historical state")
        let controlled = LocalWorkAssistantChat.ConversationTurn(question: "Q", answer: "A", category: .uncertain, coverageNotice: "bad\u{0001}coverage")
        try logExpect(controlled.coverageNotice?.contains("unavailable") == true, "control characters cannot be retained as misleading UI coverage")
    }
    static func testConversationHostMetadataNotModelHistory() throws {
        var log = LocalWorkAssistantChat.ConversationLog()
        try log.append(logTurn(1))
        let transcript = try LocalWorkAssistantChat.conversationTranscript(log.modelTurns)
        let prompt = try LocalWorkAssistantChat.prompt(question: "Explain a general concept", context: "", priorTurns: log.modelTurns)
        let compact = try LocalWorkAssistantChat.compactPrompt(question: "Explain a general concept", context: "", priorTurns: log.modelTurns)
        for text in [transcript, prompt, compact] {
            try logExpect(text.contains("Synthetic question 1") && text.contains("Synthetic answer") && !text.contains("gitlab.example") && !text.contains("note_1") && !text.contains("Synthetic partial sample") && !text.contains("[Q1]"), "host-only URLs/citations/time/coverage must not enter the model as prior evidence")
        }
    }
    static func testConversationClearAllViews() throws {
        var log = LocalWorkAssistantChat.ConversationLog(); try log.append(logTurn(1)); try log.append(logTurn(2, answer: String(repeating: "x", count: 5000)))
        log.removeAll(keepingCapacity: false)
        try logExpect(log.isEmpty && log.modelTurns.isEmpty && log.flatMap(\.citations).isEmpty && log.flatMap { $0.citationLinks.values }.isEmpty, "Clear must remove display, follow-up history and source navigation together")
        try log.append(logTurn(3))
        try logExpect(log.count == 1 && log.modelTurns == [logTurn(3)], "new chat must begin from one fresh answer after Clear")
    }
    static func testConversationHistoricalReferenceCleanup() throws {
        var log = LocalWorkAssistantChat.ConversationLog()
        let turn = LocalWorkAssistantChat.ConversationTurn(question: "Earlier source question", answer: "Earlier note [Q1], mail [G1] and Slack [S2]; a literal standard [RFC7231] is unrelated.", category: .FYI, citations: ["[Q1]"], citationLinks: ["[Q1]": URL(string: "https://gitlab.example/earlier")!])
        try log.append(turn)
        let history = try LocalWorkAssistantChat.conversationTranscript(log.modelTurns)
        try logExpect(log[0].answer.contains("[Q1]") && log[0].citationLinks["[Q1]"] != nil && !history.contains("[Q1]") && !history.contains("[G1]") && !history.contains("[S2]") && history.contains("[RFC7231]"), "historical citation tokens must be removed from model text without corrupting visible original evidence or ordinary brackets")
    }
}
