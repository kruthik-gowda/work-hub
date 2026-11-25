import Foundation

/// Direct local commands are resolved from current app-owned identities. The
/// language model never gets authority to guess a target or execute a tool.
public enum WorkbenchChatRouter {
    public enum Result: Sendable { case notHandled, clarification(String), command(WorkbenchCommand), read(WorkbenchReadCommand) }
    private static func requestText(_ question: String) -> String {
        var request = question.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip only outer conversational framing, never words in a target,
        // quoted title or description. Candidate detection uses the same path.
        for _ in 0..<3 {
            let next = request.replacingOccurrences(of: #"^(?i)(?:(?:hey|hi|hello)[,!:]?\s+|(?:can|could|would) you (?:please )?|please |help me |i want you to |i(?:'|’)d like you to )"#, with: "", options: .regularExpression)
            if next == request { break }
            request = next
        }
        return request
    }
    public static func isCandidateCommand(_ question: String) -> Bool {
        guard !question.isEmpty, question.utf8.count <= 2000 else { return false }
        let request = requestText(question)
        let first = request.split(whereSeparator: \.isWhitespace).first?.lowercased() ?? ""
        return ["create", "add", "put", "make", "rename", "update", "change", "archive", "unarchive", "link", "unlink", "focus", "resume", "save", "mark", "set", "clear", "stop", "start", "complete", "finish", "reopen", "dismiss", "delete", "remove", "reschedule", "schedule", "move", "open", "show", "review", "refresh", "accept", "defer", "snooze", "enable", "disable", "turn", "search", "find", "track", "read"].contains(first)
    }
    /// Resolve source reads before local-store decoding. No model-produced
    /// command, credential, URL or unbounded window is accepted here.
    public static func readRequest(question: String, now: Date = .now) -> Result? {
        guard !question.isEmpty, question.utf8.count <= 2000 else { return nil }
        let request = requestText(question)
        func fields(_ pattern: String, in value: String) -> [String]? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]), let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { return nil }
            return (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: value).map { String(value[$0]) } ?? "" }
        }
        if let slack = fields(#"^read (?:my )?(?:selected )?slack (channels|public channels|dms|private dms)(?: (today|in the last 24 hours|in the last 7 days))?$"#, in: request) {
            let feed: SlackReadFeed = slack[0].lowercased().contains("dm") ? .privateDMs : .publicChannels
            let window: SlackAssistantWindow = slack[1].lowercased().contains("24") ? .last24Hours : (slack[1].lowercased().contains("7") ? .last7Days : .today)
            do { return .read(.readSlack(try .init(feed:feed,window:window,through:now))) } catch { return .clarification(error.localizedDescription) }
        }
        if request.range(of:#"^read (?:my )?(?:(?:selected|all) )?slack(?: |$)"#,options:[.regularExpression,.caseInsensitive]) != nil {
            return .clarification("Choose selected public channels or separately configured selected DMs, and Today, last 24 hours or last 7 days. Try Read selected Slack channels today. No Slack read was started.")
        }
        guard let queryFields = fields(#"^(?:search|find)(?: my)? gmail(?: emails)? (?:for|matching) (.+)$"#, in: request) ?? fields(#"^find emails (?:in|from) gmail (?:for|matching) (.+)$"#, in: request) else {
            if request.range(of: #"^(?:search|find)(?: my)? gmail(?: emails)?(?: (?:for|matching))?$"#, options: [.regularExpression, .caseInsensitive]) != nil { return .clarification("What Gmail query should I use? Try Search Gmail for rollout in the last 7 days. Search needs the separate read-only Email Q&A grant.") }
            return nil
        }
        var text = queryFields[0], window = GmailSearchWindow.week
        if let range = fields(#"^(.+?)\s+(?:in|over|from|during)\s+(?:the\s+)?(?:last|past)\s+([0-9]+)\s+(hours?|days?)$"#, in: text) {
            let amount = Int(range[1]), hours = range[2].lowercased().hasPrefix("hour")
            guard let amount, let value = hours ? (amount == 24 ? GmailSearchWindow.day : nil) : GmailSearchWindow(rawValue: amount) else { return .clarification("Choose the last 24 hours, 7 days or 30 days. No Gmail search was started.") }
            text = range[0]; window = value
        }
        do { return .read(try WorkbenchReadCommand.parse(["type": "search_gmail", "query": text, "days": window.rawValue], now: now)) }
        catch { return .clarification(error.localizedDescription) }
    }
    /// Recovery navigation cannot depend on successfully decoding the files it
    /// is intended to repair. No write or arbitrary path is accepted here.
    public static func recoveryNavigation(question: String) -> WorkbenchCommand? {
        let empty = WorkbenchSnapshot(tasks: [], organization: .init(), workflow: .init(), items: [])
        if case .command(let command) = route(question: question, snapshot: empty), command.kind == .openRecovery { return command }
        return nil
    }
    public static func route(question: String, snapshot: WorkbenchSnapshot, now: Date = .now, lastTargetID: String? = nil, lastProjectID: UUID? = nil) -> Result {
        guard !question.isEmpty, question.utf8.count <= 2000 else { return .notHandled }
        if let read = readRequest(question: question, now: now) { return read }
        let request = requestText(question)
        func captures(_ pattern: String) -> [String]? {
            guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]), let match = expression.firstMatch(in: request, range: NSRange(request.startIndex..., in: request)) else { return nil }
            return (1..<match.numberOfRanges).map { index in Range(match.range(at: index), in: request).map { String(request[$0]).trimmingCharacters(in: .whitespacesAndNewlines) } ?? "" }
        }
        func clean(_ value: String) -> String { value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'“”‘’"))) }
        func normalized(_ value: String) -> String { clean(value).split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }
        func project(_ name: String) throws -> WorkProject {
            if ["it", "that project", "this project"].contains(normalized(name)), let id = lastProjectID, let current = snapshot.organization.projects.first(where: { $0.id == id }) { return current }
            let matches = snapshot.organization.projects.filter { normalized($0.name) == normalized(name) }
            guard matches.count == 1 else { throw Clarification(message: matches.isEmpty ? "I can’t find a project named “\(clean(name))”. Create it first, or use an existing project's exact name." : "More than one project has that name. Choose it in Projects or give the projects unique names first.") }
            return matches[0]
        }
        func item(_ name: String, kinds: Set<WorkbenchItem.Kind>? = nil) throws -> WorkbenchItem {
            let needle = normalized(name)
            let referent = ["it", "that", "this", "that task", "this task", "that review", "those notes"].contains(needle) ? lastTargetID : (["my focus", "current focus"].contains(needle) ? snapshot.organization.focus?.itemID : nil)
            if let referent, let current = snapshot.items.first(where: { $0.id == referent && (kinds == nil || kinds?.contains($0.kind) == true) }) { return current }
            let matches = snapshot.items.filter { (kinds == nil || kinds?.contains($0.kind) == true) && (normalized($0.title) == needle || $0.id == clean(name)) }
            guard matches.count == 1 else { throw Clarification(message: matches.isEmpty ? "I can’t identify a current item named “\(clean(name))”. Include its exact title and turn on Local work in this chat." : "Several items have that title. Open the item in Today, Inbox, Reviews or Saved notes, then give it a distinct title or use its current focus.") }
            return matches[0]
        }
        func suggestion(_ name: String) throws -> TaskSuggestionEvidence {
            let matches = snapshot.suggestions.filter { normalized($0.suggestion.title) == normalized(name) || $0.id == clean(name) }
            guard matches.count == 1 else { throw Clarification(message: "Choose one current suggestion by its exact title. Open Review suggestions to inspect its source and coverage first.") }
            return matches[0]
        }
        func date(_ value: String) throws -> Date {
            let value = normalized(value)
            if value == "today" { return Calendar.current.startOfDay(for: now) }
            if value == "tomorrow", let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) { return tomorrow }
            let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.calendar = Calendar(identifier: .gregorian); format.timeZone = .current; format.dateFormat = "yyyy-MM-dd"; format.isLenient = false
            guard let parsed = format.date(from: value), format.string(from: parsed) == value else { throw Clarification(message: "Which date? Use today, tomorrow or YYYY-MM-DD so I don’t invent a deadline.") }
            return parsed
        }
        func make(_ kind: WorkbenchCommand.Kind, _ fields: [String: Any] = [:]) throws -> Result {
            var raw = fields; raw["type"] = kind.rawValue
            return .command(try WorkbenchCommand.parse(raw, snapshot: snapshot, now: now))
        }
        do {
            func emailSource(_ name: String) throws -> GmailTaskCaptureSource {
                let name = normalized(name), candidates = snapshot.emailSources.filter { $0.isUsable(now: now) }
                let matches: [GmailTaskCaptureSource]
                if ["selected email", "this email"].contains(name) { matches = candidates.filter(\.selected) }
                else if let fields = capturesForValue(#"^(?:email )?(?:ge)?([1-9][0-9]?) from (?:the )?latest search$"#, value: name) {
                    matches = candidates.filter { $0.searchReference?.lowercased() == "ge"+fields[0] }
                } else if let fields = capturesForValue(#"^email (?:titled|with subject) (.+)$"#, value: name) { matches = candidates.filter { normalized($0.subject) == normalized(fields[0]) } }
                else { throw Clarification(message: "Choose a fresh selected email, or name GE1 from the latest search. Historical chat references do not choose a current email.") }
                guard matches.count == 1 else { throw Clarification(message: matches.isEmpty ? "Choose a fresh email in Assistant, or run Search Gmail first. Use selected email or email GE1 from latest search." : "Several emails match. Select one in the email picker before capturing a task.") }
                return matches[0]
            }
            func capturesForValue(_ pattern: String, value: String) -> [String]? {
                guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]), let match = expression.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { return nil }
                return (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: value).map { String(value[$0]) } ?? "" }
            }
            func slackSource(_ name: String) throws -> SlackTaskCaptureSource {
                let name = normalized(name), candidates = snapshot.slackSources.filter { $0.isUsable(now:now) }
                let matches: [SlackTaskCaptureSource]
                if ["selected slack message","this slack message"].contains(name) { matches = candidates.filter(\.selected) }
                else if let fields = capturesForValue(#"^(?:slack )?message ([sd][1-9][0-9]?) from (?:the )?latest slack read$"#,value:name) { matches = candidates.filter { $0.message.reference.lowercased() == "["+fields[0]+"]" } }
                else { throw Clarification(message:"Choose a fresh selected Slack message, or name message S1/D1 from latest Slack read. Old chat labels do not select current messages.") }
                guard matches.count == 1 else { throw Clarification(message:"Read selected Slack channels or DMs, then choose one fresh message before capturing work.") }; return matches[0]
            }
            if let fields = captures(#"^(?:create|add|make)(?: a| a new| new)? task from ((?:selected|this) slack message|(?:slack )?message .+?)(?: called (.+?))?(?: in project (.+?))?(?: for (today|tomorrow|[0-9]{4}-[0-9]{2}-[0-9]{2}))?(?: with priority (routine|normal|high|urgent))?$"#) {
                var raw:[String:Any] = ["target_id":try slackSource(fields[0]).id,"date":try date(fields[3].isEmpty ? "today" : fields[3]).timeIntervalSince1970]
                if !fields[1].isEmpty { raw["title"] = clean(fields[1]) }; if !fields[2].isEmpty { raw["project_id"] = try project(fields[2]).id.uuidString }; if !fields[4].isEmpty { raw["priority"] = normalized(fields[4]) }
                return try make(.captureSlackTask,raw)
            }
            if let fields = captures(#"^(?:add|track) ((?:selected|this) slack message|(?:slack )?message [SD][1-9][0-9]? from (?:the )?latest slack read) to today$"#) {
                return try make(.captureSlackTask,["target_id":try slackSource(fields[0]).id,"date":try date("today").timeIntervalSince1970])
            }
            if let fields = captures(#"^save email draft for ((?:selected|this) email|email .+?) to ([\s\S]+)$"#) {
                return try make(.saveEmailDraft, ["target_id": try emailSource(fields[0]).id, "text": fields[1]])
            }
            func savedEmailDraft(_ name: String) throws -> String {
                let name = normalized(name)
                let matches = snapshot.organization.contexts.filter { id, context in context.emailReplyDraft.map { normalized($0.subject) == name || id == clean(name) } ?? false }
                guard matches.count == 1, let id = matches.first?.key else { throw Clarification(message: "Name one saved email draft by its exact unique subject, or open Inbox → Drafts. Draft text is local and never sent.") }
                return id
            }
            if let fields = captures(#"^update email draft (.+?) to ([\s\S]+)$"#) { return try make(.updateEmailDraft, ["target_id": try savedEmailDraft(fields[0]), "text": fields[1]]) }
            if let fields = captures(#"^(?:delete|remove|clear) email draft (.+)$"#) { return try make(.deleteEmailDraft, ["target_id": try savedEmailDraft(fields[0])]) }
            if ["show email drafts", "open email drafts"].contains(normalized(request)) { return try make(.openPage, ["state":"email_drafts"]) }
            if let fields = captures(#"^(?:create|add|make)(?: a| a new| new)? task from ((?:selected|this) email|email .+?)(?: called (.+?))?(?: in project (.+?))?(?: for (today|tomorrow|[0-9]{4}-[0-9]{2}-[0-9]{2}))?(?: with priority (routine|normal|high|urgent))?$"#) {
                var raw: [String: Any] = ["target_id": try emailSource(fields[0]).id, "date": try date(fields[3].isEmpty ? "today" : fields[3]).timeIntervalSince1970]
                if !fields[1].isEmpty { raw["title"] = clean(fields[1]) }
                if !fields[2].isEmpty { raw["project_id"] = try project(fields[2]).id.uuidString }
                if !fields[4].isEmpty { raw["priority"] = normalized(fields[4]) }
                return try make(.captureEmailTask, raw)
            }
            if let fields = captures(#"^(?:add|track) ((?:selected|this) email|email (?:GE)?[1-9][0-9]? from (?:the )?latest search) to (?:today|my to-do list)(?: in project (.+?))?(?: with priority (routine|normal|high|urgent))?$"#) {
                var raw: [String: Any] = ["target_id": try emailSource(fields[0]).id, "date": try date("today").timeIntervalSince1970]
                if !fields[1].isEmpty { raw["project_id"] = try project(fields[1]).id.uuidString }
                if !fields[2].isEmpty { raw["priority"] = normalized(fields[2]) }
                return try make(.captureEmailTask, raw)
            }
            func editPlan(_ target: WorkbenchItem, _ mutation: (inout WorkItemPlan) throws -> Void) throws -> Result {
                var plan = snapshot.organization.contexts[target.id]?.plan ?? .init()
                try mutation(&plan)
                return try make(.workPlan, ["target_id": target.id, "plan": plan.commandObject()])
            }
            func stepIndex(_ name: String, in plan: WorkItemPlan) throws -> Int {
                let matches = plan.steps.indices.filter { normalized(plan.steps[$0].title) == normalized(name) }
                guard matches.count == 1 else { throw Clarification(message: "Name one exact work step. If titles repeat, rename one in Context & steps first.") }
                return matches[0]
            }
            if let fields = captures(#"^add step (.+?) to (.+)$"#) {
                return try editPlan(item(fields[1])) { $0.steps.append(.init(title: clean(fields[0]))) }
            }
            if let fields = captures(#"^(complete|reopen|remove) step (.+?) for (.+)$"#) {
                return try editPlan(item(fields[2])) { plan in
                    let index = try stepIndex(fields[1], in: plan)
                    if normalized(fields[0]) == "remove" { plan.steps.remove(at: index) }
                    else { plan.steps[index].completedAt = normalized(fields[0]) == "complete" ? now : nil }
                }
            }
            if let fields = captures(#"^rename step (.+?) for (.+?) to (.+)$"#) {
                return try editPlan(item(fields[1])) { plan in plan.steps[try stepIndex(fields[0], in: plan)].title = clean(fields[2]) }
            }
            if let fields = captures(#"^move step (.+?) for (.+?) (up|down|to top|to bottom)$"#) {
                return try editPlan(item(fields[1])) { plan in
                    let index = try stepIndex(fields[0], in: plan)
                    let direction = normalized(fields[2])
                    let destination = direction == "up" ? max(0, index-1) : direction == "down" ? min(plan.steps.count-1, index+1) : direction == "to top" ? 0 : plan.steps.count-1
                    let value = plan.steps.remove(at: index); plan.steps.insert(value, at: destination)
                }
            }
            if let fields = captures(#"^make task (.+?) depend on task (.+)$"#) {
                let target = try item(fields[0], kinds: [.task]), dependency = try item(fields[1], kinds: [.task])
                guard let id = UUID(uuidString: String(dependency.id.dropFirst(5))) else { throw WorkbenchCommandError.invalid }
                return try editPlan(target) { if !$0.dependsOn.contains(id) { $0.dependsOn.append(id) } }
            }
            if let fields = captures(#"^clear dependencies for (.+)$"#) {
                return try editPlan(item(fields[0])) { $0.dependsOn = [] }
            }
            if let fields = captures(#"^clear (steps|plan) for (.+)$"#) {
                return try editPlan(item(fields[1])) { plan in plan.steps = []; if normalized(fields[0]) == "plan" { plan.dependsOn = [] } }
            }
            if let fields = captures(#"^remove dependency task (.+?) from (.+)$"#) {
                let dependency = try item(fields[0], kinds: [.task])
                guard let id = UUID(uuidString: String(dependency.id.dropFirst(5))) else { throw WorkbenchCommandError.invalid }
                return try editPlan(item(fields[1])) { $0.dependsOn.removeAll { $0 == id } }
            }
            let direct: [String: WorkbenchCommand.Kind] = [
                "open backups": .openRecovery, "show backups": .openRecovery, "open local backups": .openRecovery, "show local backups": .openRecovery, "open recovery": .openRecovery,
                "open projects": .openProjects, "show projects": .openProjects,
                "show suggestions": .openSuggestions, "review suggestions": .openSuggestions,
                "open meeting notes": .openMeetingCapture, "show meeting notes": .openMeetingCapture,
                "show saved notes": .openSavedNotes, "open saved notes": .openSavedNotes,
                "list meeting notes": .openSavedNotes, "list saved notes": .openSavedNotes,
                "show saved meeting notes": .openSavedNotes, "open saved meeting notes": .openSavedNotes,
                "show daily update": .openDailyUpdate, "draft my daily update": .openDailyUpdate,
                "show follow up alerts": .openFollowUpSettings, "open follow-up alerts": .openFollowUpSettings,
                "refresh sources": .refreshSources, "refresh my sources": .refreshSources,
                "clear current focus": .clearFocus, "clear my focus": .clearFocus
            ]
            if let kind = direct[normalized(request)] { return try make(kind) }
            if let fields = captures(#"^(?:open|show) (today|calendar|inbox|reviews|on-call|on call|ai usage|codex usage|claude usage|claude code usage|pi usage|openrouter usage|usage|connections|settings|workstation)$"#) {
                let pages = ["today": "today", "calendar": "calendar", "inbox": "inbox", "reviews": "reviews", "on-call": "on_call", "on call": "on_call", "ai usage": "ai_usage", "codex usage": "codex_usage", "claude usage": "claude_usage", "claude code usage": "claude_usage", "pi usage": "pi_usage", "openrouter usage": "openrouter_usage", "usage": "ai_usage", "connections": "connections", "settings": "connections", "workstation": "workstation"]
                return try make(.openPage, ["state": pages[normalized(fields[0])]!])
            }
            if let fields = captures(#"^(enable|disable|turn on|turn off) (source|urgent source|follow-up|follow up) (alerts|notifications)$"#) {
                return try make(fields[1].lowercased().contains("source") ? .sourceAlerts : .followUpAlerts, ["completed": ["enable", "turn on"].contains(normalized(fields[0]))])
            }
            if let fields = captures(#"^set quiet hours (?:from )?([0-9]{1,2}:[0-9]{2}) to ([0-9]{1,2}:[0-9]{2})$"#) {
                func minute(_ value: String) throws -> Int { let parts = value.split(separator: ":").compactMap { Int($0) }; guard parts.count == 2, (0..<24).contains(parts[0]), [0, 30].contains(parts[1]) else { throw Clarification(message: "Use local times at half-hour intervals, such as 22:00 to 08:00.") }; return parts[0]*60+parts[1] }
                return try make(.quietHours, ["quiet_start": try minute(fields[0]), "quiet_end": try minute(fields[1])])
            }
            if let fields = captures(#"^snooze follow-up for (.+?) (?:for )?(?:one|1) hour$"#) { return try make(.snoozeFollowUp, ["target_id": try item(fields[0]).id]) }
            if let fields = captures(#"^(?:add|put) (?:a (?:task|to-do|todo) (?:to )?|task )?(.+?) (?:to|on) (?:my )?(?:to-do list|todo list|task list)(?: in project (.+?))?(?: for (today|tomorrow|[0-9]{4}-[0-9]{2}-[0-9]{2}))?$"#) {
                var raw: [String: Any] = ["title": clean(fields[0])]
                if !fields[1].isEmpty { raw["project_id"] = try project(fields[1]).id.uuidString }
                if !fields[2].isEmpty { raw["date"] = try date(fields[2]).timeIntervalSince1970 }
                return try make(.createTask, raw)
            }
            if let fields = captures(#"^(?:add|put) (?:a (?:task|to-do|todo) (?:to )?|task )?(.+?) (?:to|on) (?:my )?today(?: list)?$"#), !normalized(fields[0]).hasPrefix("suggestion ") {
                return try make(.createTask, ["title": clean(fields[0]), "date": try date("today").timeIntervalSince1970])
            }
            if let fields = captures(#"^(?:add|accept) suggestion (.+?) (?:to|in) today$"#) { return try make(.addSuggestion, ["target_id": try suggestion(fields[0]).id]) }
            if let fields = captures(#"^(dismiss|defer|snooze) suggestion (.+)$"#) { return try make(normalized(fields[0]) == "dismiss" ? .dismissSuggestion : .snoozeSuggestion, ["target_id": try suggestion(fields[1]).id]) }
            if let fields = captures(#"^(?:create|add|make)(?: a| a new| new)? project(?: called| named)? (.+?)(?: with outcome (.+))?$"#) {
                var raw: [String: Any] = ["title": clean(fields[0])]
                if !fields[1].isEmpty { raw["text"] = fields[1] }
                return try make(.createProject, raw)
            }
            if let fields = captures(#"^(?:rename|change the name of) project (.+?) to (.+)$"#) { return try make(.updateProject, ["target_id": try project(fields[0]).id.uuidString, "title": clean(fields[1])]) }
            if let fields = captures(#"^(?:set|update|change) project (.+?) (outcome|keywords|color) to (.+)$"#) {
                var raw: [String: Any] = ["target_id": try project(fields[0]).id.uuidString]
                switch normalized(fields[1]) {
                case "keywords": raw["keywords"] = fields[2].split(separator: ",").map { clean(String($0)) }
                case "color": raw["color"] = normalized(fields[2])
                default: raw["text"] = fields[2]
                }
                return try make(.updateProject, raw)
            }
            if let fields = captures(#"^(archive|unarchive) project (.+)$"#) { return try make(.archiveProject, ["target_id": try project(fields[1]).id.uuidString, "archived": normalized(fields[0]) == "archive"]) }
            if let fields = captures(#"^(?:link|move) (?:task |review |update |meeting |notes )?(.+?) to project (.+)$"#) { return try make(.linkProject, ["target_id": try item(fields[0]).id, "project_id": try project(fields[1]).id.uuidString]) }
            if let fields = captures(#"^unlink (?:task |review |update |meeting |notes )?(.+?) from (?:its |the )?project$"#) { return try make(.linkProject, ["target_id": try item(fields[0]).id, "project_id": NSNull()]) }
            if let fields = captures(#"^(?:focus on|make current focus|resume) (.+)$"#) { return try make(.focusItem, ["target_id": try item(fields[0]).id]) }
            if let fields = captures(#"^start working on (.+)$"#) { return try make(.focusItem, ["target_id": try item(fields[0]).id]) }
            if let fields = captures(#"^make (.+?) my (?:current )?focus$"#) { return try make(.focusItem, ["target_id": try item(fields[0]).id]) }
            if let fields = captures(#"^(?:save|set) resume note for (.+?) to (.+)$"#) { return try make(.resumeNote, ["target_id": try item(fields[0]).id, "text": fields[1]]) }
            if let fields = captures(#"^(?:mark|set) (.+?) waiting for (.+?) (?:until|follow up on) (today|tomorrow|[0-9]{4}-[0-9]{2}-[0-9]{2})$"#) { return try make(.setWaiting, ["target_id": try item(fields[0]).id, "text": fields[1], "date": try date(fields[2]).timeIntervalSince1970]) }
            if let fields = captures(#"^(?:clear waiting for|stop waiting on) (.+)$"#) { return try make(.clearWaiting, ["target_id": try item(fields[0]).id]) }
            if let fields = captures(#"^mark (.+?) (?:as )?(to reply|waiting for reply|replied locally|not tracked)$"#) {
                let states = ["to reply": "needsReply", "waiting for reply": "waiting", "replied locally": "done", "not tracked": "none"]
                return try make(.setReply, ["target_id": try item(fields[0], kinds: [.update, .review]).id, "state": states[normalized(fields[1])]!])
            }
            if let fields = captures(#"^(?:set|change|mark) review (.+?) (?:state to|as) (ready|in progress|reviewing|waiting|needs attention|done locally)(?: because (.+))?$"#), let state = LocalReviewState.resolve(fields[1]) {
                var raw: [String: Any] = ["target_id": try item(fields[0], kinds: [.review]).id, "state": state.rawValue]
                if !fields[2].isEmpty { raw["text"] = fields[2] }
                return try make(.reviewState, raw)
            }
            if let fields = captures(#"^(complete|reopen) review step (.+?) for (.+)$"#) {
                guard let index = ReviewProgress.steps.firstIndex(where: { normalized($0) == normalized(fields[1]) }) else { throw Clarification(message: "Use a review step from Reviews: "+ReviewProgress.steps.joined(separator: ", ")+".") }
                return try make(.reviewStep, ["target_id": try item(fields[2], kinds: [.review]).id, "step": index, "completed": normalized(fields[0]) == "complete"])
            }
            if let fields = captures(#"^save review draft for (.+?) to (.+)$"#) { return try make(.reviewDraft, ["target_id": try item(fields[0], kinds: [.review]).id, "text": fields[1]]) }
            if let fields = captures(#"^(?:set|change) (?:task )?(.+?) priority to (routine|normal|high|urgent)$"#) {
                let target = try item(fields[0])
                return try make(target.kind == .task ? .updateTask : .setSourcePriority, ["target_id": target.id, "priority": normalized(fields[1])])
            }
            if let fields = captures(#"^(?:make|mark) (?:task )?(.+?) (?:as )?(routine|normal|high|urgent)(?: priority)?$"#) {
                let target = try item(fields[0])
                return try make(target.kind == .task ? .updateTask : .setSourcePriority, ["target_id": target.id, "priority": normalized(fields[1])])
            }
            if let fields = captures(#"^(?:rename|update|change) task (.+?) (title|details|description|category) to (.+)$"#) {
                let field = normalized(fields[1]), key = field == "title" ? "title" : (field == "category" ? "category" : "text")
                return try make(.updateTask, ["target_id": try item(fields[0], kinds: [.task]).id, key: clean(fields[2])])
            }
            if let fields = captures(#"^(?:reschedule|schedule|move) task (.+?) (?:to|for) (today|tomorrow|[0-9]{4}-[0-9]{2}-[0-9]{2})$"#) { return try make(.rescheduleTask, ["target_id": try item(fields[0], kinds: [.task]).id, "date": try date(fields[1]).timeIntervalSince1970]) }
            if let fields = captures(#"^(?:move|reschedule|defer) (.+?) (?:to|for) (today|tomorrow|[0-9]{4}-[0-9]{2}-[0-9]{2})$"#) { return try make(.rescheduleTask, ["target_id": try item(fields[0], kinds: [.task]).id, "date": try date(fields[1]).timeIntervalSince1970]) }
            if let fields = captures(#"^mark (?:task )?(.+?) (?:as )?(done|complete|completed)$"#) { return try make(.completeTask, ["target_id": try item(fields[0], kinds: [.task]).id]) }
            if let fields = captures(#"^finish task (.+)$"#) { return try make(.completeTask, ["target_id": try item(fields[0], kinds: [.task]).id]) }
            if let fields = captures(#"^(complete|reopen|dismiss) task (.+)$"#) {
                let kind: WorkbenchCommand.Kind = normalized(fields[0]) == "complete" ? .completeTask : (normalized(fields[0]) == "reopen" ? .reopenTask : .dismissTask)
                return try make(kind, ["target_id": try item(fields[1], kinds: [.task]).id])
            }
            if let fields = captures(#"^(?:create|add|make)(?: a| a new| new)? task (.+?)(?: in project (.+?))?(?: for (today|tomorrow|[0-9]{4}-[0-9]{2}-[0-9]{2}))?(?: with priority (routine|normal|high|urgent))?$"#) {
                var raw: [String: Any] = ["title": clean(fields[0]).replacingOccurrences(of: #"^(?i)to "#, with: "", options: .regularExpression)]
                if !fields[1].isEmpty { raw["project_id"] = try project(fields[1]).id.uuidString }
                if !fields[2].isEmpty { raw["date"] = try date(fields[2]).timeIntervalSince1970 }
                if !fields[3].isEmpty { raw["priority"] = normalized(fields[3]) }
                return try make(.createTask, raw)
            }
            if let fields = captures(#"^(?:update|change) (?:meeting )?notes (.+?) (title|summary) to (.+)$"#) { return try make(.updateNotes, ["target_id": try item(fields[0], kinds: [.note]).id, normalized(fields[1]) == "title" ? "title" : "text": fields[2]]) }
            if let fields = captures(#"^(?:open|show) (?:task|review|update|meeting|notes) (.+)$"#) { return try make(.openItem, ["target_id": try item(fields[0]).id]) }
            if let fields = captures(#"^open (.+)$"#), let target = try? item(fields[0]) { return try make(.openItem, ["target_id": target.id]) }
            // Recognize incomplete writes explicitly instead of having a model
            // guess a person, date, priority, target or project.
            if captures(#"^(?:create|add|put|make|rename|update|archive|unarchive|link|unlink|reschedule|schedule|move|complete|finish|reopen|dismiss|set|mark|save|clear|focus|start) .*(?:project|task|to-do|todo|waiting|review|notes|priority|focus).*$"#) != nil {
                return .clarification("I need the exact item and change. For example: Create project Payments; Create task Review rollout in project Payments for tomorrow; Set task Review rollout priority to high; Mark Review rollout waiting for QA until tomorrow. Every write is previewed before approval.")
            }
            return .notHandled
        } catch let issue as Clarification { return .clarification(issue.message) }
        catch { return .clarification(error.localizedDescription) }
    }
    private struct Clarification: Error { let message: String }
}
