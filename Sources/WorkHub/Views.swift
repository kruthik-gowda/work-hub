import AppKit
import WorkHubCore

/// The scroll viewport owns chat width. Long Slack URLs must grow a message
/// vertically instead of contributing an unbounded intrinsic window width.
private final class AssistantMessageLabel: NSTextField {
    override var intrinsicContentSize: NSSize {
        let width = max(100, bounds.width > 0 ? bounds.width : 600)
        let height = cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height ?? super.intrinsicContentSize.height
        return NSSize(width: NSView.noIntrinsicMetric, height: ceil(height))
    }
    override func setFrameSize(_ newSize: NSSize) {
        let changed = abs(newSize.width-frame.width) > 0.5
        super.setFrameSize(newSize)
        if changed { preferredMaxLayoutWidth = newSize.width; invalidateIntrinsicContentSize() }
    }
}
import UserNotifications
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class AssistantEmailSearchFieldDelegate: NSObject, NSSearchFieldDelegate {
    var didEdit: () -> Void = {}
    func controlTextDidChange(_ notification: Notification) { didEdit() }
}

enum HubPage: Int, CaseIterable, Hashable {
    static let navigationOrder: [HubPage] = [.overview,.inbox,.projects,.reviews,.calendar,.onCall,.aiUsage,.connections,.workstation]
    case overview
    case reviews
    case onCall
    case aiUsage
    case connections
    case workstation
    case inbox
    case projects
    case calendar

    var title: String {
        switch self {
        case .overview: "Today"
        case .reviews: "Reviews"
        case .inbox: "Inbox"
        case .projects: "Projects"
        case .calendar: "Calendar"
        case .onCall: "On-call"
        case .aiUsage: "AI Usage"
        case .connections: "Settings"
        case .workstation: "Workstation"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "sun.max"
        case .inbox: "tray"
        case .projects: "square.stack.3d.up"
        case .calendar: "calendar"
        case .reviews: "arrow.triangle.pull"
        case .onCall: "waveform.path"
        case .aiUsage: "sparkles"
        case .connections: "point.3.connected.trianglepath.dotted"
        case .workstation: "desktopcomputer"
        }
    }
}

@MainActor
private final class TaskDraftContextPreviewController: NSObject, NSTextFieldDelegate {
    weak var preview: NSTextView?
    weak var focusField: NSTextField?
    weak var sourceToggle: NSButton?
    weak var gmailToggle: NSButton?
    weak var calendarToggle: NSButton?
    weak var runnerPicker: NSPopUpButton?
    weak var modelPicker: NSPopUpButton?
    weak var modelTitleLabel: NSTextField?
    weak var runnerDisclosure: NSTextField?
    let tasks: [DailyTask]
    let sourceSuggestions: [LocalTaskSuggestion]
    let meetings: [MeetingSummary]

    init(preview: NSTextView, focusField: NSTextField, sourceToggle: NSButton, gmailToggle: NSButton, calendarToggle: NSButton, runnerPicker: NSPopUpButton, modelPicker: NSPopUpButton, modelTitleLabel: NSTextField, runnerDisclosure: NSTextField, tasks: [DailyTask], sourceSuggestions: [LocalTaskSuggestion], meetings: [MeetingSummary]) {
        self.preview = preview
        self.focusField = focusField
        self.sourceToggle = sourceToggle
        self.gmailToggle = gmailToggle
        self.calendarToggle = calendarToggle
        self.runnerPicker = runnerPicker
        self.modelPicker = modelPicker
        self.modelTitleLabel = modelTitleLabel
        self.runnerDisclosure = runnerDisclosure
        self.tasks = tasks
        self.sourceSuggestions = sourceSuggestions
        self.meetings = meetings
    }

    @objc func refreshPreview(_ sender: Any?) {
        let usesAppleModel = runnerPicker?.selectedItem?.representedObject as? String == "apple"
        modelPicker?.isHidden = usesAppleModel
        modelTitleLabel?.isHidden = usesAppleModel
        runnerDisclosure?.stringValue = usesAppleModel
            ? "Apple Intelligence runs on this Mac. Work Hub sends only this preview to the on-device model; no provider account is used."
            : "Pi sends this preview only to Ollama at 127.0.0.1. No provider account is used."
        preview?.string = DailyTaskDrafting.contextPreview(
            existingTasks: tasks,
            sourceSuggestions: sourceSuggestions,
            focus: focusField?.stringValue ?? "",
            includeSourceSignals: sourceToggle?.state == .on,
            includeGmailMetadata: gmailToggle?.state == .on,
            meetings: meetings,
            includeCalendar: calendarToggle?.state == .on
        )
    }

    func controlTextDidChange(_ notification: Notification) {
        refreshPreview(nil)
    }
}

private struct OverviewRefreshResult: Sendable {
    let source: String
    let detail: String
    let successfullyRefreshedAlertSource: String?
    let gitLabQueue: GitLabReviewQueue?
    let gitLabSecurityResults: [GitLabPipelineSecurityResult]?
    let gitLabSecurityDetail: String?
    let gitHubQueue: GitHubReviewQueue?
    let slackMentions: [SlackMentionSignal]?
    let slackSetuSignals: [SlackSetuTriageSignal]?
    let slackSecuritySignals: [SlackSecuritySignal]?
    let gmailItems: [GmailAttentionItem]?
    let rootlyShifts: [RootlyShift]?
    let slackMembership: Bool?
    let openRouterUsage: OpenRouterLiveUsage?
    let isPartial: Bool
    let requiresAttention: Bool

    init(source: String, detail: String, successfullyRefreshedAlertSource: String? = nil, gitLabQueue: GitLabReviewQueue? = nil, gitLabSecurityResults: [GitLabPipelineSecurityResult]? = nil, gitLabSecurityDetail: String? = nil, gitHubQueue: GitHubReviewQueue? = nil, slackMentions: [SlackMentionSignal]? = nil, slackSetuSignals: [SlackSetuTriageSignal]? = nil, slackSecuritySignals: [SlackSecuritySignal]? = nil, gmailItems: [GmailAttentionItem]? = nil, rootlyShifts: [RootlyShift]? = nil, slackMembership: Bool? = nil, openRouterUsage: OpenRouterLiveUsage? = nil, isPartial: Bool = false, requiresAttention: Bool = false) {
        self.source = source
        self.detail = detail
        self.successfullyRefreshedAlertSource = successfullyRefreshedAlertSource
        self.gitLabQueue = gitLabQueue
        self.gitLabSecurityResults = gitLabSecurityResults
        self.gitLabSecurityDetail = gitLabSecurityDetail
        self.gitHubQueue = gitHubQueue
        self.slackMentions = slackMentions
        self.slackSetuSignals = slackSetuSignals
        self.slackSecuritySignals = slackSecuritySignals
        self.gmailItems = gmailItems
        self.rootlyShifts = rootlyShifts
        self.slackMembership = slackMembership
        self.openRouterUsage = openRouterUsage
        self.isPartial = isPartial
        self.requiresAttention = requiresAttention || isPartial
    }
}

private final class BrandMarkView: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: 38, height: 38) }

    override func draw(_ dirtyRect: NSRect) {
        let bounds = bounds.insetBy(dx: 1, dy: 1)
        let tile = NSBezierPath(roundedRect: bounds, xRadius: 11, yRadius: 11)
        NSGradient(colors: [NSColor(calibratedRed: 0.34, green: 0.39, blue: 0.98, alpha: 1), NSColor(calibratedRed: 0.43, green: 0.25, blue: 0.83, alpha: 1)])?.draw(in: tile, angle: 135)
        let line = NSBezierPath()
        line.lineWidth = 2.8
        line.lineCapStyle = .round
        line.lineJoinStyle = .round
        line.move(to: NSPoint(x: bounds.minX + 9, y: bounds.maxY - 12))
        line.line(to: NSPoint(x: bounds.minX + 14, y: bounds.maxY - 25))
        line.line(to: NSPoint(x: bounds.minX + 19, y: bounds.maxY - 13))
        line.line(to: NSPoint(x: bounds.minX + 24, y: bounds.maxY - 25))
        line.line(to: NSPoint(x: bounds.minX + 29, y: bounds.maxY - 12))
        NSColor.white.withAlphaComponent(0.96).setStroke()
        line.stroke()
    }
}

private final class PageDocumentView: NSView {
    private let page: NSView

    override var isFlipped: Bool { true }

    init(page: NSView) {
        self.page = page
        super.init(frame: .zero)
        page.translatesAutoresizingMaskIntoConstraints = true
        page.autoresizingMask = [.width]
        addSubview(page)
    }

    required init?(coder: NSCoder) { nil }

    func fit(width: CGFloat, minimumHeight: CGFloat) {
        guard width > 0 else { return }
        // Keep reading measure comfortable on very wide windows. At ordinary
        // sizes this preserves the existing 24 pt page inset; on larger
        // displays the content stays centered instead of stretching every
        // card and paragraph across the full window.
        let pageWidth = min(max(width - 48, 320), 1360)
        page.setFrameSize(NSSize(width: pageWidth, height: max(page.frame.height, minimumHeight)))
        // A vertical NSStackView starts at a one-point frame. Measuring the
        // arranged content before laying it out avoids transient unsatisfiable
        // spacing constraints during the first screen render.
        let measuredHeight = max(page.fittingSize.height, minimumHeight)
        page.setFrameSize(NSSize(width: pageWidth, height: measuredHeight))
        page.layoutSubtreeIfNeeded()
        let pageHeight = max(page.fittingSize.height, 1)
        let documentHeight = max(pageHeight, minimumHeight)
        if abs(frame.width - width) > 1 || abs(frame.height - documentHeight) > 1 {
            setFrameSize(NSSize(width: width, height: documentHeight))
        }
        page.frame = NSRect(x: (width - pageWidth) / 2, y: 0, width: pageWidth, height: pageHeight)
        page.layoutSubtreeIfNeeded()
    }
}

final class DashboardController: NSViewController {
    private func publishNativeSnapshot() {
        let model = nativeWorkflow
        model.reloadLocal()
        model.isRefreshing = isRefreshingOverviewSources
        model.status = NetworkAccessPolicy.isOfflineOnly ? "Offline · local work stays available; source snapshots may be stale." : (overviewRefreshStatus?.stringValue ?? "Sources have not loaded this session.")
        model.inventory = snapshot
        model.aiTools = snapshot.aiCommandLineTools
        model.machineSummary = snapshot.operatingSystem+" · "+snapshot.architecture+" · "+snapshot.memory
        model.piUsage = latestPiUsage?.summary ?? snapshot.piUsage; model.usageScannedAt = latestPiUsage?.scannedAt ?? snapshot.refreshedAt
        model.routerConnected = OpenRouterConnector.isConnected
        model.routerUsage = model.routerConnected ? (latestOpenRouterUsage ?? pendingOpenRouterUsage) : nil
        model.routerRefreshing = isRefreshingOpenRouterUsage
        model.routerError = openRouterRefreshError
        model.offlineOnly = NetworkAccessPolicy.isOfflineOnly
        model.meetings = MeetingCalendar.upcomingEvents()
        model.calendarMeetings = MeetingCalendar.upcomingEvents(from: MeetingEventQueryWindow.start(), through: Date.now.addingTimeInterval(86_400))
        let googleCalendar = GoogleCalendarConnector.isConnected
        model.calendarSource = AgendaSourceState(connected: MeetingCalendar.isConnected, loaded: MeetingCalendar.hasSnapshot, refreshing: isRefreshingOverviewSources && MeetingCalendar.isConnected, offline: NetworkAccessPolicy.isOfflineOnly, partial: googleCalendar && GoogleCalendarConnector.currentSnapshot?.isPartial == true, failed: googleCalendar && GoogleCalendarConnector.lastError != nil, refreshedAt: googleCalendar ? GoogleCalendarConnector.currentSnapshot?.refreshedAt : (MeetingCalendar.isConnected ? .now : nil), staleAfter: ReadOnlySourceRefreshDisclosure.staleAfter(offlineOnly: NetworkAccessPolicy.isOfflineOnly), detail: MeetingCalendar.isConnected ? MeetingCalendar.status : "Connect Google in Connections for primary-calendar events. No local macOS Calendar grant is required.")
        let ledger = (try? SourceSyncLedger.applicationStore().load()) ?? []
        var duty = NativeOnCallSnapshot()
        duty.rootlyConnected = RootlyConnector.identity != nil; duty.slackConnected = SlackConnector.identity != nil
        duty.schedule = RootlyConnector.selectedSchedule?.name; duty.selectedGroup = SlackConnector.selectedGroup?.name
        duty.groupMatches = RootlyConnector.selectedSchedule?.slackGroupID.map { $0 == SlackConnector.selectedGroup?.id }
        duty.member = slackGroupMembership
        duty.shiftsLoaded = RootlyConnector.hasCurrentShiftSnapshot && RootlyConnector.lastShiftSuccess.map { $0 >= sourceSessionStartedAt && $0 <= .now } ?? false
        duty.incidentsLoaded = RootlyConnector.hasCurrentIncidentSnapshot && RootlyConnector.lastIncidentSuccess.map { $0 >= sourceSessionStartedAt && $0 <= .now } ?? false
        for shift in loadedOnCallShifts where shift.scheduleID == RootlyConnector.selectedScheduleID {
            if let start = parseTimestamp(shift.startsAt), let end = parseTimestamp(shift.endsAt), end > start { duty.shifts.append(.init(id: shift.id, starts: start, ends: end, override: shift.isOverride)) }
            else { duty.malformedShifts += 1 }
        }
        duty.shifts.sort { $0.starts < $1.starts }
        duty.incidentOptIn = RootlyConnector.isActiveIncidentOptIn; duty.incidents = duty.incidentOptIn ? RootlyConnector.currentActiveIncidents : []
        duty.incidentPartial = RootlyConnector.activeIncidentPartial
        duty.rootlyRecord = ledger.first { $0.source == "Rootly" }; duty.slackRecord = ledger.first { $0.source == "Slack membership" }; duty.incidentRecord = ledger.first { $0.source == "Rootly incidents" }
        duty.staleAfter = ReadOnlySourceRefreshDisclosure.staleAfter(offlineOnly: NetworkAccessPolicy.isOfflineOnly); duty.offline = NetworkAccessPolicy.isOfflineOnly
        model.onCall = duty; model.onCallRefreshing = isRefreshingOverviewSources || isRefreshingRootlyShifts || isRefreshingSlackMembership
        func coverage(_ source: String, connected: Bool, loaded: Bool) -> String {
            guard connected else { return "Disconnected · connect in Connections" }
            let record = ledger.first { $0.source == source }
            let check = record.map { record in
                " · "+record.outcome.rawValue+" at "+record.attemptedAt.formatted(date: .abbreviated, time: .shortened)+(SourceFreshness.isStale(lastSuccess: record.lastSuccessAt, staleAfter: ReadOnlySourceRefreshDisclosure.staleAfter(offlineOnly: NetworkAccessPolicy.isOfflineOnly)) ? " · stale/unknown freshness" : "")
            } ?? " · check freshness unavailable"
            return (loaded ? "Loaded this session" : "Not loaded this session")+check+(NetworkAccessPolicy.isOfflineOnly ? " · offline" : "")
        }
        func sourceFresh(_ source: String) -> Bool {
            if source == "GitLab", latestReviewQueue == nil { return false }
            if source == "GitHub", latestGitHubQueue == nil { return false }
            if source == "Slack mentions", !hasLoadedSlackSignalsThisSession { return false }
            if source == "Rootly incidents", !RootlyConnector.hasCurrentIncidentSnapshot { return false }
            return SmartTaskSuggestionPolicy.isFresh(ledger.first(where: { $0.source == source }), offlineOnly: NetworkAccessPolicy.isOfflineOnly)
        }
        model.sources = [
            NativeSourceState(name: "GitLab", detail: coverage("GitLab", connected: GitLabConnection.account != nil, loaded: latestReviewQueue != nil)+(latestReviewQueue.map { " · "+$0.paginationStatus.summary } ?? "")),
            NativeSourceState(name: "GitHub", detail: coverage("GitHub", connected: GitHubConnection.isConnected, loaded: latestGitHubQueue != nil)),
            NativeSourceState(name: "Slack", detail: coverage("Slack mentions", connected: SlackConnector.identity != nil, loaded: hasLoadedSlackSignalsThisSession)+" · "+String(SlackConnector.selectedChannels.count)+" selected public channels; no DMs/private channels"+(hasLoadedSlackSignalsThisSession ? " · "+String(slackMentionSignals.count)+" direct mentions in the last 24 hours" : "")),
            NativeSourceState(name: "Gmail", detail: coverage("Gmail", connected: GmailConnector.isConnected, loaded: hasLoadedGmailAttentionThisSession)+" · important unread metadata only"+(hasLoadedGmailAttentionThisSession ? " · "+String(gmailAttentionItems.count)+" headers / "+String(GmailAttentionGrouping.conversations(gmailAttentionItems).count)+" conversations" : "")+(gmailAttentionIsPartial ? " · partial sample" : "")),
            NativeSourceState(name: "Calendar", detail: MeetingCalendar.isConnected ? MeetingCalendar.status : "Disconnected"),
            NativeSourceState(name: "Rootly", detail: coverage("Rootly", connected: RootlyConnector.identity != nil, loaded: duty.shiftsLoaded)+(RootlyConnector.identity == nil ? "" : " · selected schedule; incident metadata "+(duty.incidentOptIn ? "opted in" : "off"))),
            NativeSourceState(name: "OpenRouter", detail: coverage("OpenRouter", connected: OpenRouterConnector.isConnected, loaded: latestOpenRouterUsage != nil || pendingOpenRouterUsage != nil)+((latestOpenRouterUsage ?? pendingOpenRouterUsage).map { $0.activityRequiresManagementKey ? " · account activity needs management access" : ($0.activity == nil ? " · account activity unavailable" : " · account activity loaded") } ?? "")),
            NativeSourceState(name: "Pi", detail: "Local usage metadata is inspected in Usage and kept separate from OpenRouter.")
        ]
        var reviews: [NativeReviewEntry] = [], inbox: [AttentionEntry] = []
        if let account = GitLabConnection.account, let queue = latestReviewQueue {
            let scope = account.baseURL+":"+String(account.userID)
            for (items, authored) in [(queue.mergeRequests, false), (queue.authoredQueue.mergeRequests, true)] {
                for item in items {
                    guard let url = URL(string: item.web_url), GitLabConnection.isTrustedProviderURL(url) else { continue }
                    var activity = authored ? "No comment activity confirmed in the bounded check." : "A review was requested from you."
                    var actionable = !authored
                    var priority = DailyTaskPriority.normal
                    var replyReason: String?
                    if authored {
                        switch queue.authoredQueue.activityByMergeRequestID[item.id] {
                        case .latestComment(let comment):
                            activity = (comment.isBot ? "Bot" : "Human")+" comment by @"+(comment.username ?? "unknown")+" · "+comment.createdAt.formatted(date: .abbreviated, time: .shortened)
                            actionable = !comment.isFromSignedInUser
                            if actionable && !comment.isBot { priority = .high }
                            if actionable { replyReason = comment.isBot ? "Bot feedback on your MR; inspect before deciding to reply" : "Human feedback on your MR; inspect whether a reply is needed" }
                        case .unavailable(let reason): activity = "Comment check unavailable: "+reason
                        default: break
                        }
                    } else {
                        switch queue.activityByMergeRequestID[item.id] {
                        case .authorReplied(let needsReply): activity = needsReply ? "Author replied in an unresolved discussion that needs your response." : "Author replied in a discussion you participated in."; priority = .high; replyReason = "Author replied in a discussion you participated in; check the thread"
                        case .newComment(let username, let bot): activity = (bot ? "Bot" : "Human")+" comment by @"+(username ?? "unknown")
                        case .unavailable(let reason): activity += " Discussion check unavailable: "+reason
                        default: break
                        }
                    }
                    let id = "gitlab:"+scope+":"+String(item.id)
                    let reference = item.references?.full ?? "!"+String(item.iid)
                    let boundary = coverage("GitLab", connected: true, loaded: true)+" · bounded discussion metadata, no comment bodies. "+(authored && queue.authoredQueue.hasMore ? "Authored queue is partial." : "")
                    var pipeline = item.head_pipeline?.statusLine() ?? (queue.detailCheckedIDs.contains(item.id) ? "MR detail checked; no head pipeline was returned." : "Head pipeline not checked in this bounded detail batch.")
                    if let started = item.head_pipeline?.started_at.flatMap(parseTimestamp) { pipeline += " · started "+started.formatted(date: .abbreviated, time: .shortened) }
                    if let security = latestGitLabSecurityResults?.first(where: { $0.mergeRequest.id == item.id }) {
                        if let reason = security.unavailableReason { pipeline += "\nSecurity reports unavailable: "+reason }
                        else if let findings = security.findings { pipeline += "\nSecurity: "+String(findings.count)+" findings in the checked report slice"+(security.hasMore ? " · partial" : "")+". This does not certify all scan coverage." }
                        else { pipeline += "\nSecurity report coverage is unavailable." }
                    } else { pipeline += "\nSecurity reports were not checked for this MR in the latest bounded batch." }
                    let reviewFresh = ledger.first(where: { $0.source == "GitLab" }).map { $0.outcome == .success && !SourceFreshness.isStale(lastSuccess: $0.lastSuccessAt, staleAfter: ReadOnlySourceRefreshDisclosure.staleAfter(offlineOnly: NetworkAccessPolicy.isOfflineOnly)) } ?? false
                    reviews.append(NativeReviewEntry(id: id, title: item.title, reference: reference, provider: "GitLab", authored: authored, url: url, version: item.sha ?? item.updated_at, activity: activity, pipeline: pipeline, coverage: boundary, updatedAt: parseTimestamp(item.updated_at), pipelineStatus: item.head_pipeline?.status, sourceFresh: reviewFresh && !NetworkAccessPolicy.isOfflineOnly))
                    if actionable {
                        let suggestion = LocalTaskSuggestion(title: (authored ? "Follow up: " : "Review: ")+item.title, detail: reference+" · "+activity, sourceLabel: "GitLab", sourceKey: "work:"+id, evidenceURL: url, priority: priority, signalAt: parseTimestamp(item.updated_at), explicitCategory: .mergeRequestReview)
                        inbox.append(AttentionEntry(id: id, version: item.updated_at+"|"+activity, suggestion: suggestion, reason: authored ? "Feedback on your authored MR; check the comment date and context." : activity, coverage: boundary, legacyTaskKeys: [], replyReason: replyReason, sourceFresh: sourceFresh("GitLab"), signal: authored || replyReason != nil ? .feedback : .review))
                    }
                }
            }
        }
        if let queue = latestGitHubQueue, let account = GitHubConnection.account {
            let scope = String(account.connectedAt.timeIntervalSince1970)
            let items = queue.items.map { ($0, false, "A review was requested from you.") } + queue.authoredPRActivity.entries.map { ($0.request, true, $0.latestComment.map { ($0.isBot ? "Bot" : "Human")+" comment by @"+$0.author } ?? "No comment metadata returned.") }
            for (item, authored, activity) in items {
                guard let url = item.trustedHTMLURL else { continue }
                let id = "github:"+scope+":"+url.absoluteString
                let boundary = coverage("GitHub", connected: true, loaded: true)+" · bounded review/comment metadata"
                let authoredActivity = authored ? queue.authoredPRActivity.entries.first { $0.request.trustedHTMLURL == url } : nil
                let checkStatus: String? = authoredActivity?.checkRuns.flatMap { checks in checks.failedCount > 0 ? "failed" : (checks.runningCount > 0 ? "in_progress" : (checks.queuedCount > 0 ? "pending" : nil)) }
                let checkDetail = authoredActivity?.checkRuns?.statusLine() ?? (authoredActivity?.checksUnavailableReason.map { "Checks unavailable: "+$0 } ?? "Check coverage is separate from review status. Open the source to verify current checks.")
                let reviewFresh = ledger.first(where: { $0.source == "GitHub" }).map { $0.outcome == .success && !SourceFreshness.isStale(lastSuccess: $0.lastSuccessAt, staleAfter: ReadOnlySourceRefreshDisclosure.staleAfter(offlineOnly: NetworkAccessPolicy.isOfflineOnly)) } ?? false
                reviews.append(NativeReviewEntry(id: id, title: item.title, reference: (item.repository ?? "")+" #"+String(item.number), provider: "GitHub", authored: authored, url: url, version: item.updatedAt, activity: activity, pipeline: checkDetail, coverage: boundary, updatedAt: parseTimestamp(item.updatedAt), pipelineStatus: checkStatus, sourceFresh: reviewFresh && !NetworkAccessPolicy.isOfflineOnly))
                let suggestion = LocalTaskSuggestion(title: "Review: "+item.title, detail: activity, sourceLabel: "GitHub", sourceKey: "work:"+id, evidenceURL: url, priority: .normal, signalAt: parseTimestamp(item.updatedAt), explicitCategory: .mergeRequestReview)
                let replyReason = authoredActivity?.latestComment.flatMap { comment in comment.author.caseInsensitiveCompare(item.author.login) != .orderedSame ? "Comment on your PR; inspect whether a reply is needed" : nil }
                if !authored || replyReason != nil {
                    inbox.append(AttentionEntry(id: id, version: item.updatedAt+"|"+activity, suggestion: suggestion, reason: activity, coverage: boundary, legacyTaskKeys: [], replyReason: replyReason, sourceFresh: sourceFresh("GitHub"), signal: authored ? .feedback : .review))
                }
            }
        }
        if GmailConnector.isConnected && hasLoadedGmailAttentionThisSession {
            for conversation in GmailAttentionGrouping.conversations(gmailAttentionItems) {
                let item = conversation.latest, groupID = item.threadID ?? item.id
                let id = "gmail:"+GmailConnector.workScopeID+":"+groupID
                let legacy = Set(gmailAttentionItems.filter { ($0.threadID ?? $0.id) == groupID }.map(\.sourceKey))
                let suggestion = LocalTaskSuggestion(title: "Review email: "+item.subject, detail: "From "+item.sender+" · "+String(conversation.loadedMessageCount)+" messages in the loaded sample", sourceLabel: "Gmail", sourceKey: id, evidenceURL: item.sourceURL, priority: .normal, signalAt: item.receivedAt)
                inbox.append(AttentionEntry(id: id, version: item.id, suggestion: suggestion, reason: "Important unread conversation; headers alone do not establish urgency.", coverage: coverage("Gmail", connected: true, loaded: true)+" · metadata only"+(gmailAttentionIsPartial ? " · partial/capped sample" : ""), legacyTaskKeys: legacy, replyReason: "Important unread email; inspect whether a reply is needed (headers only)", sourceFresh: sourceFresh("Gmail"), signal: .email))
            }
        }
        if let identity = SlackConnector.identity, hasLoadedSlackSignalsThisSession {
            for signal in slackMentionSignals {
                let id = "slack:"+identity.teamID+":"+identity.userID+":"+signal.channelID+":"+signal.id
                let suggestion = LocalTaskSuggestion(title: "Slack mention in #"+signal.channelName, detail: "Open the message to check the request and its context.", sourceLabel: "Slack", sourceKey: id, evidenceURL: signal.channelURL, priority: .high, signalAt: signal.timestamp)
                inbox.append(AttentionEntry(id: id, version: signal.id, suggestion: suggestion, reason: "Direct mention in a selected public channel. Relevance is confirmed; urgency needs context.", coverage: coverage("Slack mentions", connected: true, loaded: true)+" · selected channels only; message link resolved on demand", legacyTaskKeys: [signal.sourceKey], slackMessage: (signal.channelID, signal.id), replyReason: "Direct Slack mention; inspect the request and thread before replying", sourceFresh: sourceFresh("Slack mentions"), signal: .mention))
            }
        }
        for suggestion in briefingSuggestions(limit: 2000) where !["GitLab", "GitHub", "Gmail"].contains(suggestion.sourceLabel) && !suggestion.sourceKey.hasPrefix("slack-mention-") {
            let scope = suggestion.sourceLabel == "Slack" ? (SlackConnector.identity?.teamID ?? "")+":"+(SlackConnector.identity?.userID ?? "") : (RootlyConnector.identity?.userID ?? "")
            inbox.append(AttentionEntry(id: scope+":"+suggestion.sourceKey, version: suggestion.sourceKey+"|"+(suggestion.signalAt.map { String($0.timeIntervalSince1970) } ?? "undated"), suggestion: suggestion, reason: "A bounded source rule matched. Verify the original context before assigning urgency.", coverage: suggestion.sourceFreshness ?? "Coverage limited to the selected source scope.", legacyTaskKeys: [suggestion.sourceKey], sourceFresh: sourceFresh(suggestion.sourceLabel == "Slack" ? "Slack mentions" : "Rootly incidents")))
        }
        if let account = GitLabConnection.account, let queue = latestReviewQueue {
            let scope = account.baseURL+":"+String(account.userID)
            let items = queue.mergeRequests+queue.authoredQueue.mergeRequests
            for raw in briefingSuggestions(limit: 2000) where raw.sourceLabel == "GitLab" && [.buildPipeline, .security].contains(raw.taskCategory) {
                guard let item = items.first(where: { raw.sourceKey.contains("|mr:"+String($0.id)+"|") || ($0.head_pipeline?.web_url != nil && $0.head_pipeline?.web_url == raw.evidenceURL?.absoluteString) }) else { continue }
                let reviewID = "gitlab:"+scope+":"+String(item.id)
                let pipeline = raw.taskCategory == .buildPipeline
                let id = pipeline ? "pipeline:"+reviewID : "gitlab-signal:"+scope+":"+raw.sourceKey
                let suggestion = LocalTaskSuggestion(title: raw.title, detail: raw.detail, sourceLabel: "GitLab", sourceKey: raw.sourceKey, evidenceURL: raw.evidenceURL, priority: raw.priority, sourceFreshness: raw.sourceFreshness, signalAt: item.head_pipeline?.created_at.flatMap(parseTimestamp), explicitCategory: raw.taskCategory)
                inbox.append(.init(id: id, version: raw.sourceKey, suggestion: suggestion, reason: pipeline ? "The checked pipeline matched a failure or configured delay threshold. Open its current job results." : "A bounded security report matched. Inspect severity and report coverage; scan completeness is not inferred.", coverage: coverage("GitLab", connected: true, loaded: true), legacyTaskKeys: [raw.sourceKey], sourceFresh: sourceFresh("GitLab"), signal: pipeline ? .pipeline : .sourceRule))
            }
        }
        model.reviews = reviews.sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        var unique: [String: AttentionEntry] = [:]
        for entry in inbox { unique[entry.id] = entry }
        model.attention = unique.values.sorted {
            let left = model.decision($0).priority ?? $0.suggestion.priority, right = model.decision($1).priority ?? $1.suggestion.priority
            if left != right { return left > right }
            let a = $0.suggestion.signalAt ?? .distantPast, b = $1.suggestion.signalAt ?? .distantPast
            return a == b ? $0.id < $1.id : a > b
        }
        FollowUpNotifications.shared.reconcile(model.followUpCommitments)
    }
    private let nativeWorkflow = NativeWorkflowModel()
    private var legacyContent: NSView?
    private let sourceNotifications = SourceEventNotifications()
    private var pendingSourceAlertTokens = Set<String>()
    private var repositoryRoot: URL = UserDefaults.standard.string(forKey: "repositoryRoot")
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "CodeBases")
    private lazy var snapshot = WorkstationSnapshot.load(repositoryRoot: repositoryRoot)
    private let scrollView = NSScrollView()
    private var pageDocumentView: PageDocumentView?
    private var observesWindowResize = false
    private var currentPage = HubPage.overview
    private let dailyTaskStore = DailyTaskStore.applicationStore()
    private let meetingActionStore = MeetingActionStore.applicationStore()
    private var localTaskDraftButton: NSButton?
    private var localAssistantButton: NSButton?
    private var localAssistantClearButton: NSButton?
    private var localAssistantConversation = LocalWorkAssistantChat.ConversationLog()
    private var localAssistantWindow: NSWindow?
    private var localAssistantDiscoveryTask: Task<Void,Never>?
    private var settingsWindowController: WorkHubSettingsWindowController?
    private var localAssistantTranscript: NSStackView?
    private var localAssistantTranscriptScroll: NSScrollView?
    private var localAssistantQuestionField: NSTextField?
    private var localAssistantStatusLabel: NSTextField?
    private var localAssistantModelPicker: NSPopUpButton?
    private var localAssistantOptionsScroll: NSScrollView?
    private var localAssistantOptionsButton: NSButton?
    private var localAssistantContextSummary: NSTextField?
    private var localAssistantModelSummary: NSTextField?
    private var localAssistantFeedbackView: NSView?
    private var localAssistantTasksToggle: NSButton?
    private var localAssistantGmailToggle: NSButton?
    private var connectionSectionViews: [String: NSView] = [:]
    private var selectedConnectionsTab = 2
    private var hasChosenConnectionsTab = false
    private var connectionsSourceGroup: NSStackView?
    private var connectionsPreferencesGroup: NSStackView?
    private var connectionsGuideGroup: NSStackView?
    private var connectionsTabControl: NSSegmentedControl?
    private var connectionSectionTabs: [String: Int] = [:]
    private var localAssistantSlackToggle: NSButton?
    private var localAssistantSlackWindowPicker: NSPopUpButton?
    private var localAssistantSlackChoiceAccount: String?
    private var localAssistantPrivateSlackToggle: NSButton?
    private var localAssistantMeetingsToggle: NSButton?
    private var localAssistantGitLabToggle: NSButton?
    private var localAssistantGitHubToggle: NSButton?
    private var localAssistantRootlyToggle: NSButton?
    private var localAssistantEmailTextToggle: NSButton?
    private var localAssistantEmailPicker: NSPopUpButton?
    private var localAssistantEmailScopePicker: NSPopUpButton?
    private var localAssistantEmailChoiceScope: String?
    private var localAssistantEmailSearchField: NSTextField?
    private var localAssistantEmailSearchWindow: NSPopUpButton?
    private var localAssistantEmailSearchButton: NSButton?
    private var localAssistantEmailSearchHeaders: NSButton?
    private var localAssistantEmailSearchStatus: NSTextField?
    private var localAssistantEmailSearchDelegate: AssistantEmailSearchFieldDelegate?
    private var localAssistantEmailSearchSession: GmailSearchSession?
    private var localAssistantEmailSearchRunning = false
    private var localAssistantEmailDraftButton: NSButton?
    private var localAssistantEmailTaskButton: NSButton?
    private var localAssistantEmailCaptureRevision = UUID()
    private var localAssistantGitLabTextToggle: NSButton?
    private var localAssistantGitLabReviewPicker: NSPopUpButton?
    private var localAssistantGitLabChoiceRevision: UInt64?
    private var localAssistantSendButton: NSButton?
    private var localAssistantStopButton: NSButton?
    private let localAssistantQuestionRevision = ConnectionRevision()
    private var localAssistantSlackReadRunning = false
    private var localAssistantSlackReadSession: SlackReadSession?
    private var localAssistantSlackCaptureRevision = UUID()
    private var localAssistantSlackMessagePicker: NSPopUpButton?
    private var localAssistantSlackReadStatus: NSTextField?
    private var localAssistantSlackTaskButton: NSButton?
    private var localAssistantSlackChannelsButton: NSButton?
    private var localAssistantSlackDMsButton: NSButton?
    private var localAssistantReadTask: Task<Void, Never>?
    private var localAssistantInferenceTask: Task<Void, Never>?
    private var localAssistantModels: [(title: String, identifier: String)] = []
    private var localAssistantEmptyState: NSView?
    private var lastWorkbenchTargetID: String?
    private var lastWorkbenchProjectID: UUID?
    private var pendingLocalAssistantProposals: [LocalWorkAssistantProposal] = []
    private var taskDraftContextPreviewController: TaskDraftContextPreviewController?
    private weak var launchAtLoginCheckbox: NSButton?
    private weak var launchAtLoginStatusLabel: NSTextField?
    private weak var launchAtLoginSettingsButton: NSButton?
    private var meetingsPanelHost: NSStackView?
    private var googleCalendarClientIDField: NSTextField?
    private var googleCalendarStatus: NSTextField?
    private var googleCalendarConnecting = false
    private var googleAccountClientIDField: NSTextField?
    private var googleAccountSecretField: NSSecureTextField?
    private var googleAccountStatus: NSTextField?
    private var googleAccountConnectButton: NSButton?
    private var googleAccountConnecting = false
    private var calendarConnectionStatus: NSTextField?
    private var calendarConnectionButton: NSButton?
    private var isRequestingCalendarConnection = false
    private var isReturningFromCalendarPrivacySettings = false
    private var meetingAttentionTimer: Timer?
    private var isShowingLateMeetingPrompt = false
    private var morningPlanPromptSchedule = DailyMorningPlanPromptSchedule()
    private var observesMacSessionActivation = false
    private var hasPresentedMeetingActionStoreError = false
    private var sourceFreshnessTimer: Timer?
    private var pendingGitLabTaskSuggestions: [UUID: LocalTaskSuggestion] = [:]
    private var pendingOverviewGitLabSuggestions: [UUID: LocalTaskSuggestion] = [:]
    private var pendingGitLabAuthoredTaskSuggestions: [UUID: LocalTaskSuggestion] = [:]
    private var pendingGitHubTaskSuggestions: [UUID: LocalTaskSuggestion] = [:]
    private var pendingGitHubAuthoredTaskSuggestions: [UUID: LocalTaskSuggestion] = [:]
    private var pendingOverviewGitHubSuggestions: [UUID: LocalTaskSuggestion] = [:]
    private var pendingRootlyTaskSuggestions: [String: LocalTaskSuggestion] = [:]
    private var pageButtons: [HubPage: NSButton] = [:]
    private var pageHeading: NSTextField?
    private var pageSubheading: NSTextField?
    private var pageHeaderStack: NSStackView?
    private var reviewColumnsStack: NSStackView?
    private var reviewColumnWidthConstraints: [NSLayoutConstraint] = []
    private var reviewColumnsAreWide: Bool?
    private var sourceSummaryLabel: NSTextField?
    private var overviewRefreshStatus: NSTextField?
    private var overviewRefreshButton: NSButton?
    private var overviewBriefingStatus: NSTextField?
    private var overviewBriefingRows: NSStackView?
    private var pendingOverviewBriefingSuggestions: [UUID: LocalTaskSuggestion] = [:]
    private var priorityBriefingAttentionSources = Set<String>()
    private var overviewGitLabStatus: NSTextField?
    private var overviewGitLabRows: NSStackView?
    private var overviewGitLabSecurityStatus: NSTextField?
    private var overviewGitLabSecurityRows: NSStackView?
    private var overviewGitHubStatus: NSTextField?
    private var overviewGitHubRows: NSStackView?
    private var isRefreshingOverviewSources = false
    private var overviewRefreshRequestedWhileBusy = false
    private var overviewAutoRefreshTimer: Timer?
    private var gmailRefreshButton: NSButton?
    private var isRefreshingGmailAttention = false
    private var openRouterRefreshButton: NSButton?
    private var isRefreshingOpenRouterUsage = false
    private var gitLabHostField: NSTextField!
    private var gitLabTokenField: NSSecureTextField!
    private var integrationStatus: NSTextField!
    private var gmailRefreshDisclosureStatus: NSTextField?
    private var queuedPipelineThresholdLabel: NSTextField?
    private var runningPipelineThresholdLabel: NSTextField?
    private var taskRetentionStatusLabel: NSTextField?
    private var taskRetentionCleanupButton: NSButton?
    private var localSourceAlertStatusLabel: NSTextField?
    private var localSourceAlertToggle: NSButton?
    /// Source keys awaiting notification-center completion stay in memory so
    /// an immediately queued Overview refresh cannot enqueue the same alert.
    private var localSourceAlertAuthorizationRequestID: UUID?
    private var localSourceAlertBreakdownToggle: NSButton?
    private var reviewStatus: NSTextField!
    private var reviewRows: NSStackView!
    private var gitLabReviewRefreshButton: NSButton?
    private var isRefreshingGitLabReviews = false
    private var securityRows: NSStackView!
    private var securityStatus: NSTextField!
    private var gitLabSecurityCheckButton: NSButton?
    private var isRefreshingGitLabSecurity = false
    private var authoredMRStatus: NSTextField!
    private var authoredMRRows: NSStackView!
    private var rawLatestReviewQueue: GitLabReviewQueue?
    private var latestReviewQueue: GitLabReviewQueue? {
        get { rawLatestReviewQueue.flatMap { $0.connectionRevision == GitLabConnection.currentRevision ? $0 : nil } }
        set { rawLatestReviewQueue = newValue }
    }
    private var rawLatestGitLabSecurityResults: [GitLabPipelineSecurityResult]?
    private var latestGitLabSecurityResultsReadScope: String?
    private var latestGitLabSecurityResults: [GitLabPipelineSecurityResult]? {
        get { latestGitLabSecurityResultsReadScope == String(GitLabConnection.currentRevision) ? rawLatestGitLabSecurityResults : nil }
        set { rawLatestGitLabSecurityResults = newValue; latestGitLabSecurityResultsReadScope = String(GitLabConnection.currentRevision) }
    }
    private var rawLatestGitLabSecurityDetail: String?
    private var latestGitLabSecurityDetailReadScope: String?
    private var latestGitLabSecurityDetail: String? {
        get { latestGitLabSecurityDetailReadScope == String(GitLabConnection.currentRevision) ? rawLatestGitLabSecurityDetail : nil }
        set { rawLatestGitLabSecurityDetail = newValue; latestGitLabSecurityDetailReadScope = String(GitLabConnection.currentRevision) }
    }
    private var rawLatestGitHubQueue: GitHubReviewQueue?
    private var latestGitHubQueue: GitHubReviewQueue? {
        get { rawLatestGitHubQueue.flatMap { $0.connectionRevision == GitHubConnection.currentRevision ? $0 : nil } }
        set { rawLatestGitHubQueue = newValue }
    }
    private var githubTokenField: NSSecureTextField?
    private var githubConnectionStatus: NSTextField?
    private var githubReviewStatus: NSTextField?
    private var githubReviewRows: NSStackView?
    private var githubAuthoredActivityStatus: NSTextField?
    private var githubAuthoredActivityRows: NSStackView?
    private var githubReviewRefreshButton: NSButton?
    private var isRefreshingGitHubReviews = false
    private var rawPendingGitHubQueue: GitHubReviewQueue?
    private var pendingGitHubQueue: GitHubReviewQueue? {
        get { rawPendingGitHubQueue.flatMap { $0.connectionRevision == GitHubConnection.currentRevision ? $0 : nil } }
        set { rawPendingGitHubQueue = newValue }
    }
    private var rawPendingGitLabQueue: GitLabReviewQueue?
    private var pendingGitLabQueue: GitLabReviewQueue? {
        get { rawPendingGitLabQueue.flatMap { $0.connectionRevision == GitLabConnection.currentRevision ? $0 : nil } }
        set { rawPendingGitLabQueue = newValue }
    }
    private var slackTokenField: NSSecureTextField!
    private var slackStatusWriteStatus: NSTextField?
    private var slackGroupPopup: NSPopUpButton!
    private var slackConnectionStatus: NSTextField!
    private var slackMembershipRefreshDisclosureStatus: NSTextField?
    private var slackMembershipCheckButton: NSButton?
    private var slackChannelPicker: NSPopUpButton?
    private var slackChannelSearchField: NSSearchField?
    private var slackAutoPickButton: NSButton?
    private var isAutoPickingSlackChannels = false
    private var slackChannelStatus: NSTextField?
    private var slackMentionsRefreshDisclosureStatus: NSTextField?
    private var slackPublicChannelRefreshButton: NSButton?
    private var isRefreshingSlackChannels = false
    private var selectedSlackChannelRows: NSStackView?
    private var slackSetuSenderIDField: NSTextField?
    private var slackSetuIdentityStatus: NSTextField?
    private var slackSignalsReadScope: String?
    private var rawSlackMentionSignals: [SlackMentionSignal] = []
    private var slackMentionSignals: [SlackMentionSignal] { get { slackSignalsReadScope == SlackConnector.mentionScope ? rawSlackMentionSignals : [] } set { rawSlackMentionSignals = newValue } }
    private var rawSlackSetuSignals: [SlackSetuTriageSignal] = []
    private var slackSetuSignals: [SlackSetuTriageSignal] { get { slackSignalsReadScope == SlackConnector.mentionScope ? rawSlackSetuSignals : [] } set { rawSlackSetuSignals = newValue } }
    private var rawSlackSecuritySignals: [SlackSecuritySignal] = []
    private var slackSecuritySignals: [SlackSecuritySignal] { get { slackSignalsReadScope == SlackConnector.mentionScope ? rawSlackSecuritySignals : [] } set { rawSlackSecuritySignals = newValue } }
    private var rawHasLoadedSlackSignals = false
    private var hasLoadedSlackSignalsThisSession: Bool {
        get { rawHasLoadedSlackSignals && slackSignalsReadScope == SlackConnector.mentionScope && SlackConnector.hasCurrentMentionSnapshot }
        set { rawHasLoadedSlackSignals = newValue; if newValue { slackSignalsReadScope = SlackConnector.mentionScope } }
    }
    private var slackSignalStatus: NSTextField?
    private var slackSignalRows: NSStackView?
    private var slackSetuStatus: NSTextField?
    private var slackSetuRows: NSStackView?
    private var slackSecurityStatus: NSTextField?
    private var slackSecurityRows: NSStackView?
    private var slackSignalsRefreshButton: NSButton?
    private var pendingSlackSignals: [String: SlackMentionSignal] = [:]
    private var pendingSlackSetuSignals: [String: SlackSetuTriageSignal] = [:]
    private var pendingSlackSecuritySignals: [String: SlackSecuritySignal] = [:]
    private var isRefreshingSlackSignals = false
    private var rootlyTokenField: NSSecureTextField!
    private var rootlySchedulePopup: NSPopUpButton!
    private var rootlyConnectionStatus: NSTextField!
    private var rootlyRefreshDisclosureStatus: NSTextField?
    private var rootlyScheduleRefreshButton: NSButton?
    private var isRefreshingRootlySchedules = false
    private var rootlyOnCallStatus: NSTextField!
    private var slackOnCallStatus: NSTextField!
    private var onCallComparison: NSTextField!
    private var onCallShiftRows: NSStackView!
    private var onCallRefreshButton: NSButton?
    private var isRefreshingRootlyShifts = false
    private var isRefreshingRootlyIncidents = false
    private var hasLoadedRootlyIncidentsThisSession = false
    private var rootlyIncidentOptInButton: NSButton?
    private var rootlyIncidentRows: NSStackView?
    private var rootlyIncidentStatus: NSTextField?
    private var isRefreshingSlackMembership = false
    private var openRouterKeyField: NSSecureTextField!
    private var openRouterStatusLabel: NSTextField!
    private var openRouterKeyUsageLabel: NSTextField!
    private var openRouterAccountUsageLabel: NSTextField!
    private var openRouterActivityLabel: NSTextField!
    private var localModelAvailabilityStatus: NSTextField?
    private var localModelCheckButton: NSButton?
    private var isCheckingLocalModels = false
    private var piUsageLabel: NSTextField!
    private var rawLatestOpenRouterUsage: OpenRouterLiveUsage?
    private var latestOpenRouterUsageReadScope: String?
    private var latestOpenRouterUsage: OpenRouterLiveUsage? {
        get { latestOpenRouterUsageReadScope == String(OpenRouterConnector.currentRevision) && rawLatestOpenRouterUsage?.connectionRevision == OpenRouterConnector.currentRevision ? rawLatestOpenRouterUsage : nil }
        set { rawLatestOpenRouterUsage = newValue; latestOpenRouterUsageReadScope = String(OpenRouterConnector.currentRevision) }
    }
    private var latestPiUsage: (summary: PiUsageSummary, scannedAt: Date)?
    private var openRouterRefreshError: String?
    private var gmailClientIDField: NSTextField?
    private var githubChecksStatus: NSTextField?
    private var gmailConnectButton: NSButton?
    private var gmailAssistantContentButton: NSButton?
    private var gmailConnectionStatus: NSTextField?
    private var gmailContentAuthorizationInProgress = false
    private var gmailConnectionGeneration: UInt64 = 0
    private var gmailAttentionStatus: NSTextField?
    private var gmailAttentionRows: NSStackView?
    private var rawGmailAttentionItems: [GmailAttentionItem] = []
    private var gmailAttentionReadScope: String?
    private var gmailAttentionItems: [GmailAttentionItem] {
        get { gmailAttentionReadScope == GmailConnector.readScope ? rawGmailAttentionItems : [] }
        set { rawGmailAttentionItems = newValue; gmailAttentionReadScope = GmailConnector.readScope }
    }
    private var rawHasLoadedGmailAttentionThisSession = false
    private var hasLoadedGmailAttentionThisSession: Bool {
        get { rawHasLoadedGmailAttentionThisSession && gmailAttentionReadScope == GmailConnector.readScope }
        set { rawHasLoadedGmailAttentionThisSession = newValue }
    }
    private var gmailAttentionIsPartial = false
    private var pendingGmailTasks: [UUID: GmailAttentionItem] = [:]
    private var rawPendingOpenRouterUsage: OpenRouterLiveUsage?
    private var pendingOpenRouterUsageReadScope: String?
    private var pendingOpenRouterUsage: OpenRouterLiveUsage? {
        get { pendingOpenRouterUsageReadScope == String(OpenRouterConnector.currentRevision) && rawPendingOpenRouterUsage?.connectionRevision == OpenRouterConnector.currentRevision ? rawPendingOpenRouterUsage : nil }
        set { rawPendingOpenRouterUsage = newValue; pendingOpenRouterUsageReadScope = String(OpenRouterConnector.currentRevision) }
    }
    private var rawLoadedOnCallShifts: [RootlyShift] = []
    private var loadedOnCallShiftsReadScope: String?
    private var loadedOnCallShifts: [RootlyShift] {
        get { loadedOnCallShiftsReadScope == RootlyConnector.shiftScope ? rawLoadedOnCallShifts : [] }
        set { rawLoadedOnCallShifts = newValue; loadedOnCallShiftsReadScope = RootlyConnector.shiftScope }
    }
    private let sourceSessionStartedAt = Date.now
    private var rawSlackGroupMembership: Bool?
    private var slackGroupMembershipReadScope: String?
    private var slackGroupMembership: Bool? {
        get { slackGroupMembershipReadScope == SlackConnector.membershipScope ? rawSlackGroupMembership : nil }
        set { rawSlackGroupMembership = newValue; slackGroupMembershipReadScope = SlackConnector.membershipScope }
    }

    override func loadView() {
        let background = NSVisualEffectView()
        background.material = .underWindowBackground
        background.blendingMode = .behindWindow
        view = background

        let heading = label("Overview", size: 26, weight: .bold, color: .labelColor)
        pageHeading = heading
        let header = makeHeader(heading: heading)

        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(contentViewportBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )

        let main = vertical([header, scrollView], spacing: 18)
        // The outer vertical stack must stretch its arranged header and
        // scroll view across the main column. Leading alignment left both at
        // their intrinsic width on wide windows, leaving a large blank area
        // to the right and preventing the page frame from using its centered
        // reading-width layout.
        main.alignment = .width
        main.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 28)
        let shell = NSView()
        main.translatesAutoresizingMaskIntoConstraints = false
        shell.addSubview(main)
        NSLayoutConstraint.activate([
            main.leadingAnchor.constraint(equalTo: shell.leadingAnchor, constant: 24),
            main.trailingAnchor.constraint(equalTo: shell.trailingAnchor, constant: -24),
            header.widthAnchor.constraint(equalTo: main.widthAnchor, constant: -28),
            scrollView.widthAnchor.constraint(equalTo: main.widthAnchor, constant: -28),
            main.topAnchor.constraint(equalTo: shell.topAnchor, constant: 26),
            main.bottomAnchor.constraint(equalTo: shell.bottomAnchor, constant: -24),
            scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 300)
        ])
        legacyContent = shell
        overviewRefreshStatus = label("Not checked this session", size: 12, weight: .regular, color: .secondaryLabelColor)
        sourceNotifications.currentFeeds = { [weak self] in try self?.sourceNotificationFeeds() ?? [] }
        sourceNotifications.report = { [weak self] status in
            self?.nativeWorkflow.sourceAlertStatus = status
            self?.localSourceAlertStatusLabel?.stringValue = status
        }
        sourceNotifications.configure()
        nativeWorkflow.sourceAlertReconcile = { [weak self] in self?.sourceNotifications.retryPending() }
        nativeWorkflow.navigate = { [weak self] page in self?.show(page: page, refreshOnEntry: false, preserveNavigation: false) }
        nativeWorkflow.showDashboardWindow = { [weak self] in self?.view.window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
        nativeWorkflow.revealSettingsWindow = { [weak self] in self?.openSettingsWindow() }
        nativeWorkflow.refresh = { [weak self] in self?.nativeWorkflow.notice = nil; self?.refreshOverviewSources() }
        nativeWorkflow.currentTaskDraftContext = { [weak self] in
            guard let self else { throw TaskDraftEvidenceError.changed }; return try self.taskDraftEvidenceState()
        }
        nativeWorkflow.draftPlan = { [weak self] in self?.draftTodayTasksLocally() }
        nativeWorkflow.findSlackTasks = { [weak self] in self?.findTasksFromSlack() }
        nativeWorkflow.recap = { [weak self] in self?.reviewTodayRecap() }
        nativeWorkflow.ask = { [weak self] in self?.askLocalWorkAssistant() }
        nativeWorkflow.readGmailSearch = { query, scope in
            try await GmailConnector.searchAssistantMetadata(text: query.text, window: query.window, expectedScope: scope, through: query.through)
        }
        nativeWorkflow.readSlackMessages = { query, scope in try await SlackConnector.readWorkbench(query,expectedScope:scope) }
        nativeWorkflow.codeReviewChoice = { [weak self] item in self?.currentAssistantGitLabChoices().first { $0.target.url == item.url && $0.target.expectedHead?.lowercased() == item.version.lowercased() } }
        nativeWorkflow.readGitHubCodeReview = { [weak self] item,revision in
            guard let self, let queue = self.latestGitHubQueue, queue.connectionRevision == revision,
                  (queue.items+queue.authoredPRActivity.entries.map(\.request)).contains(where:{ $0.htmlURL == item.url.absoluteString && $0.updatedAt == item.version }) else { throw ProviderReadScopeError.changed }
            return try await GitHubConnection.fetchCodeContext(GitHubCodeTarget(url:item.url,expectedUpdatedAt:item.version),expectedRevision:revision)
        }
        nativeWorkflow.readCodeReview = { try await GitLabConnection.fetchCodeContext($0) }
        nativeWorkflow.slackTaskSources = { [weak self] in self?.currentAssistantSlackTaskSources() ?? [] }
        nativeWorkflow.emailTaskSources = { [weak self] in self?.currentAssistantEmailTaskSources() ?? [] }
        nativeWorkflow.prepareRecoveryIdentity = { try? GoogleCalendarConnector.prepareIdentityNamespace() }
        nativeWorkflow.canRestoreLocalWork = { !MeetingAssistant.shared.active && !MeetingAssistant.shared.busy }
        nativeWorkflow.didRestoreLocalWork = { [weak self] in
            MeetingAssistant.shared.didRestoreLocalWork()
            self?.cancelLocalAssistantRequest()
            self?.pendingLocalAssistantProposals = []
            self?.rebuildLocalAssistantTranscript()
        }
        nativeWorkflow.showMeetingCapture = { MeetingAssistant.shared.present(purpose: .meeting) }
        nativeWorkflow.onWorkbenchChanged = { [weak self] in
            MeetingAssistant.shared.reloadProjects()
            if let self { FollowUpNotifications.shared.reconcile(self.nativeWorkflow.followUpCommitments) }
        }
        nativeWorkflow.performAlertCommand = { [weak self] command in
            guard let self else { throw WorkbenchCommandError.targetChanged }
            return try await self.applyChatAlertCommand(command)
        }
        MeetingAssistant.shared.onTasksChanged = { [weak self] in self?.nativeWorkflow.reloadLocal() }
        MeetingAssistant.shared.onNotesSaved = { [weak self] note, undo in
            self?.nativeWorkflow.meetingNotesUndo = undo
            self?.nativeWorkflow.selectedMeetingNoteID = note.id
            self?.nativeWorkflow.reloadLocal()
        }
        MeetingAssistant.shared.onTaskCaptured = { [weak self] task in
            self?.nativeWorkflow.undoTask = task
            self?.nativeWorkflow.notice = "Notes task added to Today. Undo capture is available."
        }
        nativeWorkflow.refreshOnCall = { [weak self] in self?.refreshOnCallData() }
        nativeWorkflow.chooseRepository = { [weak self] in self?.chooseRepositoryFolder() }
        nativeWorkflow.reviewTaskCleanup = { [weak self] in self?.cleanUpResolvedTasks() }
        nativeWorkflow.rescanUsage = { [weak self] in
            guard let self, !self.nativeWorkflow.usageScanBusy else { return }
            self.nativeWorkflow.usageScanBusy = true
            Task { [weak self] in
                let usage = await Task.detached(priority: .utility) { AIToolScanner.piUsage() }.value
                guard let self else { return }
                self.latestPiUsage = (usage, .now); self.nativeWorkflow.usageScanBusy = false
                self.publishNativeSnapshot()
            }
        }
        nativeWorkflow.rescanInventory = { [weak self] in
            guard let self, !self.nativeWorkflow.inventoryScanBusy else { return }
            self.nativeWorkflow.inventoryScanBusy = true
            let root = self.repositoryRoot
            Task { [weak self] in
                let value = await Task.detached(priority: .utility) { WorkstationSnapshot.load(repositoryRoot: root) }.value
                guard let self else { return }
                self.snapshot = value; self.latestPiUsage = nil; self.nativeWorkflow.inventoryScanBusy = false
                self.publishNativeSnapshot()
            }
        }
        nativeWorkflow.refreshRouter = { [weak self] in self?.refreshOpenRouter() }
        nativeWorkflow.prepareSettingsForm = { [weak self] index in
            guard let self else { return }
            self.selectedConnectionsTab = min(max(index, 0), 2)
            self.hasChosenConnectionsTab = true
            self.show(page: .connections, refreshOnEntry: false, preserveNavigation: self.nativeWorkflow.settingsWindowPresented)
        }
        nativeWorkflow.reviewCalendarIdentity = { [weak self] in self?.reviewCalendarIdentityRepair() }
        nativeWorkflow.discardCalendarIdentityOriginal = { [weak self] in self?.discardPreservedCalendarIdentity() }
        nativeWorkflow.preferencesChanged = { [weak self] in
            guard let self else { return }
            self.configureOverviewAutoRefreshTimer(); self.configureMeetingAttentionTimer()
            self.refreshMeetingsPanel(); self.updateSourceSummary()
            FollowUpNotifications.shared.reconcile(self.nativeWorkflow.followUpCommitments)
            self.sourceNotifications.retryPending()
        }
        nativeWorkflow.joinMeeting = { [weak self] meeting in self?.openCalendarMeeting(meeting) }
        nativeWorkflow.open = { [weak self] url in
            guard let self, url.scheme?.lowercased() == "https", url.user == nil, url.password == nil else { return }
            guard ["GitLab", "GitHub", "Gmail", "Slack", "Rootly"].contains(where: { self.isTrustedTaskEvidence(url, sourceLabel: $0) }) || self.nativeWorkflow.meetings.contains(where: { $0.joinURL == url }) || self.nativeWorkflow.calendarMeetings.contains(where: { $0.joinURL == url }) else { return }
            if let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") {
                NSWorkspace.shared.open([url], withApplicationAt: chrome, configuration: NSWorkspace.OpenConfiguration())
            } else { NSWorkspace.shared.open(url) }
        }
        nativeWorkflow.sensei = { [weak self] item in
            guard let self else { return }
            let sender = NSButton()
            sender.identifier = NSUserInterfaceItemIdentifier(item.url.absoluteString)
            self.runSenseiReview(sender)
        }
        let host = NSHostingController(rootView: NativeWorkflowShell(model: nativeWorkflow, legacyView: shell))
        host.sceneBridgingOptions = [.toolbars, .title]
        addChild(host)
        view = host.view
        show(page: .overview)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidBecomeActiveAfterCalendarSettings(_:)),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )
        observeMacSessionActivation()
        configureMeetingAttentionTimer()
        configureSourceFreshnessTimer()
        configureOverviewAutoRefreshTimer()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if !observesWindowResize, let window = view.window {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidResize(_:)),
                name: NSWindow.didResizeNotification,
                object: window
            )
            observesWindowResize = true
        }
        fitPageToViewport()
        refreshOverviewOnEntryIfEnabled()
        checkForDailyWorkdayPrompt()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        fitPageToViewport()
    }

    @objc private func windowDidResize(_ notification: Notification) {
        // AppKit can deliver the window resize notification before the clip
        // view has its final bounds. Refit on the next main-loop turn so the
        // page document and header use the settled viewport width immediately,
        // without requiring the user to navigate away and back.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scrollView.layoutSubtreeIfNeeded()
            self.fitPageToViewport()
        }
    }

    private func fitPageToViewport() {
        let contentWidth = scrollView.contentView.bounds.width
        updateReviewColumnLayout(for: contentWidth)
        pageDocumentView?.fit(width: contentWidth, minimumHeight: scrollView.contentView.bounds.height)
        let pageWidth = min(max(contentWidth - 48, 320), 1360)
        let inset = max(0, (contentWidth - pageWidth) / 2)
        pageHeaderStack?.edgeInsets = NSEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
    }

    private func updateReviewColumnLayout(for viewportWidth: CGFloat) {
        guard let reviewColumnsStack else { return }
        let pageWidth = min(max(viewportWidth - 48, 320), 1360)
        let useColumns = pageWidth >= 1_040
        reviewColumnsStack.orientation = useColumns ? .horizontal : .vertical
        reviewColumnsStack.alignment = useColumns ? .top : .leading
        reviewColumnsStack.distribution = useColumns ? .fillEqually : .fill
        if reviewColumnsAreWide != useColumns {
            reviewColumnWidthConstraints.forEach { $0.isActive = !useColumns }
            reviewColumnsAreWide = useColumns
        }
    }

    @objc private func contentViewportBoundsDidChange(_ notification: Notification) {
        guard let viewport = notification.object as? NSClipView else { return }
        updateReviewColumnLayout(for: viewport.bounds.width)
        pageDocumentView?.fit(width: viewport.bounds.width, minimumHeight: viewport.bounds.height)
    }

    private func makeHeader(heading: NSTextField) -> NSView {
        let subheading = bodyLabel("A clear view of your day.", size: 13, color: .secondaryLabelColor, lines: 2)
        pageSubheading = subheading
        let sourceSummary = bodyLabel("Local-first · direct source requests", size: 10, color: .secondaryLabelColor, lines: 3)
        sourceSummaryLabel = sourceSummary
        sourceSummary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subheading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = vertical([heading, subheading, sourceSummary], spacing: 4)
        row.edgeInsets = NSEdgeInsets(top: 0, left: 24, bottom: 0, right: 24)
        fillArrangedViewsToWidth(of: row)
        pageHeaderStack = row
        return row
    }

    private func makeSidebar() -> NSView {
        let mark = BrandMarkView()
        mark.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([mark.widthAnchor.constraint(equalToConstant: 38), mark.heightAnchor.constraint(equalToConstant: 38)])
        let brand = horizontal([mark, vertical([label("Work Hub", size: 17, weight: .bold, color: .labelColor), label("LOCAL WORKSPACE", size: 9, weight: .bold, color: .secondaryLabelColor)], spacing: 3)], spacing: 10)
        brand.edgeInsets = NSEdgeInsets(top: 24, left: 18, bottom: 18, right: 12)
        let navLabel = label("WORKSPACE", size: 9, weight: .bold, color: .tertiaryLabelColor)
        navLabel.translatesAutoresizingMaskIntoConstraints = false
        let nav = vertical([], spacing: 3)
        nav.edgeInsets = NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        for page in HubPage.allCases {
            let button = NSButton(title: page.title, target: self, action: #selector(selectNavPage(_:)))
            button.image = sidebarSymbol(page.symbol, label: page.title)
            button.imagePosition = .imageLeading
            button.imageHugsTitle = true
            button.alignment = .left
            button.isBordered = false
            button.setButtonType(.toggle)
            button.controlSize = .regular
            button.font = .systemFont(ofSize: 13, weight: .medium)
            button.tag = page.rawValue
            button.contentTintColor = .secondaryLabelColor
            button.wantsLayer = true
            button.layer?.cornerRadius = 8
            button.heightAnchor.constraint(equalToConstant: 36).isActive = true
            pageButtons[page] = button
            nav.addArrangedSubview(button)
        }
        let footer = vertical([label("ON THIS MAC", size: 9, weight: .bold, color: .controlAccentColor), label("Credentials use Keychain.\nConnected services receive\ndirect requests.", size: 10, weight: .regular, color: .secondaryLabelColor)], spacing: 6)
        footer.edgeInsets = NSEdgeInsets(top: 14, left: 18, bottom: 18, right: 14)
        let column = vertical([brand, navLabel, nav, NSView(), footer], spacing: 10)
        column.alignment = .leading
        column.distribution = .fill
        column.translatesAutoresizingMaskIntoConstraints = false
        nav.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: 12).isActive = true
        nav.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -24).isActive = true
        for button in pageButtons.values {
            button.widthAnchor.constraint(equalTo: nav.widthAnchor).isActive = true
        }
        navLabel.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: 18).isActive = true
        navLabel.trailingAnchor.constraint(lessThanOrEqualTo: column.trailingAnchor, constant: -14).isActive = true
        // Keep the functional navigation layer on macOS's native sidebar
        // material. Content panels below stay on the standard content surface;
        // Liquid Glass is intentionally reserved for controls/navigation.
        let sidebar = NSVisualEffectView()
        sidebar.material = .sidebar
        sidebar.blendingMode = .behindWindow
        sidebar.state = .followsWindowActiveState
        sidebar.addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            column.topAnchor.constraint(equalTo: sidebar.topAnchor),
            column.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor)
        ])
        return sidebar
    }

    @objc private func selectNavPage(_ sender: NSButton) {
        guard let page = HubPage(rawValue: sender.tag) else { return }
        show(page: page)
    }

    func showPage(_ page: HubPage) {
        show(page: page, refreshOnEntry: false, preserveNavigation: false)
    }

    func addTodayTaskFromMenu() {
        guard nativeWorkflow.canOpenSettingsWindow else { nativeWorkflow.notice = "Finish or cancel the open editor before adding another task."; nativeWorkflow.showDashboardWindow(); return }
        nativeWorkflow.editingTask = nil
        nativeWorkflow.captureProjectID = nativeWorkflow.page == .projects ? nativeWorkflow.selectedProjectID : nil
        nativeWorkflow.capturePresented = true
    }

    func openLocalAssistantFromMenu() {
        askLocalWorkAssistant()
    }
    func presentVoiceFromMenu(_ purpose: MeetingAssistant.Purpose) { nativeWorkflow.presentVoice(purpose:purpose) }
    func showSavedNotesFromMenu() {
        guard nativeWorkflow.canOpenSettingsWindow else { nativeWorkflow.notice = "Finish or cancel the open editor before reviewing saved notes."; return }
        nativeWorkflow.reloadLocal(); nativeWorkflow.meetingNotesPresented = true
    }
    func showHelpFromMenu() {
        guard nativeWorkflow.canOpenSettingsWindow else { nativeWorkflow.notice = "Finish or cancel the open editor before opening Help."; return }
        nativeWorkflow.settingsSection = .help; openSettingsWindow()
    }

    func openSettingsWindow() {
        guard nativeWorkflow.settingsWindowPresented || nativeWorkflow.canOpenSettingsWindow else {
            nativeWorkflow.notice = "Finish or cancel the open editor before opening a separate Settings window."
            nativeWorkflow.showDashboardWindow(); return
        }
        if settingsWindowController == nil, let legacyContent { settingsWindowController = WorkHubSettingsWindowController(model: nativeWorkflow, legacyView: legacyContent) }
        settingsWindowController?.present()
    }

    private func show(page: HubPage, refreshOnEntry: Bool = true, preserveNavigation: Bool? = nil) {
        let keepMainPage = preserveNavigation ?? (nativeWorkflow.settingsWindowPresented && page == .connections)
        let isEnteringPage = !keepMainPage && page != currentPage
        if !keepMainPage {
            currentPage = page
            if nativeWorkflow.page != page { nativeWorkflow.page = page }
        }
        if page == .overview || page == .inbox || page == .reviews || page == .projects || page == .calendar || page == .aiUsage {
            publishNativeSnapshot()
            if isEnteringPage && refreshOnEntry { refreshOverviewOnEntryIfEnabled() }
            return
        }
        updateSourceSummary()
        pageHeading?.stringValue = page.title
        pageSubheading?.stringValue = switch page {
        case .overview: "A clear view of your day."
        case .inbox: "Changes that may need you."
        case .projects: "Connected work, context and follow-ups."
        case .calendar: "Your agenda, preparation and local meeting choices."
        case .reviews: "Review requests and conversations that need you."
        case .onCall: "Schedule and membership signals from connected sources."
        case .aiUsage: "CLI sessions, provider limits, and token activity."
        case .connections: "Sources connect directly; credentials stay in Keychain."
        case .workstation: "A local inventory of your development setup."
        }
        for (candidate, button) in pageButtons {
            button.state = candidate == page ? .on : .off
            button.contentTintColor = candidate == page ? .controlAccentColor : .secondaryLabelColor
            button.layer?.backgroundColor = candidate == page ? NSColor.controlAccentColor.withAlphaComponent(0.16).cgColor : NSColor.clear.cgColor
        }
        let content: NSView
        switch page {
        case .overview: content = makeOverview()
        case .inbox: content = makeOverview()
        case .projects, .calendar: content = makeOverview()
        case .reviews: content = makeReviews()
        case .onCall: content = makeOnCall()
        case .aiUsage: content = makeAIUsage()
        case .connections: content = makeConnections()
        case .workstation: content = makeWorkstation()
        }
        content.translatesAutoresizingMaskIntoConstraints = false
        if let stack = content as? NSStackView, stack.orientation == .vertical {
            stack.alignment = .leading
            fillArrangedViewsToWidth(of: stack)
        }
        // NSScrollView's document view needs an explicit measured frame. Relying
        // on an unconstrained NSView to infer its height produced a blank page
        // even though the accessibility tree still contained all controls.
        let document = PageDocumentView(page: content)
        scrollView.documentView = document
        pageDocumentView = document
        document.fit(width: scrollView.contentView.bounds.width, minimumHeight: scrollView.contentView.bounds.height)
        DispatchQueue.main.async { [weak self, weak document] in
            guard let self, let document else { return }
            self.scrollView.contentView.scroll(to: NSPoint(x: 0, y: 0))
            self.scrollView.reflectScrolledClipView(self.scrollView.contentView)
            document.fit(width: self.scrollView.contentView.bounds.width, minimumHeight: self.scrollView.contentView.bounds.height)
            if isEnteringPage && refreshOnEntry { self.refreshOverviewOnEntryIfEnabled() }
            if page == .overview && isEnteringPage { self.checkForDailyWorkdayPrompt() }
        }
    }

    func refreshOverviewFromQuickPanel() {
        nativeWorkflow.notice = nil
        publishNativeSnapshot()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.isRefreshingOverviewSources {
                self.overviewRefreshRequestedWhileBusy = true
            } else {
                self.refreshOverviewSources()
            }
        }
    }

    private func reviewCalendarIdentityRepair() {
        guard !MeetingAssistant.shared.active, !MeetingAssistant.shared.busy else { nativeWorkflow.calendarIdentityRepairStatus = "Stop capture and wait for analysis before repairing Calendar identity."; return }
        var attempted = false
        defer {
            if attempted {
                cancelLocalAssistantRequest(); pendingLocalAssistantProposals = []; rebuildLocalAssistantTranscript()
                localAssistantStatusLabel?.stringValue = "Refresh Calendar and ask again for current evidence; earlier chat remains temporary text."
                publishNativeSnapshot(); refreshMeetingsPanel(); updateSourceSummary()
            }
        }
        do {
            let session = try GoogleCalendarConnector.previewIdentityRepair()
            let alert = NSAlert(); alert.messageText = "Repair Calendar's local identity?"
            alert.informativeText = "Work Hub will preserve the original metadata (\(session.preview.byteCount) bytes), then use account-specific Calendar IDs. Existing tasks, notes and meeting choices remain saved. Unscoped legacy choices stay inactive instead of attaching to an unverified account. Google credentials and permissions are kept. No provider read is started."
            alert.addButton(withTitle: "Preserve original and repair"); alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            guard !MeetingAssistant.shared.active, !MeetingAssistant.shared.busy else { throw LocalWorkRecoveryError.changed }
            attempted = true
            try GoogleCalendarConnector.repairIdentity(session)
            nativeWorkflow.calendarIdentityRepairStatus = "Calendar identity repaired; the original is preserved locally. Refresh Calendar to read the current account. Saved legacy work remains inactive and was not reassigned."
        } catch { nativeWorkflow.calendarIdentityRepairStatus = error.localizedDescription }
    }

    private func discardPreservedCalendarIdentity() {
        do {
            let store = CalendarIdentityRepairStore(identityStore: .applicationStore())
            guard let checksum = try store.preservedChecksum() else { nativeWorkflow.calendarIdentityRepairStatus = "No preserved Calendar identity original is saved."; return }
            let alert = NSAlert(); alert.messageText = "Discard the preserved Calendar identity?"
            alert.informativeText = "This removes only the original metadata kept before repair. Current identity, tasks, notes, meeting choices and Google access are kept. Copy the preserved file first if you need it for diagnosis."
            alert.addButton(withTitle: "Show in Finder"); alert.addButton(withTitle: "Cancel"); alert.addButton(withTitle: "Discard original")
            switch alert.runModal() {
            case .alertFirstButtonReturn: NSWorkspace.shared.activateFileViewerSelecting([store.preservedURL])
            case .alertThirdButtonReturn: try store.discardPreserved(expectedChecksum: checksum); nativeWorkflow.calendarIdentityRepairStatus = "Preserved original discarded; current Calendar identity and work were kept."
            default: break
            }
        } catch { nativeWorkflow.calendarIdentityRepairStatus = error.localizedDescription }
    }

    private func configureOverviewAutoRefreshTimer() {
        overviewAutoRefreshTimer?.invalidate()
        overviewAutoRefreshTimer = nil
        guard overviewAutoRefreshEnabled, !NetworkAccessPolicy.isOfflineOnly else { return }
        let interval = OverviewAutoRefreshPreferences.load().interval
        overviewAutoRefreshTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshOverviewIfVisible() }
        }
    }

    private func configureSourceFreshnessTimer() {
        sourceFreshnessTimer?.invalidate()
        sourceFreshnessTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateSourceSummary()
                self?.updateOpenRouterFreshnessStatus()
                self?.refreshMeetingsPanel()
                self?.sourceNotifications.retryPending()
            }
        }
    }

    private func refreshOverviewOnEntryIfEnabled() {
        guard overviewAutoRefreshEnabled else { return }
        refreshOverviewIfVisible()
    }

    private func refreshOverviewIfVisible() {
        guard !ProcessInfo.processInfo.arguments.contains("--ui-qa"), !NetworkAccessPolicy.isOfflineOnly else { return }
        guard OverviewAutoRefreshPolicy.shouldRefresh(
            isEnabled: overviewAutoRefreshEnabled,
            windowVisible: view.window?.isVisible == true,
            hasConnectedSources: hasConnectedRefreshableSources,
            backgroundEnabled: UserDefaults.standard.bool(forKey: "sourceRefreshInBackground")
        ) else { return }
        if isRefreshingOverviewSources {
            overviewRefreshRequestedWhileBusy = true
            return
        }
        refreshOverviewSources()
    }

    private var overviewAutoRefreshEnabled: Bool {
        OverviewAutoRefreshPreferences.isEnabled()
    }

    @objc private func updateOverviewAutoRefreshPreference(_ sender: NSButton) {
        OverviewAutoRefreshPreferences.setEnabled(sender.state == .on)
        configureOverviewAutoRefreshTimer()
        updateConnectionRefreshDisclosureLabels()
        if sender.state == .on { refreshOverviewIfVisible() }
    }

    @objc private func updateBackgroundRefreshPreference(_ sender: NSButton) {
        UserDefaults.standard.set(sender.state == .on, forKey: "sourceRefreshInBackground")
        configureOverviewAutoRefreshTimer()
        updateConnectionRefreshDisclosureLabels()
        if sender.state == .on { refreshOverviewIfVisible() }
    }

    @objc private func updateOverviewRefreshInterval(_ sender: NSPopUpButton) {
        guard let minutes = sender.selectedItem?.tag else { return }
        OverviewAutoRefreshPreferences(intervalMinutes: minutes).save()
        configureOverviewAutoRefreshTimer()
        updateConnectionRefreshDisclosureLabels()
    }

    private func updateSourceSummary() {
        publishNativeSnapshot()
        // Provider results replace nested stack content asynchronously. Refit
        // after rendering finishes, including when the header is not visible.
        DispatchQueue.main.async { [weak self] in self?.fitPageToViewport() }
        guard let sourceSummaryLabel else { return }
        let connected = [GitLabConnection.account != nil, GitHubConnection.isConnected, SlackConnector.identity != nil,
                         RootlyConnector.identity != nil, OpenRouterConnector.isConnected,
                         GmailConnector.isConnected,
                         MeetingCalendar.isConnected].filter { $0 }.count
        var needsRefresh: [String] = []
        if GitLabConnection.account != nil && needsSourceRefresh(GitLabConnection.lastReviewQueueSuccess) { needsRefresh.append("GitLab") }
        if GitHubConnection.isConnected && needsSourceRefresh(GitHubConnection.lastSuccess) { needsRefresh.append("GitHub") }
        if SlackConnector.identity != nil {
            let needsMembershipRefresh = SlackConnector.selectedGroup != nil && needsSourceRefresh(SlackConnector.lastMembershipSuccess)
            let needsMentionRefresh = !SlackConnector.selectedChannels.isEmpty && needsSourceRefresh(SlackConnector.lastMentionSuccess)
            if needsMembershipRefresh || needsMentionRefresh { needsRefresh.append("Slack") }
        }
        if RootlyConnector.identity != nil {
            let needsShiftRefresh = RootlyConnector.selectedSchedule != nil && needsSourceRefresh(RootlyConnector.lastShiftSuccess)
            let needsIncidentRefresh = RootlyConnector.isActiveIncidentOptIn && needsSourceRefresh(RootlyConnector.lastIncidentSuccess)
            if needsShiftRefresh || needsIncidentRefresh { needsRefresh.append("Rootly") }
        }
        if OpenRouterConnector.isConnected, needsSourceRefresh(OpenRouterConnector.profile?.lastRefreshed) { needsRefresh.append("OpenRouter") }
        if GmailConnector.isConnected, needsSourceRefresh(GmailConnector.lastSuccess) { needsRefresh.append("Gmail") }
        if GoogleCalendarConnector.isConnected, needsSourceRefresh(GoogleCalendarConnector.lastSuccess) { needsRefresh.append("Google Calendar") }
        var configuredLedgerSources = Set<String>()
        if GitLabConnection.account != nil { configuredLedgerSources.insert("GitLab") }
        if GitHubConnection.isConnected { configuredLedgerSources.insert("GitHub") }
        if SlackConnector.identity != nil {
            if SlackConnector.selectedGroup != nil { configuredLedgerSources.insert("Slack membership") }
            if !SlackConnector.selectedChannels.isEmpty { configuredLedgerSources.insert("Slack mentions") }
        }
        if RootlyConnector.identity != nil {
            if RootlyConnector.selectedSchedule != nil { configuredLedgerSources.insert("Rootly") }
            if RootlyConnector.isActiveIncidentOptIn { configuredLedgerSources.insert("Rootly incidents") }
        }
        if OpenRouterConnector.isConnected { configuredLedgerSources.insert("OpenRouter") }
        if GmailConnector.isConnected { configuredLedgerSources.insert("Gmail") }
        if MeetingCalendar.isConnected { configuredLedgerSources.insert(MeetingCalendar.sourceName) }
        let storedLedger = try? SourceSyncLedger.applicationStore().load()
        let latestSync = SourceSyncLedger.connectedRecords(
            forConnectedSources: configuredLedgerSources,
            from: storedLedger ?? []
        )
            .filter(\.requiresAttention)
            .prefix(2)
            .map { record -> String in
                let state = switch record.outcome {
                case .success: "ok"
                case .partial: "partial"
                case .unavailable: "unavailable"
                }
                return "\(record.source) \(state) · \(record.attemptedAt.formatted(date: .omitted, time: .shortened))"
            }
            .joined(separator: " · ")
        let syncSuffix = storedLedger == nil
            ? " · Local refresh history unavailable"
            : (latestSync.isEmpty ? "" : " · Last refresh issue: \(latestSync)")
        if NetworkAccessPolicy.isOfflineOnly {
            sourceSummaryLabel.stringValue = connected == 0
                ? "Offline mode · local data only\(syncSuffix)"
                : "Offline mode · \(connected) connected source(s) paused\(syncSuffix)"
            sourceSummaryLabel.textColor = .systemOrange
        } else if connected == 0 {
            sourceSummaryLabel.stringValue = "Local data only · no accounts connected"
            sourceSummaryLabel.textColor = .secondaryLabelColor
        } else {
            let count = "\(connected) source\(connected == 1 ? "" : "s") connected"
            sourceSummaryLabel.stringValue = needsRefresh.isEmpty
                ? "\(count) · direct provider connections\(syncSuffix)"
                : "\(count) · refresh: \(needsRefresh.joined(separator: ", "))\(syncSuffix)"
            // A fresh prior success does not erase the latest partial or failed
            // attempt. Keep the shared status visually attention-colored until
            // that source reports a complete successful refresh.
            sourceSummaryLabel.textColor = needsRefresh.isEmpty && latestSync.isEmpty && storedLedger != nil
                ? .systemGreen
                : .systemOrange
        }
    }

    private func needsSourceRefresh(_ lastSuccess: Date?) -> Bool {
        SourceFreshness.needsRefresh(
            lastSuccess: lastSuccess,
            staleAfter: ReadOnlySourceRefreshDisclosure.staleAfter(offlineOnly: NetworkAccessPolicy.isOfflineOnly)
        )
    }

    private func makeOverview() -> NSView {
        let refreshButton = button("Refresh connected sources", action: #selector(refreshOverviewSources))
        refreshButton.isEnabled = hasConnectedRefreshableSources && !NetworkAccessPolicy.isOfflineOnly
        overviewRefreshButton = refreshButton
        let refreshStatus = bodyLabel(
            NetworkAccessPolicy.isOfflineOnly
                ? "Offline mode is on. Provider refresh is paused; local tasks, Calendar, inventory, and Pi usage remain available."
                : hasConnectedRefreshableSources
                ? "Refresh connected sources. Google Calendar connects directly; macOS Calendar is read locally."
                : "Connect a source in Connections to enable provider refresh.",
            size: 11, color: .secondaryLabelColor, lines: 2
        )
        overviewRefreshStatus = refreshStatus
        let refreshPanel = vertical([
            horizontal([label("Daily refresh", size: 15, weight: .semibold, color: .labelColor), NSView(), refreshButton], spacing: 10),
            refreshStatus
        ], spacing: 7)
        stylePanel(refreshPanel)
        fillArrangedViewsToWidth(of: refreshPanel)

        let connectedReviewSources = [
            GitLabConnection.account.map { "GitLab · @\($0.username)" },
            GitHubConnection.isConnected ? "GitHub · connected" : nil
        ].compactMap { $0 }
        let reviewsDetail = connectedReviewSources.isEmpty
            ? "GitLab and GitHub are disconnected"
            : connectedReviewSources.joined(separator: " · ") + " · refresh for updates"
        let reviews = statusCard(
            title: "MRs & reviews",
            detail: reviewsDetail,
            symbol: "arrow.triangle.pull",
            color: .systemIndigo,
            actionTitle: connectedReviewSources.isEmpty ? "Set up reviews" : "Open reviews",
            action: connectedReviewSources.isEmpty ? #selector(openConnections) : #selector(openReviews)
        )
        let onCallDetail: String
        if RootlyConnector.identity != nil && SlackConnector.identity != nil { onCallDetail = "Rootly schedule · Slack group cross-check" }
        else if RootlyConnector.identity != nil { onCallDetail = "Rootly connected · Slack cross-check unavailable" }
        else if SlackConnector.identity != nil { onCallDetail = "Slack connected · schedule unavailable" }
        else { onCallDetail = "Connect Rootly for shifts; Slack is optional" }
        let onCall = statusCard(title: "On-call", detail: onCallDetail, symbol: "waveform.path", color: .systemOrange, actionTitle: RootlyConnector.identity == nil ? "Set up sources" : "View schedule", action: RootlyConnector.identity == nil ? #selector(openConnections) : #selector(openOnCall))
        let usageDetail = OpenRouterConnector.isConnected
            ? "OpenRouter connected · Pi sessions stay local"
            : "Pi usage local · OpenRouter not connected"
        let usage = statusCard(title: "AI usage", detail: usageDetail, symbol: "sparkles", color: .systemPurple, actionTitle: "View usage", action: #selector(openAIUsage))
        let cards = horizontal([reviews, onCall, usage], spacing: 12)
        cards.distribution = .fillEqually
        cards.alignment = .top
        equalizeWidths(of: cards)

        let today = makePanel(title: "Review follow-ups", symbol: "bell.badge")
        let gitLabStatus = bodyLabel(
            GitLabConnection.account == nil
                ? "Connect GitLab with read_api to check reviewer replies and pipeline attention."
                : "Refresh connected sources to check the latest reviewer replies and slow or failed pipelines.",
            size: 11, color: .secondaryLabelColor, lines: 2
        )
        overviewGitLabStatus = gitLabStatus
        let gitLabRows = vertical([], spacing: 8)
        overviewGitLabRows = gitLabRows
        let gitLabSecurityStatus = bodyLabel(
            GitLabConnection.account == nil
                ? "Connect GitLab to check security reports for recent MR pipelines."
                : "Security reports have not been checked in this session.",
            size: 11, color: .secondaryLabelColor, lines: 2
        )
        overviewGitLabSecurityStatus = gitLabSecurityStatus
        let gitLabSecurityRows = vertical([], spacing: 8)
        overviewGitLabSecurityRows = gitLabSecurityRows
        let gitHubStatus = bodyLabel(
            GitHubConnection.isConnected
                ? "Refresh to check GitHub requests and new comments on your open PRs."
                : "Connect GitHub to check review requests for you or your teams, plus comments on your open PRs.",
            size: 11, color: .secondaryLabelColor, lines: 3
        )
        overviewGitHubStatus = gitHubStatus
        let gitHubRows = vertical([], spacing: 8)
        overviewGitHubRows = gitHubRows
        today.addArrangedSubview(gitLabStatus)
        today.addArrangedSubview(gitLabRows)
        today.addArrangedSubview(gitLabSecurityStatus)
        today.addArrangedSubview(gitLabSecurityRows)
        today.addArrangedSubview(gitHubStatus)
        today.addArrangedSubview(gitHubRows)
        fillWidth(gitLabStatus, to: today)
        fillWidth(gitLabRows, to: today)
        fillWidth(gitLabSecurityStatus, to: today)
        fillWidth(gitLabSecurityRows, to: today)
        fillWidth(gitHubStatus, to: today)
        fillWidth(gitHubRows, to: today)
        today.addArrangedSubview(horizontal([button("Open MRs & Reviews", action: #selector(openReviews)), NSView()], spacing: 8))
        addInfoRow(to: today, title: RootlyConnector.identity.map { "Rootly · \($0.name)" } ?? "On-call schedule unavailable", detail: RootlyConnector.identity == nil ? "Connect Rootly to load shifts; Slack membership alone is not a schedule." : "Open On-call to refresh the selected schedule and Slack cross-check.", symbol: "calendar.badge.clock")

        let sources = makePanel(title: "Sources", symbol: "point.3.connected.trianglepath.dotted")
        addInfoRow(to: sources, title: "GitLab", detail: GitLabConnection.account == nil ? "Not connected" : "Connected · read-only", symbol: "arrow.triangle.pull")
        addInfoRow(to: sources, title: "GitHub", detail: GitHubConnection.isConnected ? "Connected · review requests for you or your teams" : "Not connected · review requests for you or your teams", symbol: "chevron.left.forwardslash.chevron.right")
        addInfoRow(to: sources, title: "Slack", detail: SlackConnector.identity == nil ? "Not connected" : (SlackConnector.selectedChannels.isEmpty ? "Connected · on-call group membership" : "Connected · group membership and selected-channel mentions"), symbol: "person.3")
        addInfoRow(to: sources, title: "Rootly", detail: RootlyConnector.identity == nil ? "Not connected" : (RootlyConnector.isActiveIncidentOptIn ? "Connected · schedules, shifts, and opted-in incidents" : "Connected · schedules and shifts; incidents off"), symbol: "calendar.badge.clock")
        addInfoRow(to: sources, title: "Gmail", detail: GmailConnector.isConnected ? "Connected · metadata only" : "Not connected", symbol: "envelope.badge")
        addInfoRow(to: sources, title: "AI usage", detail: OpenRouterConnector.isConnected ? "OpenRouter connected · Pi sessions are local" : "Pi sessions local · provider usage unavailable until connected", symbol: "sparkles")

        let panels = horizontal([today, sources], spacing: 14)
        panels.distribution = .fillEqually
        panels.alignment = .top
        equalizeWidths(of: panels)

        let section = horizontal([
            label("Workstation snapshot", size: 16, weight: .semibold, color: .labelColor),
            NSView()
        ], spacing: 10)
        let openButton = NSButton(title: "View details", target: self, action: #selector(openWorkstation))
        openButton.bezelStyle = .rounded
        section.addArrangedSubview(openButton)

        let repositoryAndApps = horizontal([
            repositoryMetric(),
            metric(value: "\(snapshot.applications.count)", title: "apps indexed")
        ], spacing: 10)
        repositoryAndApps.distribution = .fillEqually
        equalizeWidths(of: repositoryAndApps)
        let memoryAndArchitecture = horizontal([
            metric(value: snapshot.memory, title: "memory"),
            metric(value: snapshot.architecture, title: "architecture")
        ], spacing: 10)
        memoryAndArchitecture.distribution = .fillEqually
        equalizeWidths(of: memoryAndArchitecture)
        let metrics = vertical([repositoryAndApps, memoryAndArchitecture], spacing: 10)
        fillArrangedViewsToWidth(of: metrics)

        // Keep the user's daily action list in the first viewport. Meetings
        // and a ranked source briefing follow it so the Overview opens as a
        // work plan, with incoming context close at hand.
        let meetingHost = vertical([makeMeetingsPanel()], spacing: 0)
        fillArrangedViewsToWidth(of: meetingHost)
        meetingsPanelHost = meetingHost
        let stack = vertical([refreshPanel, makeTodayTasksPanel(), makePriorityBriefingPanel(), meetingHost, makeGmailAttentionPanel(), makeSlackMentionsPanel(), cards, panels, section, metrics], spacing: 18)
        if GitLabConnection.account != nil, let latestReviewQueue {
            renderOverviewGitLabAttention(latestReviewQueue)
            if let detail = latestGitLabSecurityDetail {
                renderOverviewGitLabSecurity(latestGitLabSecurityResults, detail: detail)
            }
        }
        if GitHubConnection.isConnected, let latestGitHubQueue {
            renderOverviewGitHubAttention(latestGitHubQueue)
        }
        renderPriorityBriefing()
        return stack
    }

    private func makePriorityBriefingPanel() -> NSView {
        let panel = makePanel(title: "Priority briefing", symbol: "bolt.fill")
        let status = bodyLabel("No source checks loaded yet.", size: 11, color: .secondaryLabelColor, lines: 2)
        let rows = vertical([], spacing: 9)
        overviewBriefingStatus = status
        overviewBriefingRows = rows
        panel.addArrangedSubview(status)
        panel.addArrangedSubview(rows)
        fillWidth(status, to: panel)
        fillWidth(rows, to: panel)
        return panel
    }

    private func briefingSuggestions(limit: Int = 50) -> [LocalTaskSuggestion] {
        var suggestions: [LocalTaskSuggestion] = []
        if let queue = latestReviewQueue,
           let baseURL = GitLabConnection.account.flatMap({ URL(string: $0.baseURL) }) {
            let preferences = GitLabPipelineAttentionPreferences.load()
            for item in queue.mergeRequests {
                let activity = queue.activityByMergeRequestID[item.id]
                let needsReply: Bool
                if case .authorReplied(let needsYourReply) = activity { needsReply = needsYourReply }
                else { needsReply = false }
                suggestions += GitLabTaskSuggester.suggestions(for: GitLabReviewSignal(
                    baseURL: baseURL,
                    mergeRequestID: item.id,
                    reference: item.references?.full ?? "!\(item.iid)",
                    title: item.title,
                    updatedAt: item.updated_at,
                    mergeRequestURL: URL(string: item.web_url),
                    needsYourReply: needsReply,
                    pipeline: item.head_pipeline
                ), queuedAttentionAfter: preferences.queuedDelaySeconds, runningAttentionAfter: preferences.runningDurationSeconds)
            }
            // The authored-MR slice is fetched in the same read-only queue
            // refresh. Include its pipeline signals in Today as well, so a
            // long or failed build on your own MR is not hidden by the fact
            // that it is absent from the reviewer-request list.
            for item in queue.authoredQueue.mergeRequests {
                if case .latestComment(let comment) = queue.authoredQueue.activityByMergeRequestID[item.id],
                   let suggestion = GitLabAuthoredMRTaskSuggester.commentSuggestion(
                    baseURL: baseURL,
                    mergeRequestID: item.id,
                    reference: item.references?.full ?? "!\(item.iid)",
                    comment: comment,
                    mergeRequestURL: URL(string: item.web_url)
                   ) {
                    suggestions.append(suggestion)
                }
                suggestions += GitLabTaskSuggester.pipelineSuggestions(for: GitLabReviewSignal(
                    baseURL: baseURL,
                    mergeRequestID: item.id,
                    reference: item.references?.full ?? "!\(item.iid)",
                    title: item.title,
                    updatedAt: item.updated_at,
                    mergeRequestURL: URL(string: item.web_url),
                    needsYourReply: false,
                    pipeline: item.head_pipeline
                ), queuedAttentionAfter: preferences.queuedDelaySeconds, runningAttentionAfter: preferences.runningDurationSeconds)
            }
        }
        if let results = latestGitLabSecurityResults,
           let account = GitLabConnection.account,
           let baseURL = URL(string: account.baseURL) {
            for result in results {
                guard let findings = result.findings,
                      let pipelineID = result.mergeRequest.head_pipeline?.id else { continue }
                suggestions += findings.compactMap {
                    GitLabSecurityTaskSuggester.suggestion(
                        for: $0,
                        reference: result.mergeRequest.references?.full ?? "!\(result.mergeRequest.iid)",
                        pipelineID: pipelineID,
                        baseURL: baseURL,
                        pipelineURL: result.mergeRequest.head_pipeline?.web_url.flatMap(URL.init(string:))
                    )
                }
            }
        }
        if let queue = latestGitHubQueue {
            suggestions += queue.items.compactMap { item in
                GitHubTaskSuggester.suggestion(for: GitHubReviewTaskSignal(
                    repository: item.repository ?? "",
                    number: item.number,
                    title: item.title,
                    author: item.author.login,
                    updatedAt: item.updatedAt,
                    evidenceURL: item.trustedHTMLURL
                ))
            }
            suggestions += queue.authoredPRActivity.entries.flatMap(GitHubAuthoredPRTaskSuggester.suggestions(for:))
        }
        suggestions += slackMentionSignals.map { signal in
            LocalTaskSuggestion(
                title: "Review Slack mention in #\(signal.channelName)",
                detail: "A recent message mentioned you in this selected public channel.",
                sourceLabel: "Slack",
                sourceKey: signal.sourceKey,
                evidenceURL: signal.channelURL,
                priority: .high, signalAt: signal.timestamp
            )
        }
        suggestions += slackSetuSignals.map { signal in
            LocalTaskSuggestion(
                title: "Review Setu \(signal.category.displayName.lowercased()) in #\(signal.channelName)",
                detail: "\(signal.confidence.rawValue.capitalized) confidence · \(signal.evidence)",
                sourceLabel: "Slack",
                sourceKey: signal.sourceKey,
                evidenceURL: signal.channelURL,
                priority: signal.category.priority, signalAt: signal.timestamp
            )
        }
        suggestions += slackSecuritySignals.map { signal in
            LocalTaskSuggestion(
                title: "Review security signal in #\(signal.channelName)",
                detail: "A selected Slack channel matched a local high-confidence security rule. Open the channel to verify context.",
                sourceLabel: "Slack",
                sourceKey: signal.sourceKey,
                evidenceURL: signal.channelURL,
                priority: .urgent, signalAt: signal.timestamp
            )
        }
        suggestions += GmailAttentionGrouping.conversations(gmailAttentionItems).map { conversation in
            let item = conversation.latest
            return LocalTaskSuggestion(
                title: "Review email: \(item.subject)",
                detail: "From \(item.sender) · received \(item.receivedAt.formatted(date: .abbreviated, time: .shortened))",
                sourceLabel: "Gmail",
                sourceKey: item.sourceKey,
                evidenceURL: item.sourceURL,
                priority: .high,
                signalAt: item.receivedAt
            )
        }
        suggestions += RootlyConnector.currentActiveIncidents.map(RootlyIncidentTaskSuggester.suggestion(for:))
        let annotated = suggestions.map { suggestion in
            LocalTaskSuggestion(
                title: suggestion.title,
                detail: suggestion.detail,
                sourceLabel: suggestion.sourceLabel,
                sourceKey: suggestion.sourceKey,
                evidenceURL: suggestion.evidenceURL,
                priority: suggestion.priority,
                sourceFreshness: priorityBriefingSourceFreshness(suggestion.sourceLabel),
                signalAt: suggestion.signalAt, explicitCategory: suggestion.explicitCategory
            )
        }
        return DailyBriefingRanker.ordered(annotated, limit: limit)
    }

    private func renderPriorityBriefing() {
        publishNativeSnapshot()
        guard let status = overviewBriefingStatus, let rows = overviewBriefingRows else { return }
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        pendingOverviewBriefingSuggestions.removeAll()
        let suggestions = briefingSuggestions()
        let checkedTimes = [
            GitLabConnection.account == nil ? nil : GitLabConnection.lastReviewQueueSuccess,
            GitHubConnection.isConnected ? GitHubConnection.lastSuccess : nil,
            SlackConnector.selectedChannels.isEmpty ? nil : SlackConnector.lastMentionSuccess,
            GmailConnector.isConnected ? GmailConnector.lastSuccess : nil,
            RootlyConnector.isActiveIncidentOptIn ? RootlyConnector.lastIncidentSuccess : nil
        ].compactMap { $0 }
        let hasStaleCheck = checkedTimes.contains { SourceFreshness.isStale(lastSuccess: $0, staleAfter: 15 * 60) }
        let hasUncheckedSource = (GitLabConnection.account != nil && latestReviewQueue == nil) ||
            (GitHubConnection.isConnected && latestGitHubQueue == nil) ||
            (GmailConnector.isConnected && GmailConnector.lastSuccess == nil) ||
            (SlackConnector.identity != nil && !SlackConnector.selectedChannels.isEmpty && SlackConnector.lastMentionSuccess == nil) ||
            (RootlyConnector.isActiveIncidentOptIn && RootlyConnector.lastIncidentSuccess == nil)
        let needsAttention = !priorityBriefingAttentionSources.isEmpty
        let stateColor: NSColor = NetworkAccessPolicy.isOfflineOnly || hasStaleCheck || hasUncheckedSource || needsAttention ? .systemOrange : .secondaryLabelColor
        let attentionNote = priorityBriefingAttentionSources.isEmpty
            ? ""
            : " Needs attention: \(priorityBriefingAttentionSources.sorted().joined(separator: ", "))."
        if !suggestions.isEmpty {
            let freshness = hasStaleCheck || hasUncheckedSource ? " Some connected sources are stale or unchecked; see their timestamps below." : ""
            let visibleCount = min(suggestions.count, 5)
            status.stringValue = NetworkAccessPolicy.isOfflineOnly
                ? "Offline mode · showing last loaded signals, which may be stale · not yet added to Today.\(attentionNote)"
                : "\(suggestions.count) follow-up(s) · top \(visibleCount), urgency first, balanced across sources · Add Today saves locally.\(freshness)\(attentionNote)"
            status.textColor = stateColor
            for suggestion in DailyBriefingRanker.balanced(suggestions, limit: visibleCount) {
                let title = label(suggestion.title, size: 12, weight: .semibold, color: .labelColor)
                title.maximumNumberOfLines = 2
                let sourceDetail = "\(suggestion.taskCategory.displayName) · \(suggestion.sourceLabel) · \(suggestion.detail)"
                let detail = bodyLabel(sourceDetail, size: 10, color: .secondaryLabelColor, lines: 2)
                let freshness = label(suggestion.sourceFreshness ?? priorityBriefingSourceFreshness(suggestion.sourceLabel), size: 9, weight: .regular, color: .tertiaryLabelColor)
                freshness.maximumNumberOfLines = 1
                let content = vertical([title, detail, freshness], spacing: 3)
                let existing = try? dailyTaskStore.task(sourceKey: suggestion.sourceKey)
                let add = button(existing.map { taskStateTitle($0.state) } ?? "Add Today", action: #selector(addPriorityBriefingTask(_:)))
                add.controlSize = .small
                let id = UUID()
                pendingOverviewBriefingSuggestions[id] = suggestion
                add.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
                if existing != nil { add.isEnabled = false }
                let open: NSButton
                if let url = suggestion.evidenceURL {
                    open = button("Open", action: #selector(openPriorityBriefingEvidence(_:)))
                    open.controlSize = .small
                    open.identifier = NSUserInterfaceItemIdentifier(url.absoluteString)
                } else {
                    open = button("Open", action: #selector(openPriorityBriefingEvidence(_:)))
                    open.isEnabled = false
                    open.controlSize = .small
                }
                let actions = horizontal([NSView(), add, open], spacing: 6)
                let row = vertical([content, actions], spacing: 4)
                rows.addArrangedSubview(row)
                fillArrangedViewsToWidth(of: row)
                fillWidth(content, to: row)
                fillWidth(title, to: content)
                fillWidth(detail, to: content)
                fillWidth(freshness, to: content)
                fillWidth(actions, to: row)
                if suggestion.priority.displayLabel != nil {
                    title.stringValue = "\(suggestion.priority.displayLabel ?? "") · \(suggestion.title)"
                    title.textColor = suggestion.priority == .urgent ? .systemRed : .systemOrange
                }
            }
            if suggestions.count > visibleCount {
                rows.addArrangedSubview(bodyLabel("\(suggestions.count - visibleCount) more are in the source panels below.", size: 10, color: .secondaryLabelColor, lines: 1))
            }
        } else if !hasConnectedRefreshableSources {
            status.stringValue = "No work sources connected. Connect only the sources you want in Connections; local Today tasks remain available."
            status.textColor = .secondaryLabelColor
            rows.addArrangedSubview(button("Set up sources", action: #selector(openConnections)))
        } else if hasUncheckedSource {
            status.stringValue = NetworkAccessPolicy.isOfflineOnly
                ? "Offline mode · no loaded source signals to show. Previously fetched provider data is not restored after relaunch."
                : "No source checks loaded yet. Refresh connected sources to build this briefing.\(attentionNote)"
            status.textColor = .systemOrange
        } else {
            status.stringValue = "No follow-ups in the signals currently available in this session. Refresh providers; results are not restored after relaunch. Meeting details are listed separately.\(attentionNote)"
            status.textColor = hasStaleCheck ? .systemOrange : .secondaryLabelColor
            if needsAttention { status.textColor = .systemOrange }
        }
    }

    private func priorityBriefingSourceFreshness(_ source: String) -> String {
        let lastSuccess: Date?
        switch source {
        case "GitLab": lastSuccess = GitLabConnection.lastReviewQueueSuccess
        case "GitHub": lastSuccess = GitHubConnection.lastSuccess
        case "Slack": lastSuccess = SlackConnector.lastMentionSuccess
        case "Gmail": lastSuccess = GmailConnector.lastSuccess
        case "Rootly": lastSuccess = RootlyConnector.lastIncidentSuccess
        default: lastSuccess = nil
        }
        guard let lastSuccess else { return "check time unavailable" }
        let age = lastSuccess.formatted(date: .omitted, time: .shortened)
        let stale = SourceFreshness.isStale(lastSuccess: lastSuccess, staleAfter: 15 * 60)
        return stale ? "last checked \(age) · stale" : "checked \(age)"
    }

    private func taskStateTitle(_ state: DailyTask.State) -> String {
        switch state {
        case .open: "In Today"
        case .completed: "Done"
        case .dismissed: "Dismissed"
        }
    }

    @objc private func addPriorityBriefingTask(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let id = UUID(uuidString: raw),
              let suggestion = pendingOverviewBriefingSuggestions[id] else { return }
        do {
            let result = try dailyTaskStore.addSuggestion(suggestion)
            presentTaskNotice(result.inserted ? "Added the follow-up to Today." : "This follow-up is already in Today.")
            show(page: .overview)
        } catch { presentTaskError(error) }
    }

    @objc private func openPriorityBriefingEvidence(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              url.host != nil,
              url.user == nil, url.password == nil else { return }
        nativeWorkflow.open(url)
    }

    private func currentSourceReadScopes() -> [String: String] {
        ["GitLab": String(GitLabConnection.currentRevision), "GitHub": String(GitHubConnection.currentRevision),
         "Slack mentions": SlackConnector.mentionScope, "Slack membership": SlackConnector.membershipScope,
         "Rootly": RootlyConnector.shiftScope, "Rootly incidents": RootlyConnector.incidentScope,
         "Gmail": GmailConnector.readScope,
         "Google Calendar": String(GoogleCalendarConnector.scopeVersion)+"|"+String(GoogleAccountConnector.generation)+"|"+(GoogleCalendarConnector.currentScopeDigest ?? "none"),
         "Calendar": String(CalendarConnector.isEnabled)+"|"+String(CalendarConnector.hasFullAccess),
         "OpenRouter": String(OpenRouterConnector.currentRevision)]
    }

    private var hasConnectedRefreshableSources: Bool {
        GitLabConnection.account != nil || GitHubConnection.isConnected || SlackConnector.identity != nil || RootlyConnector.identity != nil || OpenRouterConnector.isConnected || GmailConnector.isConnected || (MeetingCalendar.isConnected)
    }

    @objc private func refreshOverviewSources() {
        guard !isRefreshingOverviewSources, let status = overviewRefreshStatus else { return }
        guard !NetworkAccessPolicy.isOfflineOnly else {
            status.stringValue = "Offline mode is on. Provider requests are paused; local tasks, Calendar, inventory, and Pi usage remain available."
            status.textColor = .systemOrange
            return
        }
        guard hasConnectedRefreshableSources else {
            status.stringValue = "Connect a read-only source in Connections before refreshing."
            return
        }
        isRefreshingOverviewSources = true
        publishNativeSnapshot()
        overviewRefreshButton?.isEnabled = false
        status.stringValue = "Refreshing connected sources…"
        status.textColor = .secondaryLabelColor
        let shouldRefreshSlackMentions = SlackConnector.identity != nil && !SlackConnector.selectedChannels.isEmpty && !isRefreshingSlackSignals
        if shouldRefreshSlackMentions { isRefreshingSlackSignals = true }
        updateSlackSignalsRefreshButton()
        let shouldRefreshRootlyShifts = RootlyConnector.identity != nil && RootlyConnector.selectedSchedule != nil && !isRefreshingRootlyShifts
        if shouldRefreshRootlyShifts { isRefreshingRootlyShifts = true; updateOnCallRefreshButton() }
        let shouldRefreshRootlyIncidents = RootlyConnector.identity != nil && RootlyConnector.isActiveIncidentOptIn && !isRefreshingRootlyIncidents
        if shouldRefreshRootlyIncidents { isRefreshingRootlyIncidents = true }
        let shouldRefreshSlackMembership = SlackConnector.identity != nil && SlackConnector.selectedGroup != nil && !isRefreshingSlackMembership
        if shouldRefreshSlackMembership { isRefreshingSlackMembership = true; updateOnCallRefreshButton(); updateSlackMembershipCheckButton() }
        let shouldRefreshGitLab = GitLabConnection.account != nil && !isRefreshingGitLabReviews && !isRefreshingGitLabSecurity
        if shouldRefreshGitLab {
            isRefreshingGitLabReviews = true
            isRefreshingGitLabSecurity = true
            updateGitLabReviewRefreshButton()
            updateGitLabSecurityCheckButton()
        }
        let shouldRefreshGitHub = GitHubConnection.isConnected && !isRefreshingGitHubReviews
        if shouldRefreshGitHub { isRefreshingGitHubReviews = true; updateGitHubReviewRefreshButton() }
        let shouldRefreshGmail = GmailConnector.isConnected && !isRefreshingGmailAttention
        if shouldRefreshGmail { isRefreshingGmailAttention = true; updateGmailRefreshButton() }
        let gmailGeneration = gmailConnectionGeneration
        let gitLabAccountAtRefresh = GitLabConnection.account
        let gitHubAccountAtRefresh = GitHubConnection.account?.connectedAt
        let shouldRefreshOpenRouter = OpenRouterConnector.isConnected && !isRefreshingOpenRouterUsage
        if shouldRefreshOpenRouter { isRefreshingOpenRouterUsage = true; updateOpenRouterRefreshButton() }

        let scopesAtRefresh = currentSourceReadScopes()
        Task {
            let allResults = await withTaskGroup(of: OverviewRefreshResult.self, returning: [OverviewRefreshResult].self) { group in
                if shouldRefreshGitLab {
                    group.addTask {
                        do {
                            let queue = try await GitLabConnection.loadReviewQueue()
                            let partial: String
                            if case .complete = queue.paginationStatus { partial = "" } else { partial = " · partial" }
                            let authoredComments = queue.authoredQueue.activityByMergeRequestID.values.reduce(into: 0) { count, activity in
                                if case .latestComment(let comment) = activity, !comment.isFromSignedInUser { count += 1 }
                            }
                            let authored = queue.authoredQueue.unavailableReason == nil
                                ? " · \(queue.authoredQueue.mergeRequests.count) own MRs · \(authoredComments) comments by others"
                                : " · own MR comments unavailable"
                            let pipelineSelection = GitLabConnection.pipelineSecurityCandidates(queue: queue)
                            let pipelineCandidates = pipelineSelection.items
                            let securityResults: [GitLabPipelineSecurityResult]?
                            let securityDetail: String
                            var securityNeedsAttention = false
                            if pipelineCandidates.isEmpty {
                                securityResults = []
                                let authoredCoverage = queue.authoredQueue.unavailableReason.map { " Authored MR coverage is unavailable: \($0)." }
                                    ?? (queue.authoredQueue.hasMore ? " The authored MR list is partial." : "")
                                securityDetail = "Security coverage unknown · no MR head pipeline IDs were returned.\(authoredCoverage)"
                                securityNeedsAttention = true
                            } else {
                                do {
                                    let reports = try await GitLabConnection.loadPipelineSecurity(queue: queue)
                                    securityResults = reports
                                    let available = reports.filter { $0.findings != nil }
                                    let unavailable = reports.count - available.count
                                    let findingCount = available.reduce(0) { $0 + ($1.findings?.count ?? 0) }
                                    let limited = reports.count < pipelineCandidates.count || pipelineSelection.hasMore || reports.contains(where: \.hasMore) || unavailable > 0
                                    securityDetail = "Security reports · \(available.count) available · \(unavailable) unavailable · \(findingCount) findings in returned pages\(limited ? " · candidate or report coverage is partial" : "") · empty reports do not confirm scan coverage."
                                    securityNeedsAttention = limited
                                } catch {
                                    securityResults = nil
                                    securityDetail = "Security reports unavailable · \(error.localizedDescription) · this is not a zero-findings result."
                                    securityNeedsAttention = true
                                }
                            }
                            let queueIsPartial: Bool
                            if case .complete = queue.paginationStatus { queueIsPartial = false } else { queueIsPartial = true }
                            return OverviewRefreshResult(
                                source: "GitLab",
                                detail: "\(queue.mergeRequests.count) review requests\(authored)\(partial) · \(securityDetail)",
                                successfullyRefreshedAlertSource: "GitLab",
                                gitLabQueue: queue,
                                gitLabSecurityResults: securityResults,
                                gitLabSecurityDetail: securityDetail,
                                isPartial: queueIsPartial || securityNeedsAttention || queue.authoredQueue.unavailableReason != nil,
                                requiresAttention: queueIsPartial || securityNeedsAttention || queue.authoredQueue.unavailableReason != nil
                            )
                        } catch {
                            return OverviewRefreshResult(source: "GitLab", detail: "Unavailable · \(error.localizedDescription)", requiresAttention: true)
                        }
                    }
                } else if GitLabConnection.account != nil {
                    group.addTask { OverviewRefreshResult(source: "GitLab", detail: "A review queue refresh is already running", requiresAttention: true) }
                }
                if shouldRefreshGitHub {
                    group.addTask {
                        do {
                            let queue = try await GitHubConnection.refresh()
                            let authored = queue.authoredPRActivity
                            let latestComments = authored.entries.filter { $0.latestComment != nil }.count
                            let changesRequested = authored.entries.filter { $0.latestReview?.isChangesRequested == true && !$0.reviewListIsPartial }.count
                            let activityPartial = authored.isPartial || authored.entries.contains(where: \.isPartial)
                            let authoredDetail = authored.unavailableReason.map { " · authored PR activity partly unavailable: \($0)" }
                                ?? " · \(authored.entries.count) authored PRs checked · \(latestComments) with comments · \(changesRequested) latest reviews request changes\(activityPartial ? " · partial" : "")"
                            let detail: String
                            if case .partial(let reason) = queue.pagination { detail = "\(queue.items.count) review requests for you or your teams · partial · \(reason)\(authoredDetail)" }
                            else { detail = "\(queue.items.count) review requests for you or your teams\(authoredDetail)" }
                            let queueIsPartial: Bool
                            if case .partial = queue.pagination { queueIsPartial = true } else { queueIsPartial = false }
                            return OverviewRefreshResult(source: "GitHub", detail: detail, successfullyRefreshedAlertSource: "GitHub", gitHubQueue: queue, isPartial: queueIsPartial || activityPartial)
                        } catch { return OverviewRefreshResult(source: "GitHub", detail: "Unavailable · \(error.localizedDescription)", requiresAttention: true) }
                    }
                } else if GitHubConnection.isConnected {
                    group.addTask { OverviewRefreshResult(source: "GitHub", detail: "A GitHub review refresh is already running", requiresAttention: true) }
                }
                if RootlyConnector.identity != nil {
                    if shouldRefreshRootlyShifts {
                        group.addTask {
                            do {
                                let shifts = try await RootlyConnector.loadMyShifts()
                                return OverviewRefreshResult(source: "Rootly", detail: "\(shifts.count) shifts checked", rootlyShifts: shifts)
                            } catch {
                                return OverviewRefreshResult(source: "Rootly", detail: "Unavailable · \(error.localizedDescription)", requiresAttention: true)
                            }
                        }
                    } else if RootlyConnector.selectedSchedule == nil {
                        group.addTask { OverviewRefreshResult(source: "Rootly", detail: "Choose a schedule in Connections", requiresAttention: true) }
                    } else {
                        group.addTask { OverviewRefreshResult(source: "Rootly", detail: "A shifts refresh is already running", requiresAttention: true) }
                    }
                    if shouldRefreshRootlyIncidents {
                        group.addTask {
                            do {
                                let snapshot = try await RootlyConnector.loadActiveIncidents()
                                let partial = snapshot.isPartial ? " · partial; first 300 only" : ""
                                return OverviewRefreshResult(source: "Rootly incidents", detail: "\(snapshot.items.count) active incidents\(partial)", successfullyRefreshedAlertSource: "Rootly", isPartial: snapshot.isPartial)
                            } catch { return OverviewRefreshResult(source: "Rootly incidents", detail: "Unavailable · \(error.localizedDescription)", requiresAttention: true) }
                        }
                    }
                }
                if SlackConnector.identity != nil {
                    if shouldRefreshSlackMembership {
                        group.addTask {
                            do {
                                let member = try await SlackConnector.isCurrentUserInSelectedGroup()
                                return OverviewRefreshResult(source: "Slack membership", detail: member ? "You are listed in the selected group" : "You are not listed in the selected group; check against a current shift", slackMembership: member)
                            } catch {
                                return OverviewRefreshResult(source: "Slack membership", detail: "Unavailable · \(error.localizedDescription)", requiresAttention: true)
                            }
                        }
                    } else if SlackConnector.selectedGroup == nil {
                        group.addTask { OverviewRefreshResult(source: "Slack membership", detail: "Choose an on-call group in Connections", requiresAttention: true) }
                    } else {
                        group.addTask { OverviewRefreshResult(source: "Slack membership", detail: "A membership check is already running", requiresAttention: true) }
                    }
                    if shouldRefreshSlackMentions {
                        group.addTask {
                            do {
                                let result = try await SlackConnector.refreshSelectedMentions()
                                let partial = result.partialChannels > 0 ? " · incomplete history scan in \(result.partialChannels) channel(s)" : ""
                                return OverviewRefreshResult(source: "Slack mentions", detail: "\(result.signals.count) direct mentions · \(result.setuSignals.count) Setu triage signals · \(result.securitySignals.count) security signals · last 24 hours\(partial)", successfullyRefreshedAlertSource: "Slack", slackMentions: result.signals, slackSetuSignals: result.setuSignals, slackSecuritySignals: result.securitySignals, isPartial: result.partialChannels > 0)
                            } catch {
                                return OverviewRefreshResult(source: "Slack mentions", detail: "Unavailable · \(error.localizedDescription)", requiresAttention: true)
                            }
                        }
                    } else if !SlackConnector.selectedChannels.isEmpty {
                        group.addTask { OverviewRefreshResult(source: "Slack mentions", detail: "A mention refresh is already running", requiresAttention: true) }
                    } else {
                        group.addTask { OverviewRefreshResult(source: "Slack mentions", detail: "Select public channels or All joined public channels in Connections", requiresAttention: true) }
                    }
                }
                if shouldRefreshOpenRouter {
                    group.addTask {
                        do {
                            let usage = try await OpenRouterConnector.refresh()
                            let scope = usage.activityRequiresManagementKey ? " · account activity unavailable for this key" : ""
                            return OverviewRefreshResult(source: "OpenRouter", detail: "Usage checked\(scope)", openRouterUsage: usage, requiresAttention: usage.activityRequiresManagementKey)
                        } catch {
                            return OverviewRefreshResult(source: "OpenRouter", detail: "Unavailable · \(error.localizedDescription)", requiresAttention: true)
                        }
                    }
                } else if OpenRouterConnector.isConnected {
                    group.addTask { OverviewRefreshResult(source: "OpenRouter", detail: "A usage refresh is already running", requiresAttention: true) }
                }
                if shouldRefreshGmail {
                    group.addTask {
                        do {
                            let result = try await GmailConnector.refreshImportantUnread()
                            let unavailable = result.unavailableCount > 0 ? " · \(result.unavailableCount) message metadata lookup(s) unavailable (\(result.unavailableReason ?? "reason unavailable"))" : ""
                            let capped = result.isPartial && result.unavailableCount == 0 ? " · first 25 only" : ""
                            return OverviewRefreshResult(source: "Gmail", detail: "\(result.items.count) important unread messages\(unavailable)\(capped)", successfullyRefreshedAlertSource: "Gmail", gmailItems: result.items, isPartial: result.isPartial, requiresAttention: result.isPartial)
                        } catch {
                            return OverviewRefreshResult(source: "Gmail", detail: "Unavailable · \(error.localizedDescription)", requiresAttention: true)
                        }
                    }
                } else if GmailConnector.isConnected {
                    group.addTask { OverviewRefreshResult(source: "Gmail", detail: "A metadata refresh is already running", requiresAttention: true) }
                }
                if GoogleCalendarConnector.isConnected {
                    group.addTask {
                        do {
                            let result = try await GoogleCalendarConnector.refresh()
                            return OverviewRefreshResult(source: "Google Calendar", detail: "\(result.meetings.count) events · primary calendar\(result.isPartial ? " · partial coverage" : "")", isPartial: result.isPartial, requiresAttention: result.isPartial)
                        } catch {
                            return OverviewRefreshResult(source: "Google Calendar", detail: "Unavailable · \(error.localizedDescription)", requiresAttention: true)
                        }
                    }
                } else if MeetingCalendar.isConnected {
                    group.addTask {
                        let count = await MainActor.run { MeetingCalendar.upcomingEvents().count }
                        SourceSyncLedger.recordBestEffort(source: "Calendar", outcome: .success)
                        return OverviewRefreshResult(source: "Calendar", detail: "\(count) events checked locally")
                    }
                }

                var values: [OverviewRefreshResult] = []
                for await result in group { values.append(result) }
                return values.sorted { $0.source.localizedCaseInsensitiveCompare($1.source) == .orderedAscending }
            }

            await MainActor.run {
                let currentScopes = self.currentSourceReadScopes()
                let results = allResults.filter { scopesAtRefresh[$0.source] == currentScopes[$0.source] }
                if results.count != allResults.count { self.nativeWorkflow.notice = "Source selection or account changed. Older refresh results were discarded; refresh the current scope." }
                self.isRefreshingOverviewSources = false
                self.overviewRefreshButton?.isEnabled = self.hasConnectedRefreshableSources && !NetworkAccessPolicy.isOfflineOnly
                if shouldRefreshSlackMentions { self.isRefreshingSlackSignals = false }
                self.updateSlackSignalsRefreshButton()
                if shouldRefreshRootlyShifts { self.isRefreshingRootlyShifts = false }
                self.updateConnectionRefreshDisclosureLabels()
                if let shifts = results.first(where: { $0.rootlyShifts != nil })?.rootlyShifts {
                    self.loadedOnCallShifts = shifts
                    if self.currentPage == .onCall {
                        let checkedAt = RootlyConnector.lastShiftSuccess?.formatted(date: .abbreviated, time: .shortened) ?? Date().formatted(date: .abbreviated, time: .shortened)
                        self.rootlyOnCallStatus.stringValue = "\(self.rootlyStatusText(for: shifts)) · refreshed \(checkedAt)"
                        self.rootlyOnCallStatus.textColor = .labelColor
                        self.renderOnCallShifts(shifts)
                    }
                } else if self.currentPage == .onCall,
                          let result = results.first(where: { $0.source == "Rootly" }),
                          result.detail.hasPrefix("Unavailable") {
                    self.rootlyOnCallStatus.stringValue = "\(result.detail)\(self.lastSourceSuccessDetail(RootlyConnector.lastShiftSuccess))"
                    self.rootlyOnCallStatus.textColor = .systemRed
                }
                if shouldRefreshRootlyIncidents {
                    self.isRefreshingRootlyIncidents = false
                    if let incidentResult = results.first(where: { $0.source == "Rootly incidents" }) {
                        if !RootlyConnector.isActiveIncidentOptIn {
                            self.rootlyIncidentStatus?.stringValue = "Incident context is off. No incident data is fetched."
                            self.rootlyIncidentStatus?.textColor = .secondaryLabelColor
                            self.renderRootlyIncidents([])
                        } else {
                            let staleDetail = RootlyConnector.lastIncidentSuccess.map { " · showing \(RootlyConnector.activeIncidentPartial ? "partial " : "")results from \($0.formatted(date: .abbreviated, time: .shortened)) (stale)" }
                            ?? (RootlyConnector.currentActiveIncidents.isEmpty ? " · no prior successful result" : " · showing stale in-memory results")
                            self.rootlyIncidentStatus?.stringValue = incidentResult.detail.hasPrefix("Unavailable")
                                ? "\(incidentResult.detail)\(staleDetail)"
                                : "Updated \(Date().formatted(date: .abbreviated, time: .shortened)) · \(incidentResult.detail)"
                            self.rootlyIncidentStatus?.textColor = incidentResult.detail.hasPrefix("Unavailable") ? .systemOrange : .secondaryLabelColor
                            if !incidentResult.detail.hasPrefix("Unavailable") {
                                self.hasLoadedRootlyIncidentsThisSession = true
                                self.renderRootlyIncidents(RootlyConnector.currentActiveIncidents)
                            }
                        }
                    }
                }
                if shouldRefreshSlackMembership { self.isRefreshingSlackMembership = false; self.updateSlackMembershipCheckButton() }
                self.refreshLocalAssistantSourceControlStates()
                if let membership = results.first(where: { $0.slackMembership != nil })?.slackMembership {
                    self.slackGroupMembership = membership
                    if self.currentPage == .onCall {
                        let outcome = membership ? "Your Slack account is listed in this group." : "Your Slack account is not listed in this group."
                        let checkedAt = SlackConnector.lastMembershipSuccess?.formatted(date: .abbreviated, time: .shortened) ?? Date().formatted(date: .abbreviated, time: .shortened)
                        self.slackOnCallStatus.stringValue = "\(outcome) · refreshed \(checkedAt)"
                        self.slackOnCallStatus.textColor = membership ? .systemGreen : .secondaryLabelColor
                    }
                } else if self.currentPage == .onCall,
                          let result = results.first(where: { $0.source == "Slack membership" }),
                          result.detail.hasPrefix("Unavailable") {
                    self.slackOnCallStatus.stringValue = "\(result.detail)\(self.lastSourceSuccessDetail(SlackConnector.lastMembershipSuccess))"
                    self.slackOnCallStatus.textColor = .systemRed
                }
                if self.currentPage == .onCall { self.updateOnCallComparison() }
                self.updateOnCallRefreshButton()
                if shouldRefreshGitLab {
                    self.isRefreshingGitLabReviews = false
                    self.isRefreshingGitLabSecurity = false
                    self.updateGitLabReviewRefreshButton()
                    self.updateGitLabSecurityCheckButton()
                    if let queue = results.first(where: { $0.source == "GitLab" })?.gitLabQueue,
                       GitLabConnection.account?.baseURL == gitLabAccountAtRefresh?.baseURL,
                       GitLabConnection.account?.userID == gitLabAccountAtRefresh?.userID,
                       queue.connectionRevision == GitLabConnection.currentRevision,
                       GitLabConnection.account != nil {
                        self.latestReviewQueue = queue
                        let gitLabResult = results.first(where: { $0.source == "GitLab" })
                        self.latestGitLabSecurityResults = gitLabResult?.gitLabSecurityResults
                        self.latestGitLabSecurityDetail = gitLabResult?.gitLabSecurityDetail
                        self.renderOverviewGitLabAttention(queue)
                        if let detail = gitLabResult?.gitLabSecurityDetail {
                            self.renderOverviewGitLabSecurity(gitLabResult?.gitLabSecurityResults, detail: detail)
                        }
                        if self.currentPage == .reviews, self.reviewRows != nil {
                            self.pendingGitLabQueue = queue
                            self.refreshGitLabReviews()
                        }
                    } else if let result = results.first(where: { $0.source == "GitLab" }) {
                        self.overviewGitLabStatus?.stringValue = "GitLab unavailable: \(result.detail). \(self.lastSourceSuccessDetail(GitLabConnection.lastReviewQueueSuccess))"
                        self.overviewGitLabStatus?.textColor = .systemOrange
                        if self.currentPage == .reviews, self.reviewRows != nil {
                            self.reviewStatus.stringValue = "Refresh unavailable: \(result.detail).\(self.lastSourceSuccessDetail(GitLabConnection.lastReviewQueueSuccess))"
                            self.reviewStatus.textColor = .systemOrange
                        }
                        self.overviewGitLabSecurityStatus?.stringValue = self.latestGitLabSecurityDetail == nil
                            ? "Security reports were not checked because the GitLab review queue is unavailable. \(result.detail)"
                            : "GitLab refresh unavailable: \(result.detail) Existing security report rows are from an earlier check and may be stale."
                        self.overviewGitLabSecurityStatus?.textColor = .systemOrange
                    }
                }
                if shouldRefreshGitHub {
                    self.isRefreshingGitHubReviews = false
                    self.updateGitHubReviewRefreshButton()
                }
                if let queue = results.first(where: { $0.source == "GitHub" })?.gitHubQueue,
                   GitHubConnection.account?.connectedAt == gitHubAccountAtRefresh,
                   queue.connectionRevision == GitHubConnection.currentRevision,
                   GitHubConnection.isConnected {
                    self.latestGitHubQueue = queue
                    self.renderOverviewGitHubAttention(queue)
                    if self.currentPage == .reviews, self.reviewRows != nil {
                        self.pendingGitHubQueue = queue
                        self.refreshGitHubReviews()
                    }
                } else if let result = results.first(where: { $0.source == "GitHub" }) {
                    if result.detail.contains("already running") {
                        self.overviewGitHubStatus?.stringValue = "GitHub refresh is already running. Existing follow-ups remain visible."
                        self.overviewGitHubStatus?.textColor = .systemOrange
                    } else {
                        self.overviewGitHubStatus?.stringValue = "GitHub unavailable: \(result.detail). Last successful check: \(GitHubConnection.lastSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "none") · existing rows may be stale."
                        self.overviewGitHubStatus?.textColor = .systemOrange
                    }
                    if self.currentPage == .reviews, self.reviewRows != nil {
                        self.githubReviewStatus?.stringValue = "Refresh unavailable: \(result.detail) · last success \(GitHubConnection.lastSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "none"); existing review rows may be stale."
                        self.githubReviewStatus?.textColor = .systemOrange
                        self.githubAuthoredActivityStatus?.stringValue = "Refresh unavailable · previous open-PR comment metadata may be stale. Last success: \(GitHubConnection.lastSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "none")."
                        self.githubAuthoredActivityStatus?.textColor = .systemOrange
                    }
                }
                let isCurrentGmailGeneration = gmailGeneration == self.gmailConnectionGeneration
                let mayApplyGmailResult = isCurrentGmailGeneration && GmailConnector.isConnected
                if isCurrentGmailGeneration && shouldRefreshGmail { self.isRefreshingGmailAttention = false }
                self.updateGmailRefreshButton()
                if shouldRefreshOpenRouter { self.isRefreshingOpenRouterUsage = false; self.updateOpenRouterRefreshButton() }
                if let usage = results.first(where: { $0.openRouterUsage != nil })?.openRouterUsage {
                    if self.currentPage == .aiUsage { self.setOpenRouterUsage(usage) }
                    else { self.pendingOpenRouterUsage = usage }
                } else if self.currentPage == .aiUsage,
                          let result = results.first(where: { $0.source == "OpenRouter" }),
                          result.detail.hasPrefix("Unavailable") {
                    self.openRouterRefreshError = result.detail
                    self.updateOpenRouterFreshnessStatus()
                }
                if let signals = results.first(where: { $0.slackMentions != nil })?.slackMentions {
                    self.slackMentionSignals = signals
                    self.slackSetuSignals = results.first(where: { $0.slackSetuSignals != nil })?.slackSetuSignals ?? []
                    self.slackSecuritySignals = results.first(where: { $0.slackSecuritySignals != nil })?.slackSecuritySignals ?? []
                    self.hasLoadedSlackSignalsThisSession = true
                    self.renderSlackMentionSignals()
                    self.renderSlackSetuSignals()
                    self.renderSlackSecuritySignals()
                    let checkedAt = SlackConnector.lastMentionSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "just now"
                    let result = results.first(where: { $0.slackMentions != nil })
                    let partialDetail = result?.isPartial == true ? " · Partial: \(result?.detail ?? "some channels were not fully checked")" : ""
                    let setuDetail = SlackConnector.setuSenderID == nil ? "" : " · \(self.slackSetuSignals.count) Setu triage result(s)"
                    self.slackSignalStatus?.stringValue = "Checked selected channels at \(checkedAt) for direct mentions, Setu triage, and security signals in the last 24 hours · \(signals.count) mentions · \(self.slackSecuritySignals.count) security signals\(setuDetail)\(partialDetail). Message text is processed in memory and discarded."
                    self.slackSignalStatus?.textColor = result?.isPartial == true ? .systemOrange : .secondaryLabelColor
                } else if shouldRefreshSlackMentions,
                          let mentionResult = results.first(where: { $0.source == "Slack mentions" }) {
                    self.slackSignalStatus?.stringValue = "Slack refresh failed: \(mentionResult.detail).\(self.slackMentionSuccessDetail())"
                    self.slackSignalStatus?.textColor = .systemOrange
                }
                if mayApplyGmailResult, let items = results.first(where: { $0.gmailItems != nil })?.gmailItems {
                    self.gmailAttentionItems = items
                    self.hasLoadedGmailAttentionThisSession = true
                    self.gmailAttentionIsPartial = results.first(where: { $0.gmailItems != nil })?.isPartial == true
                    self.renderGmailAttentionItems()
                    let result = results.first(where: { $0.gmailItems != nil })
                    let partialDetail = result?.isPartial == true ? " · Partial: \(result?.detail ?? "message limit reached")" : ""
                    self.gmailAttentionStatus?.stringValue = "Checked important unread Inbox metadata · \(items.count) found\(partialDetail) · only sender, subject, and time are shown."
                    self.gmailAttentionStatus?.textColor = result?.isPartial == true ? .systemOrange : .secondaryLabelColor
                } else if mayApplyGmailResult, let result = results.first(where: { $0.source == "Gmail" }) {
                    self.gmailAttentionStatus?.stringValue = "Gmail refresh failed: \(result.detail).\(self.lastSourceSuccessDetail(GmailConnector.lastSuccess))"
                    self.gmailAttentionStatus?.textColor = .systemOrange
                }
                let attentionSources = results.filter(\.requiresAttention).map(\.source)
                self.overviewRefreshStatus?.stringValue = "\(results.count) source checks finished at \(Date().formatted(date: .omitted, time: .shortened))\(attentionSources.isEmpty ? " · up to date" : " · review: \(attentionSources.joined(separator: ", "))"). Details and coverage are shown in each source panel."
                self.overviewRefreshStatus?.toolTip = results.map { "\($0.source): \($0.detail)" }.joined(separator: "\n")
                let hasAttention = results.contains {
                    $0.requiresAttention
                }
                self.priorityBriefingAttentionSources = Set(results.filter(\.requiresAttention).map(\.source))
                self.overviewRefreshStatus?.textColor = hasAttention ? .systemOrange : .secondaryLabelColor
                self.renderPriorityBriefing()
                self.refreshMeetingsPanel()
                self.configureMeetingAttentionTimer()
                self.deliverLocalSourceAlertsAfterRefresh(results: results)
                self.updateSourceSummary()
                if self.overviewRefreshRequestedWhileBusy {
                    self.overviewRefreshRequestedWhileBusy = false
                    self.refreshOverviewIfVisible()
                } else {
                    // On first open, the morning plan prompt is deferred while
                    // this read-only refresh runs. Show it only after the page
                    // reflects the completed results and their freshness state.
                    self.checkForDailyWorkdayPrompt()
                }
            }
        }
    }

    private func deliverLocalSourceAlertsAfterRefresh(results: [OverviewRefreshResult]) {
        guard !WorkHubRuntimeMode.isSourceRun else { return }
        publishNativeSnapshot()
        let sources = Set(results.compactMap(\.successfullyRefreshedAlertSource))
        do { sourceNotifications.observe(try sourceNotificationFeeds(refreshed: sources)) }
        catch { nativeWorkflow.sourceAlertStatus = error.localizedDescription }
        resolvePendingSourceAlert()
    }

    private func renderOverviewGitLabAttention(_ queue: GitLabReviewQueue) {
        guard GitLabConnection.account != nil,
              let status = overviewGitLabStatus,
              let rows = overviewGitLabRows else { return }
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        pendingOverviewGitLabSuggestions.removeAll()
        guard let baseURL = GitLabConnection.account.flatMap({ URL(string: $0.baseURL) }) else { return }
        let preferences = GitLabPipelineAttentionPreferences.load()
        let attentionItems = queue.mergeRequests.flatMap { item -> [(GitLabMergeRequest, LocalTaskSuggestion)] in
            let activity = queue.activityByMergeRequestID[item.id]
            let needsReply: Bool
            if case .authorReplied(let needsYourReply) = activity { needsReply = needsYourReply } else { needsReply = false }
            let suggestions = GitLabTaskSuggester.suggestions(for: GitLabReviewSignal(
                baseURL: baseURL,
                mergeRequestID: item.id,
                reference: item.references?.full ?? "!\(item.iid)",
                title: item.title,
                updatedAt: item.updated_at,
                mergeRequestURL: URL(string: item.web_url),
                needsYourReply: needsReply,
                pipeline: item.head_pipeline
            ), queuedAttentionAfter: preferences.queuedDelaySeconds, runningAttentionAfter: preferences.runningDurationSeconds)
            return suggestions.map { (item, $0) }
        }
        let pageState: String
        if case .complete = queue.paginationStatus { pageState = "" } else { pageState = " · partial queue" }
        let checkedAt = GitLabConnection.lastReviewQueueSuccess
        let isStale = checkedAt.map { SourceFreshness.isStale(lastSuccess: $0, staleAfter: 15 * 60) } ?? true
        let freshness = checkedAt.map { "Last successful check \($0.formatted(date: .abbreviated, time: .shortened))\(isStale ? " · stale" : "")" } ?? "No successful check yet"
        status.stringValue = "\(freshness) · 25 most recently updated assigned MRs · \(attentionItems.count) follow-up signals\(pageState)."
        status.textColor = pageState.isEmpty && !isStale ? .secondaryLabelColor : .systemOrange
        if attentionItems.isEmpty {
            rows.addArrangedSubview(bodyLabel("No author replies needing you or slow/failed pipelines in the checked MRs.", size: 11, color: .secondaryLabelColor, lines: 2))
            return
        }
        for (item, suggestion) in attentionItems.prefix(6) {
            let title = label(suggestion.title, size: 11, weight: .semibold, color: .labelColor)
            title.maximumNumberOfLines = 2
            let detail = bodyLabel("\(item.references?.full ?? "!\(item.iid)") · \(item.title)", size: 10, color: .secondaryLabelColor, lines: 2)
            let stateTask = try? dailyTaskStore.task(sourceKey: suggestion.sourceKey)
            let taskButton: NSButton
            if let stateTask {
                let title: String
                switch stateTask.state {
                case .open: title = "In Today"
                case .completed: title = "Done"
                case .dismissed: title = "Dismissed"
                }
                taskButton = button(title, action: #selector(addOverviewGitLabTask(_:)))
                taskButton.isEnabled = false
            } else {
                taskButton = button("Add Today", action: #selector(addOverviewGitLabTask(_:)))
            }
            let id = UUID()
            pendingOverviewGitLabSuggestions[id] = suggestion
            taskButton.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
            let open = button("Open MR", action: #selector(openGitLabMR(_:)))
            open.identifier = NSUserInterfaceItemIdentifier(item.web_url)
            let actions = horizontal([NSView(), taskButton, open], spacing: 7)
            rows.addArrangedSubview(vertical([vertical([title, detail], spacing: 3), actions], spacing: 5))
        }
        if attentionItems.count > 6 {
            rows.addArrangedSubview(bodyLabel("\(attentionItems.count - 6) more follow-ups are listed in MRs & Reviews.", size: 10, color: .secondaryLabelColor, lines: 1))
        }
    }

    private func renderOverviewGitLabSecurity(_ results: [GitLabPipelineSecurityResult]?, detail: String) {
        guard let status = overviewGitLabSecurityStatus,
              let rows = overviewGitLabSecurityRows else { return }
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        status.stringValue = detail
        let returnedFindings = results?.reduce(0) { $0 + ($1.findings?.count ?? 0) } ?? 0
        let reportCoverageIncomplete = results == nil ||
            results?.isEmpty == true ||
            results?.contains(where: { $0.findings?.isEmpty == true }) == true ||
            results?.contains(where: { $0.findings == nil || $0.hasMore }) == true ||
            detail.localizedCaseInsensitiveContains("unknown") ||
            detail.localizedCaseInsensitiveContains("partial")
        status.textColor = reportCoverageIncomplete || returnedFindings > 0 ? .systemOrange : .secondaryLabelColor
        guard let results else {
            rows.addArrangedSubview(bodyLabel("No findings value is available for this check. A failed or missing report is not an empty report.", size: 10, color: .systemOrange, lines: 2))
            return
        }
        if results.isEmpty {
            rows.addArrangedSubview(bodyLabel("No head pipeline ID was available to check; security coverage is unknown.", size: 10, color: .systemOrange, lines: 2))
            return
        }
        let emptyReports = results.filter { $0.findings?.isEmpty == true }
        for result in results where result.findings == nil {
            let reference = result.mergeRequest.references?.full ?? "!\(result.mergeRequest.iid)"
            rows.addArrangedSubview(bodyLabel("\(reference) · security report unavailable: \(result.unavailableReason ?? "coverage unavailable")", size: 10, color: .systemOrange, lines: 2))
        }
        if !emptyReports.isEmpty {
            rows.addArrangedSubview(bodyLabel("\(emptyReports.count) available report(s) returned no findings; scan coverage remains unverified.", size: 10, color: .secondaryLabelColor, lines: 2))
        }
        guard let baseURL = GitLabConnection.account.flatMap({ URL(string: $0.baseURL) }) else { return }
        let followups: [(GitLabMergeRequest, LocalTaskSuggestion)] = results.flatMap { result in
            guard let pipelineID = result.mergeRequest.head_pipeline?.id,
                  let findings = result.findings else { return [(GitLabMergeRequest, LocalTaskSuggestion)]() }
            return findings.compactMap { finding -> (GitLabMergeRequest, LocalTaskSuggestion)? in
                guard let suggestion = GitLabSecurityTaskSuggester.suggestion(
                    for: finding,
                    reference: result.mergeRequest.references?.full ?? "!\(result.mergeRequest.iid)",
                    pipelineID: pipelineID,
                    baseURL: baseURL,
                    pipelineURL: result.mergeRequest.head_pipeline?.web_url.flatMap(URL.init(string:))
                ) else { return nil }
                return (result.mergeRequest, suggestion)
            }
        }
        let rank: [String: Int] = ["CRITICAL": 0, "HIGH": 1, "MEDIUM": 2, "LOW": 3]
        let ordered = followups.sorted {
            let lhs = rank[$0.1.title.split(separator: " ").dropFirst().first?.uppercased() ?? ""] ?? 4
            let rhs = rank[$1.1.title.split(separator: " ").dropFirst().first?.uppercased() ?? ""] ?? 4
            return lhs == rhs ? $0.1.title.localizedCaseInsensitiveCompare($1.1.title) == .orderedAscending : lhs < rhs
        }
        if ordered.isEmpty, results.contains(where: { $0.findings?.isEmpty == false }) {
            rows.addArrangedSubview(bodyLabel("Returned findings were resolved or marked false positive; no follow-up tasks were proposed.", size: 10, color: .secondaryLabelColor, lines: 2))
        }
        for (_, suggestion) in ordered.prefix(4) {
            let title = label(suggestion.title, size: 11, weight: .semibold, color: .labelColor)
            title.maximumNumberOfLines = 2
            let detailLabel = bodyLabel(suggestion.detail, size: 10, color: .secondaryLabelColor, lines: 2)
            let add = button("Add Today", action: #selector(addOverviewGitLabTask(_:)))
            if let existing = try? dailyTaskStore.task(sourceKey: suggestion.sourceKey) {
                add.title = switch existing.state {
                case .open: "In Today"
                case .completed: "Done"
                case .dismissed: "Dismissed"
                }
                add.isEnabled = false
            }
            let id = UUID()
            add.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
            pendingOverviewGitLabSuggestions[id] = suggestion
            let open = button("Pipeline", action: #selector(openGitLabMR(_:)))
            open.identifier = NSUserInterfaceItemIdentifier(suggestion.evidenceURL?.absoluteString ?? "")
            let actions = horizontal([NSView(), add, open], spacing: 7)
            rows.addArrangedSubview(vertical([vertical([title, detailLabel], spacing: 3), actions], spacing: 5))
        }
        if ordered.count > 4 {
            rows.addArrangedSubview(bodyLabel("\(ordered.count - 4) more eligible findings are listed in MRs & Reviews.", size: 10, color: .secondaryLabelColor, lines: 1))
        }
    }

    @objc private func addOverviewGitLabTask(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let id = UUID(uuidString: raw),
              let suggestion = pendingOverviewGitLabSuggestions[id] else { return }
        do {
            let result = try dailyTaskStore.addSuggestion(suggestion)
            presentTaskNotice(result.inserted ? "Added the GitLab follow-up to Today." : "This GitLab follow-up is already in Today.")
            show(page: .overview)
        } catch { presentTaskError(error) }
    }

    private func renderOverviewGitHubAttention(_ queue: GitHubReviewQueue) {
        guard GitHubConnection.isConnected,
              let status = overviewGitHubStatus,
              let rows = overviewGitHubRows else { return }
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        pendingOverviewGitHubSuggestions.removeAll()
        var suggestions: [LocalTaskSuggestion] = []
        for item in queue.items {
            let repository = item.repository ?? "Repository unavailable"
            if let suggestion = GitHubTaskSuggester.suggestion(for: GitHubReviewTaskSignal(
                repository: repository,
                number: item.number,
                title: item.title,
                author: item.author.login,
                updatedAt: item.updatedAt,
                evidenceURL: item.trustedHTMLURL
            )) { suggestions.append(suggestion) }
        }
        suggestions += queue.authoredPRActivity.entries.flatMap(GitHubAuthoredPRTaskSuggester.suggestions(for:))
        let checkedAt = GitHubConnection.lastSuccess
        let isStale = checkedAt.map { SourceFreshness.isStale(lastSuccess: $0, staleAfter: 15 * 60) } ?? true
        let queuePartial: Bool
        switch queue.pagination {
        case .complete: queuePartial = false
        case .partial: queuePartial = true
        }
        let partial = queuePartial || queue.hasIncompleteSearch || queue.authoredPRActivity.isPartial || queue.authoredPRActivity.unavailableReason != nil
        let freshness = checkedAt.map { "\(isStale ? "Last successful check" : "Checked") \($0.formatted(date: .abbreviated, time: .shortened))\(isStale ? " · stale" : "")" } ?? "No successful check yet"
        let authoredState = queue.authoredPRActivity.unavailableReason.map { " · authored comments unavailable: \($0)" } ?? (queue.authoredPRActivity.isPartial ? " · authored comment scan partial" : "")
        status.stringValue = "\(freshness) · \(queue.items.count) review request(s) for you or your teams · \(suggestions.count) follow-up(s)\(queue.hasIncompleteSearch ? " · incomplete search" : "")\(authoredState)."
        status.textColor = partial || isStale ? .systemOrange : .secondaryLabelColor
        if suggestions.isEmpty {
            rows.addArrangedSubview(bodyLabel("No review requests for you or your teams and no new external comments on your checked open PRs.", size: 11, color: .secondaryLabelColor, lines: 2))
            return
        }
        for suggestion in suggestions.prefix(6) {
            let title = label(suggestion.title, size: 11, weight: .semibold, color: .labelColor)
            title.maximumNumberOfLines = 2
            let detail = bodyLabel(suggestion.detail, size: 10, color: .secondaryLabelColor, lines: 2)
            let existing = try? dailyTaskStore.task(sourceKey: suggestion.sourceKey)
            let add: NSButton
            if let existing {
                let taskState = switch existing.state {
                case .open: "In Today"
                case .completed: "Done"
                case .dismissed: "Dismissed"
                }
                add = button(taskState, action: #selector(addOverviewGitHubTask(_:)))
                add.isEnabled = false
            } else {
                add = button("Add Today", action: #selector(addOverviewGitHubTask(_:)))
            }
            let id = UUID()
            add.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
            pendingOverviewGitHubSuggestions[id] = suggestion
            let open = button("Open PR", action: #selector(openGitHubPR(_:)))
            open.identifier = NSUserInterfaceItemIdentifier(suggestion.evidenceURL?.absoluteString ?? "")
            let actions = horizontal([NSView(), add, open], spacing: 7)
            rows.addArrangedSubview(vertical([vertical([title, detail], spacing: 3), actions], spacing: 5))
        }
        if suggestions.count > 6 {
            rows.addArrangedSubview(bodyLabel("\(suggestions.count - 6) more GitHub follow-ups are listed in MRs & Reviews.", size: 10, color: .secondaryLabelColor, lines: 1))
        }
    }

    @objc private func addOverviewGitHubTask(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let id = UUID(uuidString: raw),
              let suggestion = pendingOverviewGitHubSuggestions[id] else { return }
        do {
            let result = try dailyTaskStore.addSuggestion(suggestion)
            presentTaskNotice(result.inserted ? "Added the GitHub follow-up to Today." : "This GitHub follow-up is already in Today.")
            show(page: .overview)
        } catch { presentTaskError(error) }
    }

    private func makeGmailAttentionPanel() -> NSView {
        let panel = vertical([], spacing: 9)
        let refresh = button("Refresh", action: #selector(refreshGmailAttention))
        gmailRefreshButton = refresh
        refresh.isEnabled = GmailConnector.isConnected && !isRefreshingGmailAttention && !NetworkAccessPolicy.isOfflineOnly
        panel.addArrangedSubview(horizontal([
            label("Important email", size: 17, weight: .semibold, color: .labelColor), NSView(),
            refresh
        ], spacing: 10))
        let status = bodyLabel("", size: 11, color: .secondaryLabelColor, lines: 2)
        let rows = vertical([], spacing: 8)
        gmailAttentionStatus = status
        gmailAttentionRows = rows
        panel.addArrangedSubview(status)
        panel.addArrangedSubview(rows)
        if NetworkAccessPolicy.isOfflineOnly && GmailConnector.isConnected {
            status.stringValue = "Offline mode is on. Gmail requests are paused.\(lastSourceSuccessDetail(GmailConnector.lastSuccess))"
            status.textColor = .systemOrange
            renderGmailAttentionItems()
        } else if GmailConnector.isConnected {
            if let lastSuccess = GmailConnector.lastSuccess {
                let stale = SourceFreshness.isStale(lastSuccess: lastSuccess, staleAfter: 15 * 60) ? " · stale" : ""
                status.stringValue = "Connected · last checked \(lastSuccess.formatted(date: .abbreviated, time: .shortened))\(stale)."
            } else {
                status.stringValue = "Connected · not checked yet. Refresh to check unread important messages."
            }
            renderGmailAttentionItems()
        } else {
            status.stringValue = "Gmail isn’t connected. Work Hub can read important unread Inbox metadata after you connect it."
            panel.addArrangedSubview(button("Set up Gmail", action: #selector(openConnections)))
        }
        panel.addArrangedSubview(bodyLabel("Metadata only: sender, subject, and received time. Work Hub never requests message bodies or snippets.", size: 10, color: .tertiaryLabelColor, lines: 2))
        stylePanel(panel)
        fillArrangedViewsToWidth(of: panel)
        return panel
    }

    private func renderGmailAttentionItems() {
        guard let rows = gmailAttentionRows else { return }
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        guard hasLoadedGmailAttentionThisSession else {
            rows.addArrangedSubview(bodyLabel("Email metadata is not loaded this session. Refresh to check; a saved connection is not an empty Inbox result.", size: 11, color: .secondaryLabelColor, lines: 3))
            return
        }
        guard !gmailAttentionItems.isEmpty else {
            let emptyState = GmailConnector.lastSuccess == nil
                ? "No successful check yet. Refresh to load important unread Inbox metadata."
                : "No important unread Inbox messages were returned on the last successful check."
            rows.addArrangedSubview(bodyLabel(emptyState, size: 11, color: .secondaryLabelColor, lines: 2))
            return
        }
        let conversations = GmailAttentionGrouping.conversations(gmailAttentionItems)
        rows.addArrangedSubview(bodyLabel("\(conversations.count) conversations in \(gmailAttentionItems.count) loaded messages\(gmailAttentionIsPartial ? " · partial Inbox sample" : "") · showing latest \(min(conversations.count, 8))", size: 10, color: gmailAttentionIsPartial ? .systemOrange : .secondaryLabelColor, lines: 3))
        for conversation in conversations.prefix(8) {
            let item = conversation.latest
            let detail = vertical([
                bodyLabel(item.subject, size: 12, color: .labelColor, lines: 2),
                bodyLabel("\(item.sender) · \(item.receivedAt.formatted(date: .abbreviated, time: .shortened))\(conversation.loadedMessageCount > 1 ? " · \(conversation.loadedMessageCount) messages in this sample" : "")", size: 10, color: .secondaryLabelColor, lines: 3)
            ], spacing: 3)
            let existing = try? dailyTaskStore.task(sourceKey: item.sourceKey)
            let stateTitle = existing.map { task -> String in
                switch task.state {
                case .open: "In Today"
                case .completed: "Done"
                case .dismissed: "Dismissed"
                }
            }
            let add = button(stateTitle ?? "Add Today", action: #selector(addGmailTask(_:)))
            add.isEnabled = existing == nil
            let open = button("Open", action: #selector(openGmailMessage(_:)))
            let taskID = UUID()
            add.identifier = NSUserInterfaceItemIdentifier(taskID.uuidString)
            pendingGmailTasks[taskID] = item
            open.identifier = NSUserInterfaceItemIdentifier(item.sourceURL.absoluteString)
            let row = vertical([detail, horizontal([NSView(), add, open], spacing: 7)], spacing: 5)
            fillArrangedViewsToWidth(of: detail)
            fillArrangedViewsToWidth(of: row)
            rows.addArrangedSubview(row)
            fillWidth(row, to: rows)
        }
    }

    @objc private func refreshGmailAttention() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            gmailAttentionStatus?.stringValue = "Offline mode is on. Gmail requests are paused.\(lastSourceSuccessDetail(GmailConnector.lastSuccess))"
            gmailAttentionStatus?.textColor = .systemOrange
            updateGmailRefreshButton()
            return
        }
        guard GmailConnector.isConnected else { show(page: .connections); return }
        guard !isRefreshingGmailAttention else { return }
        guard let status = gmailAttentionStatus else { return }
        isRefreshingGmailAttention = true
        updateGmailRefreshButton()
        status.stringValue = "Refreshing Gmail metadata…"
        let gmailGeneration = gmailConnectionGeneration
        let gmailReadScope = GmailConnector.readScope
        Task {
            do {
                let result = try await GmailConnector.refreshImportantUnread()
                await MainActor.run {
                    guard gmailGeneration == self.gmailConnectionGeneration, gmailReadScope == GmailConnector.readScope, GmailConnector.isConnected else {
                        if gmailGeneration == self.gmailConnectionGeneration { self.isRefreshingGmailAttention = false }
                        self.updateGmailRefreshButton()
                        return
                    }
                    self.gmailAttentionItems = result.items
                    self.hasLoadedGmailAttentionThisSession = true
                    self.gmailAttentionIsPartial = result.isPartial
                    self.renderGmailAttentionItems()
                    let unavailable = result.unavailableCount > 0 ? " · \(result.unavailableCount) message lookup(s) unavailable (\(result.unavailableReason ?? "reason unavailable"))" : ""
                    let capped = result.isPartial && result.unavailableCount == 0 ? " · first 25 only" : ""
                    self.gmailAttentionStatus?.stringValue = "Checked important unread Inbox metadata · \(result.items.count) found\(unavailable)\(capped)."
                    self.gmailAttentionStatus?.textColor = result.isPartial ? .systemOrange : .secondaryLabelColor
                    self.isRefreshingGmailAttention = false
                    self.updateGmailRefreshButton()
                    if result.isPartial { self.priorityBriefingAttentionSources.insert("Gmail") }
                    else { self.priorityBriefingAttentionSources.remove("Gmail") }
                    self.renderPriorityBriefing()
                    self.updateSourceSummary()
                }
            } catch {
                await MainActor.run {
                    guard gmailGeneration == self.gmailConnectionGeneration, gmailReadScope == GmailConnector.readScope, GmailConnector.isConnected else {
                        if gmailGeneration == self.gmailConnectionGeneration { self.isRefreshingGmailAttention = false }
                        self.updateGmailRefreshButton()
                        return
                    }
                    self.gmailAttentionStatus?.stringValue = "Gmail refresh failed: \(error.localizedDescription).\(self.lastSourceSuccessDetail(GmailConnector.lastSuccess))"
                    self.gmailAttentionStatus?.textColor = .systemOrange
                    self.isRefreshingGmailAttention = false
                    self.updateGmailRefreshButton()
                    self.priorityBriefingAttentionSources.insert("Gmail")
                    self.renderPriorityBriefing()
                    self.updateSourceSummary()
                }
            }
        }
    }

    private func updateGmailRefreshButton() {
        gmailRefreshButton?.title = isRefreshingGmailAttention ? "Refreshing…" : "Refresh"
        gmailRefreshButton?.isEnabled = GmailConnector.isConnected && !isRefreshingGmailAttention && !NetworkAccessPolicy.isOfflineOnly
    }

    @objc private func addGmailTask(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let id = UUID(uuidString: raw), let item = pendingGmailTasks[id], gmailAttentionItems.contains(where: { $0.id == item.id }) else { return }
        let suggestion = LocalTaskSuggestion(title: "Review email: \(item.subject)", detail: "From \(item.sender) · received \(item.receivedAt.formatted(date: .abbreviated, time: .shortened))", sourceLabel: "Gmail", sourceKey: item.sourceKey, evidenceURL: item.sourceURL, priority: .high)
        do {
            let result = try dailyTaskStore.addSuggestion(suggestion)
            presentTaskNotice(result.inserted ? "Added the email follow-up to Today." : "This email is already in Today.")
            renderGmailAttentionItems()
        } catch { presentTaskError(error) }
    }

    @objc private func openGmailMessage(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let url = URL(string: raw), url.host == "mail.google.com", url.scheme == "https" else { return }
        NSWorkspace.shared.open(url)
    }

    private func makeSlackMentionsPanel() -> NSView {
        let panel = vertical([], spacing: 9)
        let refresh = button("Refresh", action: #selector(refreshSlackChannelSignals))
        slackSignalsRefreshButton = refresh
        panel.addArrangedSubview(horizontal([
            label("Slack mentions", size: 17, weight: .semibold, color: .labelColor), NSView(),
            refresh
        ], spacing: 10))
        let status = bodyLabel("", size: 11, color: .secondaryLabelColor, lines: 3)
        let rows = vertical([], spacing: 8)
        slackSignalStatus = status
        slackSignalRows = rows
        panel.addArrangedSubview(status)
        panel.addArrangedSubview(rows)
        panel.addArrangedSubview(label("Setu triage", size: 13, weight: .semibold, color: .labelColor))
        let setuStatus = bodyLabel("Optional local classification of one exact sender ID.", size: 10, color: .secondaryLabelColor, lines: 2)
        let setuRows = vertical([], spacing: 8)
        slackSetuStatus = setuStatus
        slackSetuRows = setuRows
        panel.addArrangedSubview(setuStatus)
        panel.addArrangedSubview(setuRows)
        panel.addArrangedSubview(label("Security signals", size: 13, weight: .semibold, color: .labelColor))
        let securityStatus = bodyLabel("Local high-confidence rules scan selected public channels; message text is discarded.", size: 10, color: .secondaryLabelColor, lines: 2)
        let securityRows = vertical([], spacing: 8)
        slackSecurityStatus = securityStatus
        slackSecurityRows = securityRows
        panel.addArrangedSubview(securityStatus)
        panel.addArrangedSubview(securityRows)
        stylePanel(panel)
        fillArrangedViewsToWidth(of: panel)
        if SlackConnector.identity == nil {
            status.stringValue = "Slack isn’t connected. Set up Slack in Connections to enable selected-channel mentions."
        } else if SlackConnector.selectedChannels.isEmpty {
            status.stringValue = "Choose public channels or All joined public channels in Connections. Private channels and DMs are not read."
        } else if NetworkAccessPolicy.isOfflineOnly {
            status.stringValue = "Offline mode is on. Slack requests are paused.\(slackMentionSuccessDetail())"
            status.textColor = .systemOrange
        } else {
            status.stringValue = "Selected public channels are ready to refresh.\(slackMentionSuccessDetail())"
        }
        updateSlackSignalsRefreshButton()
        renderSlackMentionSignals()
        renderSlackSetuSignals()
        renderSlackSecuritySignals()
        return panel
    }

    private func updateSlackSignalsRefreshButton() {
        slackSignalsRefreshButton?.title = isRefreshingSlackSignals ? "Refreshing…" : "Refresh"
        slackSignalsRefreshButton?.isEnabled = !isRefreshingSlackSignals && SlackConnector.identity != nil && !SlackConnector.selectedChannels.isEmpty && !NetworkAccessPolicy.isOfflineOnly
    }

    private func renderSlackMentionSignals() {
        guard let rows = slackSignalRows else { return }
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        pendingSlackSignals.removeAll()
        if !hasLoadedSlackSignalsThisSession {
            let detail: String
            if SlackConnector.identity == nil {
                detail = "Connect Slack in Connections to check selected-channel mentions."
            } else if SlackConnector.selectedChannels.isEmpty {
                detail = "Choose joined public channels or All joined public channels in Connections before checking mentions."
            } else if NetworkAccessPolicy.isOfflineOnly {
                detail = "Offline mode is on; no mention results are loaded in this session."
            } else if let lastSuccess = SlackConnector.lastMentionSuccess {
                detail = "Last successful check was \(lastSuccess.formatted(date: .abbreviated, time: .shortened)); message results are not restored after relaunch. Refresh to load this session’s results."
            } else {
                detail = "No selected-channel mention check has completed in this session. Refresh to check the last 24 hours."
            }
            rows.addArrangedSubview(bodyLabel(detail, size: 10, color: .secondaryLabelColor, lines: 3))
            return
        }
        if slackMentionSignals.isEmpty {
            rows.addArrangedSubview(bodyLabel("No direct mentions were found in the checked window. This covers only selected channels and up to 300 recent messages per channel.", size: 10, color: .secondaryLabelColor, lines: 3))
            return
        }
        for signal in slackMentionSignals {
            let details = vertical([
                label("You were mentioned in #\(signal.channelName)", size: 12, weight: .medium, color: .labelColor),
                bodyLabel("\(signal.timestamp.formatted(date: .abbreviated, time: .shortened)) · message text isn’t stored or shown here", size: 10, color: .secondaryLabelColor, lines: 1)
            ], spacing: 3)
            let row = horizontal([details, NSView()], spacing: 8)
            let open = button("Open Slack", action: #selector(openSlackMentionChannel(_:)))
            open.identifier = NSUserInterfaceItemIdentifier(signal.sourceKey)
            let existing = try? dailyTaskStore.task(sourceKey: signal.sourceKey)
            let stateTitle = existing.map { task -> String in
                switch task.state {
                case .open: "In Today"
                case .completed: "Done"
                case .dismissed: "Dismissed"
                }
            }
            let add = button(stateTitle ?? "Add Today", action: #selector(addSlackMentionTask(_:)))
            add.isEnabled = existing == nil
            add.identifier = NSUserInterfaceItemIdentifier(signal.sourceKey)
            row.addArrangedSubview(open)
            row.addArrangedSubview(add)
            rows.addArrangedSubview(row)
            pendingSlackSignals[signal.sourceKey] = signal
        }
    }

    private func clearSlackSignalSnapshot() {
        slackMentionSignals.removeAll()
        slackSetuSignals.removeAll()
        slackSecuritySignals.removeAll()
        pendingSlackSignals.removeAll()
        pendingSlackSetuSignals.removeAll()
        pendingSlackSecuritySignals.removeAll()
        hasLoadedSlackSignalsThisSession = false
        renderSlackMentionSignals()
        renderSlackSetuSignals()
        renderSlackSecuritySignals()
        renderPriorityBriefing()
    }

    @objc private func refreshSlackChannelSignals() {
        guard !isRefreshingSlackSignals else { return }
        guard !NetworkAccessPolicy.isOfflineOnly else {
            slackSignalStatus?.stringValue = "Offline mode is on. Slack requests are paused.\(slackMentionSuccessDetail())"
            slackSignalStatus?.textColor = .systemOrange
            updateSlackSignalsRefreshButton()
            return
        }
        guard SlackConnector.identity != nil, !SlackConnector.selectedChannels.isEmpty else {
            slackSignalStatus?.stringValue = SlackConnector.identity == nil
                ? "Connect Slack, then choose public channels in Connections."
                : "Choose public channels or All joined public channels in Connections before refreshing."
            return
        }
        isRefreshingSlackSignals = true
        updateSlackSignalsRefreshButton()
        slackSignalStatus?.stringValue = "Reading up to 300 recent messages per selected channel…\(slackMentionSuccessDetail())"
        slackSignalStatus?.textColor = .secondaryLabelColor
        let expectedScope = SlackConnector.mentionScope
        Task {
            do {
                let result = try await SlackConnector.refreshSelectedMentions()
                await MainActor.run {
                    self.isRefreshingSlackSignals = false
                    self.updateSlackSignalsRefreshButton()
                    guard expectedScope == SlackConnector.mentionScope else { return }
                    self.slackMentionSignals = result.signals
                    self.slackSetuSignals = result.setuSignals
                    self.slackSecuritySignals = result.securitySignals
                    self.hasLoadedSlackSignalsThisSession = true
                    let partial = result.partialChannels > 0 ? " · scan incomplete in \(result.partialChannels) channel(s) after missing, repeated, or capped pagination" : ""
                    let checkedAt = SlackConnector.lastMentionSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "just now"
                    let setuDetail = SlackConnector.setuSenderID == nil ? "" : " · \(result.setuSignals.count) Setu triage result(s)"
                    self.slackSignalStatus?.stringValue = "Checked \(result.inspectedChannels) selected channel(s) at \(checkedAt) for direct mentions, Setu triage, and security signals in the last 24 hours · \(result.signals.count) mentions · \(result.securitySignals.count) security signals\(setuDetail)\(partial). Message text is processed in memory and discarded."
                    self.slackSignalStatus?.textColor = result.partialChannels > 0 ? .systemOrange : .secondaryLabelColor
                    self.renderSlackMentionSignals()
                    self.renderSlackSetuSignals()
                    self.renderSlackSecuritySignals()
                    if result.partialChannels > 0 { self.priorityBriefingAttentionSources.insert("Slack mentions") }
                    else { self.priorityBriefingAttentionSources.remove("Slack mentions") }
                    self.renderPriorityBriefing()
                }
            } catch {
                await MainActor.run {
                    self.isRefreshingSlackSignals = false
                    self.updateSlackSignalsRefreshButton()
                    let last = self.slackMentionSuccessDetail()
                    self.slackSignalStatus?.stringValue = "Slack refresh failed: \(error.localizedDescription).\(last)"
                    self.slackSignalStatus?.textColor = .systemRed
                    self.priorityBriefingAttentionSources.insert("Slack mentions")
                    self.renderSlackMentionSignals()
                    self.renderSlackSetuSignals()
                    self.renderSlackSecuritySignals()
                    self.renderPriorityBriefing()
                }
            }
        }
    }

    @objc private func openSlackMentionChannel(_ sender: NSButton) {
        guard let key = sender.identifier?.rawValue, let signal = pendingSlackSignals[key] else { return }
        NSWorkspace.shared.open(signal.channelURL)
    }

    private func renderSlackSetuSignals() {
        guard let rows = slackSetuRows else { return }
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        pendingSlackSetuSignals.removeAll()
        guard SlackConnector.setuSenderID != nil else {
            slackSetuStatus?.stringValue = "Optional. Set an exact Setu user or bot ID in Connections; display-name matching is not used."
            return
        }
        let stale = SlackSignalFreshness.isStale(lastSuccess: SlackConnector.lastMentionSuccess)
        let checked: String
        if hasLoadedSlackSignalsThisSession {
            checked = SlackConnector.lastMentionSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "checked this session"
        } else if let lastSuccess = SlackConnector.lastMentionSuccess {
            checked = "last success \(lastSuccess.formatted(date: .abbreviated, time: .shortened)); results not restored"
        } else {
            checked = "not checked yet"
        }
        slackSetuStatus?.stringValue = "Configured sender · last selected-channel check \(checked)\(stale ? " · stale" : "") · local rules only · message text is discarded."
        if SlackConnector.selectedChannels.isEmpty {
            rows.addArrangedSubview(bodyLabel("Choose joined public channels or All joined public channels in Connections before checking this sender.", size: 10, color: .secondaryLabelColor, lines: 2))
            return
        }
        if !hasLoadedSlackSignalsThisSession {
            rows.addArrangedSubview(bodyLabel("No Setu results are loaded in this session. Message results are not restored after relaunch; refresh selected channels to classify the current bounded window.", size: 10, color: .secondaryLabelColor, lines: 3))
            return
        }
        if slackSetuSignals.isEmpty {
            rows.addArrangedSubview(bodyLabel("No messages from the configured sender matched this checked window. This covers only selected channels and up to 300 recent messages per channel.", size: 10, color: .secondaryLabelColor, lines: 3))
            return
        }
        for signal in slackSetuSignals.prefix(8) {
            let details = vertical([
                label("\(signal.category.displayName) in #\(signal.channelName)", size: 12, weight: .medium, color: .labelColor),
                bodyLabel("\(signal.confidence.rawValue.capitalized) confidence · \(signal.evidence) · \(signal.timestamp.formatted(date: .abbreviated, time: .shortened))", size: 10, color: .secondaryLabelColor, lines: 2)
            ], spacing: 3)
            let row = horizontal([details, NSView()], spacing: 8)
            let open = button("Open Slack", action: #selector(openSlackSetuSignal(_:)))
            open.identifier = NSUserInterfaceItemIdentifier(signal.sourceKey)
            let existing = try? dailyTaskStore.task(sourceKey: signal.sourceKey)
            let stateTitle = existing.map { task -> String in
                switch task.state {
                case .open: "In Today"
                case .completed: "Done"
                case .dismissed: "Dismissed"
                }
            }
            let add = button(stateTitle ?? "Add Today", action: #selector(addSlackSetuTask(_:)))
            add.isEnabled = existing == nil
            add.identifier = NSUserInterfaceItemIdentifier(signal.sourceKey)
            row.addArrangedSubview(open)
            row.addArrangedSubview(add)
            rows.addArrangedSubview(row)
            pendingSlackSetuSignals[signal.sourceKey] = signal
        }
    }

    private func renderSlackSecuritySignals() {
        guard let rows = slackSecurityRows else { return }
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        pendingSlackSecuritySignals.removeAll()
        let stale = SlackSignalFreshness.isStale(lastSuccess: SlackConnector.lastMentionSuccess)
        slackSecurityStatus?.stringValue = "Local rules scan selected public channels · message text discarded · \(stale ? "last check is stale" : "same freshness as Slack mentions")."
        guard hasLoadedSlackSignalsThisSession else {
            rows.addArrangedSubview(bodyLabel(SlackConnector.selectedChannels.isEmpty ? "Choose joined public channels or All joined public channels in Connections." : "No security results loaded this session. Refresh selected channels to scan the bounded 24-hour window.", size: 10, color: .secondaryLabelColor, lines: 2))
            return
        }
        if slackSecuritySignals.isEmpty {
            rows.addArrangedSubview(bodyLabel("No high-confidence security terms matched in the checked window. This is a narrow keyword signal, not a security scan.", size: 10, color: .secondaryLabelColor, lines: 2))
            return
        }
        for signal in slackSecuritySignals.prefix(8) {
            let details = vertical([
                label("Potential security concern in #\(signal.channelName)", size: 12, weight: .medium, color: .labelColor),
                bodyLabel("Open Slack to verify · \(signal.timestamp.formatted(date: .abbreviated, time: .shortened)) · message text isn’t retained", size: 10, color: .secondaryLabelColor, lines: 2)
            ], spacing: 3)
            let row = horizontal([details, NSView()], spacing: 8)
            let open = button("Open Slack", action: #selector(openSlackSecuritySignal(_:)))
            open.identifier = NSUserInterfaceItemIdentifier(signal.sourceKey)
            let existing = try? dailyTaskStore.task(sourceKey: signal.sourceKey)
            let stateTitle = existing.map { task -> String in
                switch task.state {
                case .open: "In Today"
                case .completed: "Done"
                case .dismissed: "Dismissed"
                }
            }
            let add = button(stateTitle ?? "Add Today", action: #selector(addSlackSecurityTask(_:)))
            add.isEnabled = existing == nil
            add.identifier = NSUserInterfaceItemIdentifier(signal.sourceKey)
            row.addArrangedSubview(open)
            row.addArrangedSubview(add)
            rows.addArrangedSubview(row)
            pendingSlackSecuritySignals[signal.sourceKey] = signal
        }
    }

    @objc private func openSlackSecuritySignal(_ sender: NSButton) {
        guard let key = sender.identifier?.rawValue, let signal = pendingSlackSecuritySignals[key] else { return }
        NSWorkspace.shared.open(signal.channelURL)
    }

    @objc private func addSlackSecurityTask(_ sender: NSButton) {
        guard let key = sender.identifier?.rawValue, let signal = pendingSlackSecuritySignals[key] else { return }
        let suggestion = LocalTaskSuggestion(title: "Review security signal in #\(signal.channelName)", detail: "A selected Slack channel matched a local high-confidence security rule. Open the channel to verify context.", sourceLabel: "Slack", sourceKey: signal.sourceKey, evidenceURL: signal.channelURL, priority: .urgent)
        do {
            let result = try dailyTaskStore.addSuggestion(suggestion)
            presentTaskNotice(result.inserted ? "Added the Slack security review to Today." : "This Slack security signal is already in Today.")
            renderSlackSecuritySignals()
            renderPriorityBriefing()
        } catch {
            presentTaskError(error)
        }
    }

    @objc private func openSlackSetuSignal(_ sender: NSButton) {
        guard let key = sender.identifier?.rawValue, let signal = pendingSlackSetuSignals[key] else { return }
        NSWorkspace.shared.open(signal.channelURL)
    }

    @objc private func addSlackSetuTask(_ sender: NSButton) {
        guard let key = sender.identifier?.rawValue, let signal = pendingSlackSetuSignals[key] else { return }
        let suggestion = LocalTaskSuggestion(
            title: "Review Setu \(signal.category.displayName.lowercased()) in #\(signal.channelName)",
            detail: "\(signal.confidence.rawValue.capitalized) confidence · \(signal.evidence)",
            sourceLabel: "Slack",
            sourceKey: signal.sourceKey,
            evidenceURL: signal.channelURL,
            priority: signal.category.priority
        )
        do {
            let result = try dailyTaskStore.addSuggestion(suggestion)
            presentTaskNotice(result.inserted ? "Added the Setu follow-up to Today." : "This Setu follow-up is already in Today.")
            renderSlackSetuSignals()
            renderPriorityBriefing()
        } catch { presentTaskError(error) }
    }

    @objc private func addSlackMentionTask(_ sender: NSButton) {
        guard let key = sender.identifier?.rawValue, let signal = pendingSlackSignals[key] else { return }
        let suggestion = LocalTaskSuggestion(
            title: "Review Slack mention in #\(signal.channelName)",
            detail: "A recent message mentioned you in this selected public channel.",
            sourceLabel: "Slack",
            sourceKey: signal.sourceKey,
            evidenceURL: signal.channelURL,
            priority: .high
        )
        do {
            let result = try dailyTaskStore.addSuggestion(suggestion)
            presentTaskNotice(result.inserted ? "Added the Slack mention to Today." : "This Slack mention is already in Today.")
            renderSlackMentionSignals()
        } catch { presentTaskError(error) }
    }

    private func refreshMeetingsPanel() {
        guard currentPage == .overview, let host = meetingsPanelHost else { return }
        host.arrangedSubviews.forEach { host.removeArrangedSubview($0); $0.removeFromSuperview() }
        host.addArrangedSubview(makeMeetingsPanel())
        fillArrangedViewsToWidth(of: host)
        pageDocumentView?.fit(width: scrollView.contentView.bounds.width, minimumHeight: scrollView.contentView.bounds.height)
    }

    private func makeMeetingsPanel() -> NSView {
        let card = vertical([], spacing: 10)
        let titleRow = horizontal([
            label("Meetings", size: 17, weight: .semibold, color: .labelColor), NSView(),
            label("NEXT 24 HOURS", size: 9, weight: .bold, color: .secondaryLabelColor),
            button("Refresh", action: #selector(refreshCalendarMeetings))
        ], spacing: 10)
        card.addArrangedSubview(titleRow)
        guard MeetingCalendar.isConnected else {
            let status = "Connect Google Calendar directly, or enable the optional macOS Calendar reader in Connections."
            card.addArrangedSubview(bodyLabel(status, size: 12, color: .secondaryLabelColor, lines: 2))
            card.addArrangedSubview(button("Set up Calendar", action: #selector(openConnections)))
            stylePanel(card)
            fillArrangedViewsToWidth(of: card)
            return card
        }
        card.addArrangedSubview(bodyLabel(MeetingCalendar.status, size: 11, color: MeetingCalendar.permitsAttention ? .secondaryLabelColor : .systemOrange, lines: 3))
        guard MeetingCalendar.hasSnapshot else {
            card.addArrangedSubview(bodyLabel("No Google Calendar events loaded on this launch. Choose Refresh to check your schedule.", size: 12, color: .secondaryLabelColor, lines: 3))
            stylePanel(card)
            fillArrangedViewsToWidth(of: card)
            return card
        }
        let now = Date()
        let meetings = MeetingCalendar.upcomingEvents(from: MeetingEventQueryWindow.start(now: now), through: now.addingTimeInterval(24 * 60 * 60))
        if meetings.isEmpty {
            card.addArrangedSubview(bodyLabel(GoogleCalendarConnector.isConnected && !MeetingCalendar.permitsAttention ? "No events in the available snapshot. Refresh to verify the schedule; coverage is stale, partial, or unavailable." : "No upcoming Calendar events in the next 24 hours.", size: 12, color: .secondaryLabelColor, lines: 2))
        } else {
            for meeting in meetings.prefix(8) {
                let state: String
                if meeting.isAllDay {
                    state = "All day · \(meeting.startsAt.formatted(date: .abbreviated, time: .omitted))"
                } else if meeting.startsAt <= now {
                    state = "In progress · started \(meeting.startsAt.formatted(date: .omitted, time: .shortened))"
                } else {
                    state = "\(meeting.startsAt.formatted(date: .abbreviated, time: .shortened)) · \(meeting.startsAt.formatted(.relative(presentation: .named, unitsStyle: .wide)))"
                }
                let timeDetail = meeting.isAllDay
                    ? state
                    : "\(state) · until \(meeting.endsAt.formatted(date: .omitted, time: .shortened))"
                let details = vertical([
                    label(meeting.title, size: 12, weight: .medium, color: .labelColor),
                    bodyLabel(timeDetail, size: 10, color: .secondaryLabelColor, lines: 1)
                ], spacing: 3)
                let row = horizontal([details, NSView()], spacing: 8)
                if !meeting.isAllDay, let url = meeting.joinURL {
                    let join = button("Join", action: #selector(openMeetingLink(_:)))
                    join.identifier = NSUserInterfaceItemIdentifier(url.absoluteString)
                    row.addArrangedSubview(join)
                }
                card.addArrangedSubview(row)
            }
        }
        card.addArrangedSubview(bodyLabel("Work Hub reads event title, time, and direct meeting URL only. Calendar data stays on this Mac.", size: 10, color: .tertiaryLabelColor, lines: 2))
        stylePanel(card)
        fillArrangedViewsToWidth(of: card)
        return card
    }

    @objc private func refreshCalendarMeetings() {
        guard MeetingCalendar.isConnected else { show(page: .connections); return }
        show(page: .overview, refreshOnEntry: false)
        refreshOverviewSources()
    }

    @objc private func openMeetingLink(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let url = URL(string: raw), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil else { return }
        NSWorkspace.shared.open(url)
    }

    private func makeTodayTasksPanel() -> NSView {
        let panel = vertical([], spacing: 10)
        let draftButton = button("Draft with AI", action: #selector(draftTodayTasksLocally))
        let assistantButton = button("Ask local assistant", action: #selector(askLocalWorkAssistant))
        assistantButton.toolTip = "Ask questions using context you select, then review any proposed task actions."
        localAssistantButton = assistantButton
        let clearAssistantButton = button("Clear chat", action: #selector(clearLocalAssistantConversation))
        clearAssistantButton.toolTip = "Clear the temporary on-device conversation. It is never saved to disk."
        clearAssistantButton.isHidden = localAssistantConversation.isEmpty
        clearAssistantButton.setAccessibilityLabel("Clear temporary local assistant conversation")
        localAssistantClearButton = clearAssistantButton
        let detectedDraftRunners = Set(snapshot.aiCommandLineTools.map(\.command))
        let hasPiDraftRunner = detectedDraftRunners.contains("pi")
        let hasAppleDraftModel: Bool
        if #available(macOS 26.0, *) { hasAppleDraftModel = OnDeviceFoundationModelAssistant.isAvailable }
        else { hasAppleDraftModel = false }
        draftButton.isEnabled = hasPiDraftRunner || hasAppleDraftModel
        draftButton.toolTip = draftButton.isEnabled
            ? "Draft with an available on-device model or Pi and local Ollama. Review the exact context and choose which tasks to save."
            : "Enable Apple Intelligence or install Pi CLI and local Ollama to draft tasks locally."
        localTaskDraftButton = draftButton
        let todayIcon = NSImageView(image: NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: "Today") ?? NSImage())
        todayIcon.contentTintColor = .controlAccentColor
        todayIcon.setContentHuggingPriority(.required, for: .horizontal)
        let todayHeading = horizontal([
            todayIcon,
            label("Today", size: 17, weight: .semibold, color: .labelColor)
        ], spacing: 7)
        let titleRow = horizontal([
            todayHeading,
            NSView(),
            label(Date.now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), size: 10, weight: .medium, color: .secondaryLabelColor),
            button("Add task", action: #selector(addDailyTask))
        ], spacing: 10)
        panel.addArrangedSubview(titleRow)
        panel.addArrangedSubview(horizontal([assistantButton, clearAssistantButton, draftButton, NSView()], spacing: 8))

        let rows = vertical([], spacing: 8)
        do {
            let summary = try dailyTaskStore.daySummary()
            let now = Date.now
            let hour = Calendar.current.component(.hour, from: now)
            let isWrapUp = DailyWorkdayPreferences.load().isWrapUp(at: now)
            let statusText: String
            if isWrapUp {
                statusText = "Wrap-up · \(summary.completedTasks.count) done · \(summary.openTasks.count) still open · \(summary.deferredTasks.count) planned for tomorrow"
            } else if hour < 11 {
                statusText = "Morning plan · \(summary.openTasks.count) open · \(summary.overdueTasks.count) carried over · \(summary.completedTasks.count) completed"
            } else {
                statusText = "Today · \(summary.openTasks.count) open · \(summary.completedTasks.count) completed · \(summary.overdueTasks.count) carried over"
            }
            let status = bodyLabel(statusText, size: 11, color: .secondaryLabelColor, lines: 2)
            let recapButton = button(isWrapUp ? "Review day" : "Review", action: #selector(reviewTodayRecap))
            recapButton.controlSize = .small
            recapButton.setAccessibilityLabel(isWrapUp ? "Review today's local work summary" : "Review today's local plan and progress")
            panel.addArrangedSubview(horizontal([status, NSView(), recapButton], spacing: 8))
            if summary.openTaskCategoryCounts.count > 1 {
                let categoryText = summary.openTaskCategoryCounts
                    .map { "\($0.category.displayName) \($0.count)" }
                    .joined(separator: " · ")
                panel.addArrangedSubview(bodyLabel("Open by category · \(categoryText)", size: 10, color: .secondaryLabelColor, lines: 2))
            }
            do {
                let meetings = try meetingActionStore.summary()
                if meetings.total > 0 {
                    let outcomes = [
                        meetings.joined > 0 ? "\(meetings.joined) Join action(s) selected" : nil,
                        meetings.snoozed > 0 ? "\(meetings.snoozed) snoozed" : nil,
                        meetings.dismissed > 0 ? "\(meetings.dismissed) dismissed" : nil,
                        meetings.skipped > 0 ? "\(meetings.skipped) marked skipped" : nil
                    ].compactMap { $0 }.joined(separator: " · ")
                    panel.addArrangedSubview(bodyLabel("Meeting actions today · \(outcomes) · stored locally; Calendar attendance is unchanged", size: 10, color: .secondaryLabelColor, lines: 2))
                }
            } catch {
                panel.addArrangedSubview(bodyLabel("Local meeting actions are unavailable: \(error.localizedDescription)", size: 10, color: .systemRed, lines: 2))
            }

            if !summary.overdueTasks.isEmpty {
                rows.addArrangedSubview(label("Overdue · \(summary.overdueTasks.count)", size: 11, weight: .semibold, color: .systemOrange))
                for task in summary.overdueTasks { rows.addArrangedSubview(makeDailyTaskRow(task)) }
            }
            let overdueIDs = Set(summary.overdueTasks.map(\.id))
            let dueTodayTasks = summary.openTasks.filter { !overdueIDs.contains($0.id) }
            if !dueTodayTasks.isEmpty {
                rows.addArrangedSubview(label("Due today · \(dueTodayTasks.count)", size: 11, weight: .semibold, color: .secondaryLabelColor))
                for task in dueTodayTasks { rows.addArrangedSubview(makeDailyTaskRow(task)) }
            }
            if !summary.completedTasks.isEmpty {
                rows.addArrangedSubview(label("Completed today · \(summary.completedTasks.count)", size: 11, weight: .semibold, color: .secondaryLabelColor))
                for task in summary.completedTasks { rows.addArrangedSubview(makeDailyTaskRow(task)) }
            }
            if !summary.deferredTasks.isEmpty {
                rows.addArrangedSubview(label("Tomorrow · \(summary.deferredTasks.count)", size: 11, weight: .semibold, color: .secondaryLabelColor))
                for task in summary.deferredTasks { rows.addArrangedSubview(makeDailyTaskRow(task)) }
            }
            let upcoming = try dailyTaskStore.upcomingTasks(within: 7).filter {
                !Calendar.current.isDate($0.scheduledFor, inSameDayAs: Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now)) ?? .now)
            }
            if !upcoming.isEmpty {
                rows.addArrangedSubview(label("Coming up · \(upcoming.count) · next 7 days", size: 11, weight: .semibold, color: .secondaryLabelColor))
                for task in upcoming { rows.addArrangedSubview(makeDailyTaskRow(task)) }
            }
        } catch {
            panel.addArrangedSubview(bodyLabel("Today’s task list is stored on this Mac, but Work Hub couldn’t read it.", size: 11, color: .secondaryLabelColor, lines: 2))
            rows.addArrangedSubview(bodyLabel("Couldn’t load the local task list: \(error.localizedDescription)", size: 11, color: .systemRed, lines: 3))
        }

        if rows.arrangedSubviews.isEmpty {
            let emptyMessage = bodyLabel("Nothing on your list yet. Add a task, or review connected sources for something to follow up.", size: 12, color: .secondaryLabelColor, lines: 3)
            let draftPrerequisite = draftButton.isEnabled
                ? "Draft with an available on-device model or Pi + Ollama. Review the exact context before generation."
                : "Enable Apple Intelligence or install Pi CLI with local Ollama to draft tasks locally."
            let reviewSources = button("Open MRs & Reviews", action: #selector(openReviews))
            reviewSources.controlSize = .small
            rows.addArrangedSubview(emptyMessage)
            rows.addArrangedSubview(bodyLabel(draftPrerequisite, size: 10, color: .secondaryLabelColor, lines: 2))
            rows.addArrangedSubview(reviewSources)
        }
        panel.addArrangedSubview(rows)
        styleFocusPanel(panel)
        fillArrangedViewsToWidth(of: panel)
        fillArrangedViewsToWidth(of: rows)
        return panel
    }

    @objc private func askLocalWorkAssistant() {
        if let window = localAssistantWindow, localAssistantReadTask != nil || localAssistantInferenceTask != nil {
            window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return
        }
        ensureLocalAssistantWindow()
        NSApp.activate(ignoringOtherApps:true)
        localAssistantWindow?.makeFirstResponder(localAssistantQuestionField)
        guard localAssistantDiscoveryTask == nil else { return }
        let discoveryMessage = "Ready for your question. Checking local models in the background; local task commands are available."
        localAssistantStatusLabel?.stringValue = discoveryMessage
        localAssistantButton?.isEnabled = false
        localAssistantDiscoveryTask = Task { [weak self] in
            defer { self?.localAssistantDiscoveryTask = nil }
            var options: [(title: String, identifier: String)] = []
            // Prefer the installed open local model for conversation when one
            // is available. Apple Intelligence remains a selectable fallback;
            // both stay on-device, and the user can change this per chat.
            do { options += try await LocalOllamaModelCatalog.load().map { ("Ollama · \($0)", "ollama:\($0)") } }
            catch { /* Local commands remain available without a model. */ }
            if #available(macOS 26.0, *), OnDeviceFoundationModelAssistant.isAvailable {
                options.append(("Apple Intelligence · on-device", OnDeviceFoundationModelAssistant.modelIdentifier))
            }
            await MainActor.run {
                guard let self else { return }
                self.localAssistantButton?.isEnabled = true
                guard self.localAssistantReadTask == nil, self.localAssistantInferenceTask == nil else { return }
                // Task/project commands work without a language model. Open
                // the same chat and explain the read-answer prerequisite there.
                self.localAssistantModels = options
                self.refreshLocalAssistantSourceControlStates()
                let previousModel = self.localAssistantModelPicker?.selectedItem?.representedObject as? String
                self.localAssistantModelPicker?.removeAllItems()
                for model in options {
                    self.localAssistantModelPicker?.addItem(withTitle: model.title)
                    self.localAssistantModelPicker?.lastItem?.representedObject = model.identifier
                }
                if let previousModel, let index = options.firstIndex(where: { $0.identifier == previousModel }) { self.localAssistantModelPicker?.selectItem(at: index) }
                if options.isEmpty { self.localAssistantModelPicker?.addItem(withTitle: "Local commands ready · Ask checks the model connection again") }
                self.updateLocalAssistantContextSummary()
                if self.localAssistantStatusLabel?.stringValue == discoveryMessage {
                    self.localAssistantStatusLabel?.stringValue = options.isEmpty ? "Local task commands are ready. No conversational model is available yet; Ask checks again." : "Ready for your question. Review source context whenever you need it."
                }
            }
        }
    }

    private func cancelLocalAssistantRequest() {
        clearLocalAssistantFeedback()
        if localAssistantSlackReadRunning { localAssistantSlackReadStatus?.stringValue = "Slack read stopped. No new sample was accepted; choose Read again."; localAssistantSlackReadRunning = false }
        if localAssistantEmailSearchRunning { localAssistantEmailSearchStatus?.stringValue = "Search stopped. No new result was accepted; choose Find emails to start again."; localAssistantEmailSearchRunning = false }
        _ = localAssistantQuestionRevision.beginReplacement()
        localAssistantReadTask?.cancel(); localAssistantReadTask = nil
        localAssistantInferenceTask?.cancel(); localAssistantInferenceTask = nil
        localAssistantButton?.isEnabled = true; localAssistantSendButton?.isEnabled = true
        refreshLocalAssistantRequestControls()
    }

    private func refreshLocalAssistantRequestControls() {
        let idle = localAssistantReadTask == nil && localAssistantInferenceTask == nil
        localAssistantSlackChannelsButton?.isEnabled = idle && SlackConnector.workbenchReadScope(.publicChannels) != nil
        localAssistantSlackDMsButton?.isEnabled = idle && SlackConnector.workbenchReadScope(.privateDMs) != nil
        localAssistantStopButton?.isEnabled = localAssistantReadTask != nil || localAssistantInferenceTask != nil
        localAssistantEmailSearchButton?.title = localAssistantEmailSearchRunning ? "Finding…" : "Find emails"
        localAssistantEmailSearchButton?.isEnabled = GmailConnector.isConnected && GmailConnector.hasAssistantContentAccess && localAssistantReadTask == nil && localAssistantInferenceTask == nil
    }

    @objc private func stopLocalAssistantRequest() {
        cancelLocalAssistantRequest()
        localAssistantStatusLabel?.stringValue = "Stopped. Started requests may finish transport; later reads and their results are discarded."
    }

    @objc private func localAssistantSelectionChanged() {
        localAssistantEmailCaptureRevision = UUID(); localAssistantSlackCaptureRevision = UUID()
        updateLocalAssistantEmailScopeAvailability()
        refreshLocalAssistantSourceControlStates()
        guard localAssistantReadTask != nil || localAssistantInferenceTask != nil else { return }
        cancelLocalAssistantRequest()
        localAssistantStatusLabel?.stringValue = "Selection changed; the pending question was stopped. Ask again to review the new context."
    }

    @objc private func clearLocalAssistantConversation() {
        cancelLocalAssistantRequest()
        localAssistantSlackReadSession = nil; localAssistantSlackCaptureRevision = UUID()
        refreshLocalAssistantSourceControlStates()
        clearLocalAssistantFeedback()
        localAssistantConversation.removeAll(keepingCapacity: false)
        pendingLocalAssistantProposals.removeAll()
        lastWorkbenchTargetID = nil; lastWorkbenchProjectID = nil
        localAssistantButton?.title = "Ask local assistant"
        localAssistantClearButton?.isHidden = true
        localAssistantTranscript?.arrangedSubviews.forEach { view in
            localAssistantTranscript?.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        addLocalAssistantEmptyState()
        localAssistantStatusLabel?.stringValue = "Temporary chat cleared. Nothing is saved to disk."
    }

    private func ensureLocalAssistantWindow() {
        if let localAssistantWindow {
            localAssistantWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 680),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        // This controller keeps the window in a strong Swift property and
        // reuses it after the user closes it. NSWindow otherwise releases
        // itself on close, leaving that stored reference unsafe to unwrap.
        window.isReleasedWhenClosed = false
        window.title = "Work Hub Assistant"
        window.minSize = NSSize(width: 660, height: 630)

        let content = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        let heading = NSTextField(labelWithString: "Ask Work Hub")
        heading.font = .systemFont(ofSize: 19, weight: .semibold)
        let disclosure = bodyLabel("Local model · selected sources only · temporary chat held in memory", size: 11, color: .secondaryLabelColor, lines: 1)

        let modelPicker = NSPopUpButton()
        for model in localAssistantModels {
            modelPicker.addItem(withTitle: model.title)
            modelPicker.lastItem?.representedObject = model.identifier
        }
        modelPicker.setAccessibilityLabel("Local assistant model")
        localAssistantModelPicker = modelPicker

        let tasks = NSButton(checkboxWithTitle: "Local work", target: nil, action: nil)
        tasks.state = .on
        tasks.toolTip = "Your local tasks, projects, follow-ups and explicitly saved reviewed meeting notes."
        localAssistantTasksToggle = tasks
        let email = NSButton(checkboxWithTitle: "Gmail metadata", target: nil, action: nil)
        localAssistantGmailToggle = email
        let slack = NSButton(checkboxWithTitle: "Selected Slack messages", target: nil, action: nil)
        localAssistantSlackToggle = slack
        let privateSlack = NSButton(checkboxWithTitle: "Selected DMs", target: nil, action: nil)
        localAssistantPrivateSlackToggle = privateSlack
        let privateSetup = button("Private Slack settings…", action: #selector(showPrivateSlackSettings))
        let privateRow = horizontal([privateSlack, privateSetup, NSView()], spacing: 10)
        let slackWindow = NSPopUpButton()
        for window in SlackAssistantWindow.allCases { slackWindow.addItem(withTitle: window.title); slackWindow.lastItem?.representedObject = window.rawValue }
        slackWindow.setAccessibilityLabel("Time window for selected public Slack and private DM reads")
        slackWindow.widthAnchor.constraint(lessThanOrEqualToConstant: 320).isActive = true
        localAssistantSlackWindowPicker = slackWindow
        let slackWindowRow = horizontal([NSTextField(labelWithString: "Slack window"), slackWindow, NSView()], spacing: 10)
        let slackChannelsRead = button("Read selected channels",action:#selector(readAssistantSlackChannels)); localAssistantSlackChannelsButton = slackChannelsRead
        let slackDMsRead = button("Read selected DMs",action:#selector(readAssistantSlackDMs)); localAssistantSlackDMsButton = slackDMsRead
        let slackMessages = NSPopUpButton(); slackMessages.setAccessibilityLabel("Retained Slack message for reviewed task capture"); slackMessages.target = self; slackMessages.action = #selector(selectAssistantSlackMessage)
        localAssistantSlackMessagePicker = slackMessages
        let slackTask = button("Review task from selected Slack message…",action:#selector(reviewAssistantSlackTask)); localAssistantSlackTaskButton = slackTask
        let slackReadStatus = bodyLabel("Read selected channels or separately configured DMs explicitly. Temporary choices expire after 15 minutes; no model inclusion or task is automatic.",size:10,color:.secondaryLabelColor,lines:0); localAssistantSlackReadStatus = slackReadStatus
        let slackReadButtons = horizontal([slackChannelsRead,slackDMsRead,NSView()],spacing:10)
        slackMessages.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        slackMessages.widthAnchor.constraint(lessThanOrEqualToConstant:560).isActive = true

        let meetings = NSButton(checkboxWithTitle: "Calendar meetings", target: nil, action: nil)
        localAssistantMeetingsToggle = meetings
        let gitLab = NSButton(checkboxWithTitle: "GitLab MRs", target: nil, action: nil)
        localAssistantGitLabToggle = gitLab
        let gitHub = NSButton(checkboxWithTitle: "GitHub PRs", target: nil, action: nil)
        localAssistantGitHubToggle = gitHub
        let rootly = NSButton(checkboxWithTitle: "Rootly incidents", target: nil, action: nil)
        localAssistantRootlyToggle = rootly
        let sourcesRowOne = horizontal([tasks, email, slack], spacing: 14)
        sourcesRowOne.distribution = .equalSpacing
        let sourcesRowTwo = horizontal([meetings, gitLab, gitHub, rootly], spacing: 14)
        sourcesRowTwo.distribution = .equalSpacing

        let slackDisclosure = bodyLabel("Choose Today (Mac timezone), last 24 hours or last 7 days (168 hours). Each selected public/DM read samples up to 3 history pages/conversation (15 messages/page, 60 history attempts/question), one round across conversations before deeper pages. Up to 3 discovered selected-window threads have 3 pages each. Each feed has a 55-second budget and 30-row/8 KB preview; omitted history and parents outside the window remain unknown. Private DMs keep their separate token/selection and opt-in. No archive, search-wide discovery, training or new scopes. Samples are non-atomic; name matches are not urgency or ownership.", size: 10, color: .secondaryLabelColor, lines: 0)

        let includeMailText = NSButton(checkboxWithTitle: GmailConnector.hasAssistantContentAccess ? "Include selected email text" : "Enable email Q&A in Connections to read message text", target: nil, action: nil)
        localAssistantEmailTextToggle = includeMailText
        let mailPicker = NSPopUpButton()
        mailPicker.setAccessibilityLabel("Email message whose plain text may be included")
        localAssistantEmailPicker = mailPicker
        let mailScope = NSPopUpButton()
        for scope in GmailAssistantTextScope.allCases { mailScope.addItem(withTitle: scope.title); mailScope.lastItem?.representedObject = scope.rawValue }
        mailScope.setAccessibilityLabel("Selected email text scope")
        localAssistantEmailScopePicker = mailScope
        let emailTask = button("Review task from selected email…", action: #selector(reviewAssistantEmailTask))
        localAssistantEmailTaskButton = emailTask
        let emailDraft = button("Draft reply locally…", action: #selector(draftAssistantEmailReply))
        localAssistantEmailDraftButton = emailDraft
        let emailRow = vertical([includeMailText, mailScope, mailPicker, emailTask, emailDraft], spacing: 5)
        let searchField = NSSearchField(); searchField.placeholderString = "Gmail query, e.g. from:teammate@example.com rollout"
        searchField.sendsWholeSearchString = true
        searchField.sendsSearchStringImmediately = false
        searchField.recentsAutosaveName = nil; searchField.maximumRecents = 0
        searchField.setAccessibilityLabel("Explicit Gmail search query")
        searchField.target = self; searchField.action = #selector(findAssistantEmails)
        let searchDelegate = AssistantEmailSearchFieldDelegate()
        searchDelegate.didEdit = { [weak self] in self?.assistantEmailSearchEdited() }
        searchField.delegate = searchDelegate; localAssistantEmailSearchDelegate = searchDelegate; localAssistantEmailSearchField = searchField
        let searchWindow = NSPopUpButton()
        for window in GmailSearchWindow.allCases { searchWindow.addItem(withTitle: window.title); searchWindow.lastItem?.representedObject = window.rawValue }
        searchWindow.selectItem(at: 1); searchWindow.setAccessibilityLabel("Gmail search time window")
        searchWindow.target = self; searchWindow.action = #selector(assistantEmailSearchEdited)
        localAssistantEmailSearchWindow = searchWindow
        let searchButton = button("Find emails", action: #selector(findAssistantEmails)); localAssistantEmailSearchButton = searchButton
        let searchHeaders = NSButton(checkboxWithTitle: "Include these search headers in my question", target: self, action: #selector(localAssistantSelectionChanged))
        localAssistantEmailSearchHeaders = searchHeaders
        let searchStatus = bodyLabel("Search is explicit and temporary. Separate Email Q&A read-only access is required; metadata-only Google access cannot use Gmail queries.", size: 10, color: .secondaryLabelColor, lines: 0)
        localAssistantEmailSearchStatus = searchStatus
        let searchRow = vertical([label("Find recent mail outside the important-unread feed", size: 11, weight: .medium, color: .labelColor), searchField, horizontal([searchWindow, searchButton, NSView()], spacing: 10), searchHeaders, searchStatus], spacing: 5)
        let searchDisclosure = bodyLabel("Find sends this query directly to Gmail and downloads headers only: up to 2×25 IDs, 20 results/8 KB and 45 seconds after mailbox checks. Gmail can match query terms against message content. Recent sent/archived mail can match; Drafts/Trash/Spam and out-of-window results are excluded. Choose search headers separately, or choose one found email below and explicitly include text. Conversation text may include older members than the search window. Results expire after 15 minutes; no message-text download by Find, local mail archive, training, mark-read or send. Gmail API alias/thread matching can differ from the website.", size: 10, color: .secondaryLabelColor, lines: 0)
        let mailDisclosure = bodyLabel("Email text is off by default. Choose one message or its conversation, then Ask. Conversation reads can include sent mail: chosen email plus recent eligible members by reported time (up to 10; undated recency unknown), 2 KB/plain-text body and 8 KB preview within a 45-second content-read budget after grant/mailbox checks. Drafts, Trash and Spam are excluded. No HTML rendering, attachment fetch, mark-read or send. Review the exact fitted prompt before local inference.", size: 10, color: .secondaryLabelColor, lines: 0)
        let includeReviewText = NSButton(checkboxWithTitle: "Include discussion text from one GitLab MR", target: nil, action: nil)
        localAssistantGitLabTextToggle = includeReviewText
        let reviewPicker = NSPopUpButton()
        reviewPicker.setAccessibilityLabel("GitLab MR whose discussion text may be included")
        localAssistantGitLabReviewPicker = reviewPicker
        let reviewDisclosure = bodyLabel("MR text is off by default. Asking reads only the chosen MR: up to 3 pages of 20 discussions, 20 notes per discussion, 30 text records/8 KB and 45 seconds. You review the exact prompt before local inference. No diff/files, attachments, system-note text or source writes; a resolved comment is not proof of verified code.", size: 10, color: .secondaryLabelColor, lines: 0)
        let reviewRow = vertical([includeReviewText, reviewPicker, reviewDisclosure], spacing: 5)
        for text in [heading, disclosure, slackReadStatus, slackDisclosure, mailDisclosure, reviewDisclosure, searchStatus, searchDisclosure] {
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        let transcript = NSStackView()
        transcript.orientation = .vertical
        transcript.alignment = .leading
        transcript.distribution = .fill
        transcript.spacing = 12
        transcript.translatesAutoresizingMaskIntoConstraints = false
        transcript.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.documentView = transcript

        let status = bodyLabel("Choose Ask to select current sources and review the exact prompt before sending.", size: 11, color: .secondaryLabelColor, lines: 0)
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.setAccessibilityLabel("Local assistant status")
        let ask = button("Ask a question", action: #selector(startLocalAssistantFromWindow))
        let clear = button("Clear chat", action: #selector(clearLocalAssistantConversation))
        let stop = button("Stop", action: #selector(stopLocalAssistantRequest))
        stop.isEnabled = false; stop.toolTip = "Stop this question's source reads and local inference."
        localAssistantStopButton = stop
        for control in [tasks, email, slack, privateSlack, meetings, gitLab, gitHub, rootly, includeMailText, includeReviewText] {
            control.target = self; control.action = #selector(localAssistantSelectionChanged)
        }
        mailPicker.target = self; mailPicker.action = #selector(localAssistantSelectionChanged)
        mailScope.target = self; mailScope.action = #selector(localAssistantSelectionChanged)
        reviewPicker.target = self; reviewPicker.action = #selector(localAssistantSelectionChanged)
        slackWindow.target = self; slackWindow.action = #selector(localAssistantSelectionChanged)
        modelPicker.target = self; modelPicker.action = #selector(localAssistantSelectionChanged)
        let examples = NSPopUpButton(frame: .zero, pullsDown: true)
        examples.addItem(withTitle: "Examples")
        for example in ["What needs my attention today?", "Read selected Slack channels today", "Read selected Slack DMs in the last 24 hours", "Create task from selected Slack message", "Add message S1 from latest Slack read to Today", "Search Gmail for is:unread in the last 7 days", "Create task from selected email", "Save email draft for selected email to Thanks — I will check the rollout and follow up.", "Show email drafts", "Add email GE1 from latest search to Today", "Create project Payments", "Create task Review rollout in project Payments for tomorrow with priority high", "Add Check deployment to Today", "Make Review rollout urgent", "Add step Inspect build to Review rollout", "Complete step Inspect build for Review rollout", "Mark review Review rollout change as needs attention", "Make task Review rollout depend on task Check pipeline", "Mark Review rollout waiting for QA until tomorrow", "Set quiet hours from 22:00 to 08:00", "Show saved notes", "Show suggestions"] {
            examples.addItem(withTitle: example); examples.lastItem?.representedObject = example
        }
        examples.target = self; examples.action = #selector(chooseLocalAssistantExample(_:))
        examples.widthAnchor.constraint(equalToConstant: 100).isActive = true
        examples.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let voice = button("Speak question…", action: #selector(speakLocalAssistantQuestion))
        let plan = button("Plan local changes…",action:#selector(planAssistantLocalChanges))
        let actions = horizontal([ask, stop, voice, NSView(), examples, clear],spacing:8)
        let question = NSTextField()
        question.placeholderString = "Ask me to prioritize, find work, or plan a next step…"
        question.setAccessibilityLabel("Question for local assistant")
        localAssistantQuestionField = question
        // Keep the composer and conversation visible at the minimum size as
        // explicit source options grow. Configuration scrolls independently.
        let configuration = vertical([modelPicker, plan, sourcesRowOne, sourcesRowTwo, privateRow, slackWindowRow, slackReadButtons, slackMessages, slackTask, slackReadStatus, slackDisclosure, searchRow, searchDisclosure, emailRow, mailDisclosure, reviewRow], spacing: 9)
        fillArrangedViewsToWidth(of: configuration)
        // The generic stack helper intentionally leaves buttons intrinsic.
        // These popup buttons need explicit bounds for long source titles.
        fillWidth(modelPicker, to: configuration)
        fillWidth(mailPicker, to: emailRow)
        fillWidth(mailScope, to: emailRow)
        fillWidth(searchField, to: searchRow)
        fillWidth(reviewPicker, to: reviewRow)
        for picker in [modelPicker, mailPicker, mailScope, reviewPicker] { picker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        let sourceScroll = NSScrollView()
        sourceScroll.hasVerticalScroller = true; sourceScroll.autohidesScrollers = true
        sourceScroll.borderType = .noBorder; sourceScroll.drawsBackground = false
        sourceScroll.documentView = configuration
        sourceScroll.setAccessibilityLabel("Selected sources and context options")
        let preferredSourceHeight = sourceScroll.heightAnchor.constraint(equalToConstant: 190)
        preferredSourceHeight.priority = .defaultHigh
        sourceScroll.isHidden = true
        localAssistantOptionsScroll = sourceScroll
        let contextSummary = bodyLabel("Context: local work", size: 11, color: .secondaryLabelColor, lines: 2)
        localAssistantContextSummary = contextSummary
        let contextButton = button("Sources & tools…", action: #selector(toggleLocalAssistantOptions))
        localAssistantOptionsButton = contextButton
        let contextRow = horizontal([contextSummary, NSView(), contextButton], spacing: 10)
        let modelSummary = bodyLabel("Model: checking local availability…", size: 11, color: .secondaryLabelColor, lines: 1)
        localAssistantModelSummary = modelSummary
        let stack = vertical([heading, disclosure, modelSummary, contextRow, sourceScroll, scroll, status, question, actions], spacing: 9)
        stack.detachesHiddenViews = true
        stack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.translatesAutoresizingMaskIntoConstraints = false
        fillArrangedViewsToWidth(of: stack)
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
            sourceScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 100),
            sourceScroll.heightAnchor.constraint(lessThanOrEqualToConstant: 230),
            preferredSourceHeight,
            configuration.widthAnchor.constraint(equalTo: sourceScroll.contentView.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
            transcript.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        ])
        window.contentView = content
        window.center()
        localAssistantWindow = window
        localAssistantTranscript = transcript
        localAssistantTranscriptScroll = scroll
        localAssistantStatusLabel = status
        localAssistantSendButton = ask
        ask.keyEquivalent = "\r"
        window.initialFirstResponder = localAssistantQuestionField
        refreshLocalAssistantSourceControlStates()
        addLocalAssistantEmptyState()
        rebuildLocalAssistantTranscript()
    }

    @objc private func toggleLocalAssistantOptions() {
        guard let options = localAssistantOptionsScroll else { return }
        options.isHidden.toggle()
        localAssistantOptionsButton?.title = options.isHidden ? "Sources & tools…" : "Hide source options"
        if !options.isHidden {
            localAssistantWindow?.contentView?.layoutSubtreeIfNeeded()
            if let document = options.documentView {
                let top = document.isFlipped ? document.bounds.minY : max(document.bounds.minY, document.bounds.maxY - options.contentView.bounds.height)
                options.contentView.scroll(to: NSPoint(x: 0, y: top))
                options.reflectScrolledClipView(options.contentView)
            }
        }
    }

    private func updateLocalAssistantContextSummary() {
        let controls: [(String,NSButton?)] = [("Local work",localAssistantTasksToggle),("Gmail headers",localAssistantGmailToggle),("Slack",localAssistantSlackToggle),("DMs",localAssistantPrivateSlackToggle),("Calendar",localAssistantMeetingsToggle),("GitLab",localAssistantGitLabToggle),("GitHub",localAssistantGitHubToggle),("Rootly",localAssistantRootlyToggle),("email text",localAssistantEmailTextToggle),("MR discussion",localAssistantGitLabTextToggle)]
        let selected = controls.filter { $0.1?.state == .on }.map(\.0)
        localAssistantContextSummary?.stringValue = "Context: "+(selected.isEmpty ? "none selected" : selected.joined(separator: " · "))
        localAssistantModelSummary?.stringValue = "Model: "+((localAssistantModelPicker?.selectedItem?.representedObject as? String) == nil ? "not connected · Ask will check again" : (localAssistantModelPicker?.titleOfSelectedItem ?? "choose a local model"))
    }

    @objc private func organizeProjectsFromAssistant() {
        localAssistantWindow?.orderOut(nil)
        nativeWorkflow.showDashboardWindow()
        nativeWorkflow.reviewProjectOrganization()
    }

    @objc private func prioritizeFromAssistant() {
        localAssistantQuestionField?.stringValue = "Help me choose one next action from my current tasks and projects. Explain what is uncertain."
        localAssistantWindow?.makeFirstResponder(localAssistantQuestionField)
    }

    @objc private func chooseLocalAssistantExample(_ sender: NSPopUpButton) {
        guard let example = sender.selectedItem?.representedObject as? String else { return }
        localAssistantQuestionField?.stringValue = example
        localAssistantWindow?.makeFirstResponder(localAssistantQuestionField)
    }

    @objc private func startLocalAssistantFromWindow() {
        refreshLocalAssistantSourceControlStates()
        submitLocalAssistantTurn()
    }

    @objc private func speakLocalAssistantQuestion() {
        MeetingAssistant.shared.present(purpose: .question) { [weak self] text in
            self?.localAssistantQuestionField?.stringValue = text
            self?.localAssistantWindow?.makeKeyAndOrderFront(nil)
        }
    }

    @objc private func showPrivateSlackSettings() {
        SlackPrivateSetup.shared.onSelectionChanged = { [weak self] in self?.refreshLocalAssistantSourceControlStates() }
        SlackPrivateSetup.shared.present()
    }

    private var currentAssistantSlackRead: SlackReadSession? {
        guard let session = localAssistantSlackReadSession,
              let scope = SlackConnector.workbenchReadScope(session.result.query.feed),
              let window = (localAssistantSlackWindowPicker?.selectedItem?.representedObject as? String).flatMap(SlackAssistantWindow.init(rawValue:)),
              session.isCurrent(scopeID:scope,window:window) else { return nil }
        return session
    }
    private func currentAssistantSlackTaskSources() -> [SlackTaskCaptureSource] {
        guard let session = currentAssistantSlackRead else { return [] }
        let selected = localAssistantSlackMessagePicker?.selectedItem?.representedObject as? String
        return session.result.context.messages.compactMap { try? .init(message:$0,readScope:session.result.scopeID,lifetimeID:localAssistantSlackCaptureRevision,checkedAt:session.result.checkedAt,selected:$0.reference == selected) }
    }
    @objc private func readAssistantSlackChannels() { startAssistantSlackRead(feed:.publicChannels) }
    @objc private func readAssistantSlackDMs() { startAssistantSlackRead(feed:.privateDMs) }
    private func startAssistantSlackRead(feed: SlackReadFeed) {
        guard let window = (localAssistantSlackWindowPicker?.selectedItem?.representedObject as? String).flatMap(SlackAssistantWindow.init(rawValue:)), let query = try? SlackReadQuery(feed:feed,window:window) else { return }
        startAssistantSlackRead(query)
    }
    @objc private func selectAssistantSlackMessage() {
        localAssistantSelectionChanged()
    }
    @objc private func reviewAssistantSlackTask() {
        guard let source = currentAssistantSlackTaskSources().first(where: \.selected) else { localAssistantStatusLabel?.stringValue = "Read and select one fresh Slack message before capturing work."; return }
        nativeWorkflow.openSlackTaskCapture(source)
        if nativeWorkflow.capturePresented { localAssistantWindow?.orderOut(nil) }
        else { localAssistantStatusLabel?.stringValue = nativeWorkflow.notice ?? "Finish the open editor first." }
    }
    @objc private func findTasksFromSlack() {
        guard nativeWorkflow.canOpenSettingsWindow else { nativeWorkflow.notice = "Finish the open editor before finding tasks."; return }
        ensureLocalAssistantWindow()
        localAssistantWindow?.makeKeyAndOrderFront(nil)
        if let query = SlackTaskDiscovery.request("Find tasks from Slack today") { startAssistantSlackRead(query, chatQuestion: "Find tasks from Slack today", discoverTasks: true) }
    }
    private func startAssistantSlackRead(_ query: SlackReadQuery, chatQuestion: String? = nil, discoverTasks: Bool = false) {
        guard let scope = SlackConnector.workbenchReadScope(query.feed) else {
            let message = query.feed == .privateDMs ? "Set up the separate same-account private-read connection and explicitly select DMs first." : "Connect Slack and choose joined public channels in Connections first."
            localAssistantStatusLabel?.stringValue = message
            if let chatQuestion { presentImmediateLocalAssistantReply(question:chatQuestion,reply:LocalWorkAssistantChat.localWorkbenchReply("No Slack read was started. "+message),allowsModelHistory:false) }; return
        }
        cancelLocalAssistantRequest(); localAssistantSlackCaptureRevision = UUID(); localAssistantSlackReadSession = nil
        if let index = SlackAssistantWindow.allCases.firstIndex(of:query.window) { localAssistantSlackWindowPicker?.selectItem(at:index) }
        if chatQuestion != nil { localAssistantQuestionField?.stringValue = "" }
        refreshLocalAssistantSourceControlStates()
        let lease = localAssistantQuestionRevision.readLease()
        localAssistantSlackReadStatus?.stringValue = "Reading selected "+(query.feed == .privateDMs ? "DMs" : "public channels")+" · "+query.window.title+" · bounded partial history, not a full archive."
        localAssistantStatusLabel?.stringValue = "Reading explicit selected Slack context. Stop cancels; no model, task or provider write."
        if discoverTasks { showLocalAssistantProgress("Reading your selected Slack channels before proposing tasks…") }
        localAssistantSlackReadRunning = true
        localAssistantReadTask = Task { [weak self] in
            await ProviderReadScope.$leases.withValue(ProviderReadScope.leases+[lease]) {
                defer { if lease.isCurrent { self?.localAssistantSlackReadRunning = false; self?.localAssistantReadTask = nil; self?.refreshLocalAssistantRequestControls() } }
                do {
                    guard let self else { return }
                    guard case .slackRead(let result) = try await self.nativeWorkflow.executeWorkbenchRead(.readSlack(query),expectedScope:scope) else { throw WorkbenchCommandError.targetChanged }
                    guard lease.isCurrent, SlackConnector.workbenchReadScope(query.feed) == scope,
                          self.localAssistantSlackWindowPicker?.selectedItem?.representedObject as? String == query.window.rawValue,
                          SlackReadSession(result:result).isCurrent(scopeID:scope,window:query.window) else { throw WorkbenchCommandError.targetChanged }
                    self.localAssistantSlackReadSession = .init(result:result)
                    self.refreshLocalAssistantSourceControlStates()
                    self.localAssistantSlackReadStatus?.stringValue = "\(result.context.messages.count) temporary message choices · checked \(result.checkedAt.formatted()) · expires after 15 minutes. Partial selected-window history; full limits appear in the read result or task prompt preview."
                    self.localAssistantStatusLabel?.stringValue = "Slack sample loaded. Select one message to review a task; source checkboxes separately control model questions."
                    if let chatQuestion, !discoverTasks {
                        let response = WorkbenchReadReply.slackRead(result)
                        self.presentImmediateLocalAssistantReply(question:chatQuestion,reply:response.reply,citationLinks:response.links,coverageNotice:response.coverage,partialCoverage:true,clearComposer:false,allowsModelHistory:false)
                    }
                    if discoverTasks { try await self.discoverTasksFromSlack(result, question: chatQuestion ?? "Find tasks from Slack", lease: lease) }
                } catch {
                    guard lease.isCurrent else { return }
                    self?.localAssistantSlackReadStatus?.stringValue = error.localizedDescription
                    if discoverTasks { self?.showLocalAssistantFeedback(error.localizedDescription) }
                    if let chatQuestion { self?.presentImmediateLocalAssistantReply(question:chatQuestion,reply:LocalWorkAssistantChat.localWorkbenchReply((discoverTasks ? "No task suggestions were accepted. " : "Slack read did not produce an accepted new result. ")+error.localizedDescription),clearComposer:false,allowsModelHistory:false) }
                }
            }
        }
        refreshLocalAssistantRequestControls()
    }

    private func discoverTasksFromSlack(_ result: SlackReadResult, question: String, lease: ConnectionReadLease) async throws {
        guard lease.isCurrent, nativeWorkflow.canOpenSettingsWindow else { throw SlackTaskDiscovery.Failure.stale }
        let owner = nativeWorkflow
        showLocalAssistantProgress("Checking current Jira status and whether these messages need your action…")
        let verification = SlackTaskVerification(result: result, lease: lease, duty: { [weak self] in self?.confirmedSlackTaskDuty() })
        let eligibility = try await verification.refresh()
        func workFingerprint() throws -> String { try SlackTaskDiscovery.savedWorkFingerprint(tasks: owner.taskStore.load(), organization: owner.organizationStore.load()) }
        let expectedWork = try workFingerprint(), generation = owner.localWorkGeneration
        let context = try SlackTaskDiscovery.Context(result: result, tasks: owner.taskStore.load(), savedWorkFingerprint: expectedWork, focus: question, eligibility: eligibility)
        let chatCoverage = "Partial selected public-channel sample · \(result.query.window.title) · \(result.context.successfulHistoryPages) successful history pages · \(result.context.messages.count) retained messages. Up to 60 history attempts, three 15-message pages/channel, then up to three discovered threads with three 15-message reply pages; 55-second feed budget; 30-message/8 KB read preview. Task input fits up to 20 eligible messages/6.5 KB. Omitted history and whether requests were answered elsewhere remain unknown."
        guard !context.items.isEmpty else {
            presentImmediateLocalAssistantReply(question: question, reply: LocalWorkAssistantChat.localWorkbenchReply("No personal tasks passed the checks in this partial sample. "+eligibility.summary+" "+verification.note+" No model was run and nothing was added."), coverageNotice: chatCoverage, allowsModelHistory: false)
            if eligibility.needsJira { appendJiraTaskSetupAction() }
            return
        }
        showLocalAssistantProgress("Checking the installed local model for Slack task suggestions…")
        let models = try await LocalOllamaMeetingModel.list()
        try Task.checkCancellation()
        let selectedName = (localAssistantModelPicker?.selectedItem?.representedObject as? String)?.replacingOccurrences(of: "ollama:", with: "")
        guard let model = models.first(where: { $0.name == selectedName }) ?? models.first else { throw LocalModelError.unavailable }
        localAssistantModelSummary?.stringValue = "Slack task suggestions: Ollama · "+model.name+" · on this Mac"
        guard lease.isCurrent, try workFingerprint() == expectedWork else { throw SlackTaskDiscovery.Failure.stale }
        _ = try context.currentState(scopeID: SlackConnector.workbenchReadScope(.publicChannels), savedWorkFingerprint: workFingerprint())
        let alert = makeWorkHubAlert()
        alert.messageText = "Find concrete tasks from Slack"
        alert.informativeText = "Review \(context.items.count) retained messages with \(model.name) on this Mac. This is a partial sample of your selected public channels. Coverage and exact input are below. Nothing is added until you review the proposed tasks and projects."
        let preview = NSTextView(frame: NSRect(x: 0, y: 0, width: 560, height: 280)); preview.isEditable = false; preview.isSelectable = true; preview.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        preview.string = "Read coverage (host information):\n"+context.coverage+"\n\nExact local model input:\n"+SlackTaskDiscovery.instructions+"\n\n"+context.prompt
        let scroll = NSScrollView(frame: preview.frame); scroll.documentView = preview; scroll.hasVerticalScroller = true; alert.accessoryView = scroll
        preview.isVerticallyResizable = true; preview.isHorizontallyResizable = false; preview.textContainer?.widthTracksTextView = true
        alert.addButton(withTitle: "Suggest tasks locally"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { clearLocalAssistantFeedback(); return }
        guard lease.isCurrent, try workFingerprint() == expectedWork else { throw SlackTaskDiscovery.Failure.stale }
        _ = try context.currentState(scopeID: SlackConnector.workbenchReadScope(.publicChannels), savedWorkFingerprint: workFingerprint())
        showLocalAssistantProgress("Finding specific actions in the Slack sample with \(model.name)… Nothing is being added.")
        let output = try await OllamaMeetingReasoner.completion(model: model, prompt: context.prompt, system: SlackTaskDiscovery.instructions)
        try Task.checkCancellation()
        let drafts = try context.parse(output)
        guard lease.isCurrent, owner.localWorkGeneration == generation else { throw SlackTaskDiscovery.Failure.stale }
        _ = try context.currentState(scopeID: SlackConnector.workbenchReadScope(.publicChannels), savedWorkFingerprint: workFingerprint())
        clearLocalAssistantFeedback()
        owner.reloadLocal()
        owner.presentAITaskReview(drafts, context: context.evidence, runner: "Ollama · reviewed Slack task discovery", model: model.name, currentState: { [weak self, weak owner] in
            guard let self, let owner, lease.isCurrent, owner.localWorkGeneration == generation,
                  self.currentAssistantSlackRead?.result.checkedAt == result.checkedAt else { throw SlackTaskDiscovery.Failure.stale }
            try verification.validateScope()
            return try context.currentState(scopeID: SlackConnector.workbenchReadScope(.publicChannels), savedWorkFingerprint: SlackTaskDiscovery.savedWorkFingerprint(tasks: owner.taskStore.load(), organization: owner.organizationStore.load()), currentEligibility: verification.report)
        }, coverage: context.coverage)
        if let session = owner.aiDraftReview {
            session.verification = { [weak owner] in
                guard let owner else { throw TaskDraftEvidenceError.changed }
                let refreshed = try await verification.refresh()
                _ = try context.currentState(scopeID: SlackConnector.workbenchReadScope(.publicChannels), savedWorkFingerprint: SlackTaskDiscovery.savedWorkFingerprint(tasks: owner.taskStore.load(), organization: owner.organizationStore.load()), currentEligibility: refreshed)
            }
            for index in session.rows.indices {
                let reasons = session.rows[index].sourceRefs.compactMap { ref in context.items.first(where: { $0.reference == ref }) }.compactMap { item in eligibility.rows.first(where: { $0.message == item.message })?.reason.rawValue }
                session.rows[index].actionReason = Array(Set(reasons)).sorted().joined(separator: " · ")+" · Jira rechecked before saving"
            }
        }
        if owner.aiDraftReview != nil {
            owner.showDashboardWindow(); localAssistantWindow?.orderOut(nil)
        } else {
            presentImmediateLocalAssistantReply(question: question, reply: LocalWorkAssistantChat.localWorkbenchReply("The local model found no new supported tasks in this partial sample. Existing tasks are unchanged. Review the message links or try a different bounded window."), coverageNotice: chatCoverage, allowsModelHistory: false)
        }
    }

    private func confirmedSlackTaskDuty() -> SlackTaskEligibility.Duty? {
        publishNativeSnapshot()
        let duty = nativeWorkflow.onCall, now = Date()
        guard duty.groupMatches == true, duty.member == true, duty.shiftsLoaded, duty.malformedShifts == 0,
              duty.fresh(duty.rootlyRecord, now: now), duty.fresh(duty.slackRecord, now: now), let shift = duty.current(now: now),
              let rootlyDate = duty.rootlyRecord?.lastSuccessAt, let slackDate = duty.slackRecord?.lastSuccessAt, let group = SlackConnector.selectedGroup?.id else { return nil }
        return .init(groupID: group, endsAt: shift.ends, checkedAt: min(rootlyDate, slackDate))
    }
    @objc private func openJiraTaskSetup() { nativeWorkflow.showJiraSetup() }
    private func appendJiraTaskSetupAction() {
        guard let transcript = localAssistantTranscript else { return }
        let setup = button("Set up read-only Jira checks…", action: #selector(openJiraTaskSetup))
        transcript.addArrangedSubview(setup); revealLocalAssistantFeedback(setup)
    }

    private var currentAssistantEmailSearch: GmailSearchSession? {
        guard GmailConnector.isConnected, GmailConnector.hasAssistantContentAccess,
              let value = localAssistantEmailSearchSession,
              let text = localAssistantEmailSearchField?.stringValue,
              let raw = localAssistantEmailSearchWindow?.selectedItem?.representedObject as? Int,
              let window = GmailSearchWindow(rawValue: raw),
              value.isCurrent(scopeID: GmailConnector.readScope, queryText: text, window: window) else { return nil }
        return value
    }
    private func currentAssistantEmailChoices() -> [GmailAttentionItem] {
        let attention = Array(gmailAttentionItems.prefix(25))
        return currentAssistantEmailSearch?.choices(attention: attention) ?? attention
    }
    private func currentAssistantEmailTaskSources() -> [GmailTaskCaptureSource] {
        guard GmailConnector.isConnected else { return [] }
        let search = currentAssistantEmailSearch, selected = localAssistantEmailPicker?.selectedItem?.representedObject as? String
        let accountScope = GmailConnector.workScopeID, readScope = GmailConnector.readScope
        return currentAssistantEmailChoices().compactMap { item in
            let index = search?.result.matches.firstIndex(where: { $0.item.id == item.id })
            let checked = index != nil ? search?.result.checkedAt : GmailConnector.lastSuccess
            guard let checked else { return nil }
            let lifetime = (index != nil ? "search:"+(search?.id.uuidString ?? "") : "attention:"+String(checked.timeIntervalSince1970))+"|selection:"+localAssistantEmailCaptureRevision.uuidString
            return try? .init(item: item, accountScope: accountScope, readScope: readScope, lifetimeID: lifetime, checkedAt: checked, searchReference: index.map { "GE\($0+1)" }, selected: item.id == selected)
        }
    }
    @objc private func draftAssistantEmailReply() {
        guard let source = currentAssistantEmailTaskSources().first(where: \.selected) else {
            localAssistantStatusLabel?.stringValue = "Select fresh email metadata before starting a linked local draft."; return
        }
        nativeWorkflow.openEmailDraft(source: source)
        if nativeWorkflow.emailDraftEditor != nil { localAssistantWindow?.orderOut(nil) }
        else { localAssistantStatusLabel?.stringValue = nativeWorkflow.notice ?? nativeWorkflow.error ?? "Finish the open editor first." }
    }
    @objc private func reviewAssistantEmailTask() {
        guard let source = currentAssistantEmailTaskSources().first(where: \.selected) else {
            localAssistantStatusLabel?.stringValue = "Select a fresh email, or run Find emails again, before preparing a task."; return
        }
        nativeWorkflow.openEmailTaskCapture(source)
        if nativeWorkflow.capturePresented { localAssistantWindow?.orderOut(nil) }
        else { localAssistantStatusLabel?.stringValue = nativeWorkflow.notice ?? "Finish the open editor first." }
    }
    @objc private func assistantEmailSearchEdited() {
        if let selected = localAssistantEmailPicker?.selectedItem?.representedObject as? String,
           localAssistantEmailSearchSession?.result.matches.contains(where: { $0.item.id == selected }) == true { localAssistantEmailTextToggle?.state = .off }
        localAssistantEmailSearchSession = nil; localAssistantEmailSearchHeaders?.state = .off
        localAssistantEmailSearchStatus?.stringValue = "Query/window changed. Choose Find emails to read fresh headers; no request runs while you type."
        localAssistantSelectionChanged()
        refreshLocalAssistantSourceControlStates()
    }
    @objc private func findAssistantEmails() {
        guard let field = localAssistantEmailSearchField,
              let raw = localAssistantEmailSearchWindow?.selectedItem?.representedObject as? Int,
              let window = GmailSearchWindow(rawValue: raw) else { return }
        if field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            assistantEmailSearchEdited()
            localAssistantEmailSearchStatus?.stringValue = "Search cleared. Enter a query, then choose Find emails or press Return. No request was sent."
            return
        }
        let query: GmailSearchQuery
        do { query = try GmailSearchQuery(text: field.stringValue, window: window) }
        catch { localAssistantEmailSearchStatus?.stringValue = error.localizedDescription; return }
        startAssistantEmailSearch(query)
    }
    private func startAssistantEmailSearch(_ query: GmailSearchQuery, chatQuestion: String? = nil) {
        guard GmailConnector.isConnected, GmailConnector.hasAssistantContentAccess else {
            let message = GmailOAuthError.assistantContentAccessRequired.localizedDescription
            localAssistantEmailSearchStatus?.stringValue = message
            if let chatQuestion { presentImmediateLocalAssistantReply(question: chatQuestion, reply: LocalWorkAssistantChat.localWorkbenchReply("No Gmail search was started. "+message), allowsModelHistory: false) }
            return
        }
        cancelLocalAssistantRequest()
        localAssistantEmailCaptureRevision = UUID()
        localAssistantEmailSearchField?.stringValue = query.text
        if let index = GmailSearchWindow.allCases.firstIndex(of: query.window) { localAssistantEmailSearchWindow?.selectItem(at: index) }
        if chatQuestion != nil { localAssistantQuestionField?.stringValue = "" }
        localAssistantEmailSearchSession = nil; localAssistantEmailSearchHeaders?.state = .off; localAssistantEmailTextToggle?.state = .off
        refreshLocalAssistantSourceControlStates()
        let scope = GmailConnector.readScope, lease = localAssistantQuestionRevision.readLease()
        localAssistantEmailSearchStatus?.stringValue = "Finding bounded Gmail headers in \(query.window.title.lowercased())… No message text is requested."
        localAssistantStatusLabel?.stringValue = "Reading the explicit Gmail query. Stop cancels this read; no model, task or mail change is started."
        localAssistantEmailSearchRunning = true
        localAssistantReadTask = Task { [weak self] in
            await ProviderReadScope.$leases.withValue(ProviderReadScope.leases+[lease]) {
                defer { if lease.isCurrent { self?.localAssistantEmailSearchRunning = false; self?.localAssistantReadTask = nil; self?.refreshLocalAssistantRequestControls() } }
                do {
                    guard let self else { return }
                    guard case .gmailSearch(let result) = try await self.nativeWorkflow.executeWorkbenchRead(.searchGmail(query), expectedScope: scope) else { throw WorkbenchCommandError.targetChanged }
                    guard lease.isCurrent, self.localAssistantEmailSearchField?.stringValue == query.text,
                          (self.localAssistantEmailSearchWindow?.selectedItem?.representedObject as? Int) == query.window.rawValue,
                          GmailConnector.readScope == scope else { return }
                    self.localAssistantEmailSearchSession = .init(scopeID: scope, result: result)
                    self.localAssistantEmailSearchStatus?.stringValue = "\(result.matches.count) temporary search headers retained · checked \(result.checkedAt.formatted(date: .omitted, time: .shortened)) · expires after 15 minutes. No complete-mailbox or absence-of-email claim. Choose header inclusion or one email for Q&A."
                    self.refreshLocalAssistantSourceControlStates()
                    self.localAssistantStatusLabel?.stringValue = "Search headers loaded. Choose context, Ask, then review the exact prompt before local inference."
                    if let chatQuestion {
                        let response = WorkbenchReadReply.gmailSearch(result)
                        self.presentImmediateLocalAssistantReply(question: chatQuestion, reply: response.reply, citationLinks: response.links, coverageNotice: response.coverage, partialCoverage: true, clearComposer: false, allowsModelHistory: false)
                    }
                } catch {
                    guard lease.isCurrent else { return }
                    self?.localAssistantEmailSearchStatus?.stringValue = error.localizedDescription
                    if let chatQuestion { self?.presentImmediateLocalAssistantReply(question: chatQuestion, reply: LocalWorkAssistantChat.localWorkbenchReply("Gmail search did not complete; no new result was accepted. "+error.localizedDescription), clearComposer: false, allowsModelHistory: false) }
                }
            }
        }
        refreshLocalAssistantRequestControls()
    }

    private func refreshLocalAssistantSourceControlStates() {
        let sample = currentAssistantSlackRead
        let prior = localAssistantSlackMessagePicker?.selectedItem?.representedObject as? String
        localAssistantSlackMessagePicker?.removeAllItems(); localAssistantSlackMessagePicker?.addItem(withTitle:"Choose a retained Slack message")
        if let sample {
            for message in sample.result.context.messages {
                localAssistantSlackMessagePicker?.addItem(withTitle:message.reference+" "+message.label+" · "+String(message.excerpt.prefix(65)))
                localAssistantSlackMessagePicker?.lastItem?.representedObject = message.reference
                localAssistantSlackMessagePicker?.lastItem?.toolTip = message.excerpt
            }
            if let index = localAssistantSlackMessagePicker?.itemArray.firstIndex(where:{ $0.representedObject as? String == prior }), prior != nil { localAssistantSlackMessagePicker?.selectItem(at:index) }
        } else {
            if localAssistantSlackReadSession != nil { localAssistantSlackReadStatus?.stringValue = "Previous Slack sample expired or its scope/window changed. Read again for fresh message choices." }
            localAssistantSlackReadSession = nil
        }
        localAssistantSlackMessagePicker?.isEnabled = sample != nil
        localAssistantSlackTaskButton?.isEnabled = currentAssistantSlackTaskSources().contains(where: \.selected)
        let gmailReady = GmailConnector.isConnected && hasLoadedGmailAttentionThisSession
        localAssistantGmailToggle?.title = "Gmail metadata"
        localAssistantGmailToggle?.toolTip = !GmailConnector.isConnected ? "Connect Gmail in Connections first" : (gmailReady ? "Include the loaded email metadata" : "Refresh Gmail first")
        localAssistantGmailToggle?.isEnabled = gmailReady
        if !gmailReady { localAssistantGmailToggle?.state = .off }

        let slackReady = SlackConnector.identity != nil && !SlackConnector.selectedChannels.isEmpty
        localAssistantSlackToggle?.title = "Selected Slack channels"
        let slackChoiceAccount = (SlackConnector.identity?.teamID ?? "")+"|"+(SlackConnector.identity?.userID ?? "")
        if localAssistantSlackChoiceAccount != slackChoiceAccount {
            localAssistantSlackChoiceAccount = slackChoiceAccount
            localAssistantSlackWindowPicker?.selectItem(at: 0)
            localAssistantSlackToggle?.state = .off; localAssistantPrivateSlackToggle?.state = .off
        }
        localAssistantPrivateSlackToggle?.isEnabled = !SlackPrivateConnector.selectedIDs.isEmpty
        if SlackPrivateConnector.selectedIDs.isEmpty { localAssistantPrivateSlackToggle?.state = .off }
        localAssistantSlackToggle?.toolTip = SlackConnector.identity == nil ? "Connect Slack in Connections first" : (slackReady ? "Read recent messages from your selected public channels" : "Select Slack channels in Connections first")
        localAssistantSlackToggle?.isEnabled = slackReady
        if !slackReady { localAssistantSlackToggle?.state = .off }

        let calendarReady = MeetingCalendar.isConnected && MeetingCalendar.hasSnapshot
        localAssistantMeetingsToggle?.title = "Calendar meetings"
        localAssistantMeetingsToggle?.toolTip = calendarReady ? "Include the loaded meetings" : "Connect or refresh Calendar first"
        localAssistantMeetingsToggle?.isEnabled = calendarReady
        if !calendarReady { localAssistantMeetingsToggle?.state = .off }

        let gitLabReady = GitLabConnection.account != nil && latestReviewQueue != nil
        localAssistantGitLabToggle?.title = "GitLab MRs"
        localAssistantGitLabToggle?.toolTip = GitLabConnection.account == nil ? "Connect GitLab in Connections first" : (gitLabReady ? "Include the loaded merge request metadata" : "Refresh GitLab first")
        localAssistantGitLabToggle?.isEnabled = gitLabReady
        if !gitLabReady { localAssistantGitLabToggle?.state = .off }
        let reviewChoices = currentAssistantGitLabChoices()
        let canReadReviewText = !reviewChoices.isEmpty
        let reviewAccountChanged = localAssistantGitLabChoiceRevision != GitLabConnection.currentRevision
        localAssistantGitLabChoiceRevision = GitLabConnection.currentRevision
        localAssistantGitLabTextToggle?.isEnabled = canReadReviewText
        if !canReadReviewText || reviewAccountChanged { localAssistantGitLabTextToggle?.state = .off }
        if let picker = localAssistantGitLabReviewPicker {
            let previous = reviewAccountChanged ? nil : picker.selectedItem?.representedObject as? String
            picker.removeAllItems()
            picker.addItem(withTitle: canReadReviewText ? "Choose one GitLab MR…" : "Refresh GitLab to choose a current MR")
            for choice in reviewChoices {
                picker.addItem(withTitle: String((choice.reference+" · "+choice.title).prefix(110)))
                picker.lastItem?.representedObject = choice.identifier
            }
            picker.isEnabled = canReadReviewText
            if let index = reviewChoices.firstIndex(where: { $0.identifier == previous }) { picker.selectItem(at: index+1) }
        }

        let gitHubReady = GitHubConnection.isConnected && latestGitHubQueue != nil
        localAssistantGitHubToggle?.title = "GitHub PRs"
        localAssistantGitHubToggle?.toolTip = !GitHubConnection.isConnected ? "Connect GitHub in Connections first" : (gitHubReady ? "Include the loaded pull request metadata" : "Refresh GitHub first")
        localAssistantGitHubToggle?.isEnabled = gitHubReady
        if !gitHubReady { localAssistantGitHubToggle?.state = .off }

        let rootlyReady = RootlyConnector.identity != nil && RootlyConnector.isActiveIncidentOptIn && hasLoadedRootlyIncidentsThisSession
        localAssistantRootlyToggle?.title = "Rootly incidents"
        localAssistantRootlyToggle?.toolTip = RootlyConnector.identity == nil
            ? "Connect Rootly in Connections first"
            : (!RootlyConnector.isActiveIncidentOptIn ? "Enable incidents in Connections" : (rootlyReady ? "Include the loaded incident metadata" : "Refresh On-call first"))
        localAssistantRootlyToggle?.isEnabled = rootlyReady
        if !rootlyReady { localAssistantRootlyToggle?.state = .off }

        let emailChoiceScope = GmailConnector.isConnected ? GmailConnector.readScope : nil
        let hadEmailChoiceScope = localAssistantEmailChoiceScope != nil
        let emailAccountChanged = emailChoiceScope != localAssistantEmailChoiceScope
        localAssistantEmailChoiceScope = emailChoiceScope
        if emailAccountChanged {
            localAssistantEmailSearchSession = nil; localAssistantEmailSearchHeaders?.state = .off
            if hadEmailChoiceScope { localAssistantEmailSearchField?.stringValue = ""; localAssistantEmailSearchWindow?.selectItem(at: 1) }
            localAssistantEmailSearchStatus?.stringValue = hadEmailChoiceScope ? "Gmail scope changed. Search headers and text choices were cleared; run Find emails against the current account." : "Find explicitly searches recent Gmail headers. Choose inclusion afterward; nothing runs while you type."
        }
        let emailChoices = currentAssistantEmailChoices()
        let canIncludeMailText = GmailConnector.isConnected && GmailConnector.hasAssistantContentAccess && !emailChoices.isEmpty
        localAssistantEmailSearchHeaders?.isEnabled = currentAssistantEmailSearch != nil
        if currentAssistantEmailSearch == nil { localAssistantEmailSearchHeaders?.state = .off }
        localAssistantEmailSearchButton?.isEnabled = GmailConnector.isConnected && GmailConnector.hasAssistantContentAccess && localAssistantReadTask == nil && localAssistantInferenceTask == nil
        localAssistantEmailTextToggle?.isEnabled = canIncludeMailText
        localAssistantEmailTextToggle?.title = GmailConnector.hasAssistantContentAccess ? "Include selected email text" : "Enable email Q&A in Connections to read message text"
        if !canIncludeMailText || emailAccountChanged { localAssistantEmailTextToggle?.state = .off }
        localAssistantEmailScopePicker?.isEnabled = canIncludeMailText
        if emailAccountChanged { localAssistantEmailScopePicker?.selectItem(at: 0) }
        if let picker = localAssistantEmailPicker {
            let previousID = emailAccountChanged ? nil : picker.selectedItem?.representedObject as? String
            picker.removeAllItems()
            let messages = emailChoices
            picker.addItem(withTitle: messages.isEmpty ? "Find emails or refresh Gmail to choose a message" : "Choose one email…")
            for item in messages {
                let match = currentAssistantEmailSearch?.result.matches.first(where: { $0.item.id == item.id })
                let kind = match.map { $0.reportedSent ? "Found · SENT" : "Found" } ?? "Attention"
                let time = item.receivedAt.formatted(date: .abbreviated, time: .shortened)
                picker.addItem(withTitle: "\(kind) · \(time) · \(item.sender.prefix(35)) · \(item.subject.prefix(55))")
                picker.lastItem?.representedObject = item.id
                picker.lastItem?.toolTip = item.sender+"\n"+item.subject+"\n"+item.receivedAt.formatted()+(match?.reportedSent == true ? "\nProvider SENT label; delivery and recipient reading unverified." : "")
            }
            picker.isEnabled = GmailConnector.isConnected && !messages.isEmpty
            if let previousID, let index = messages.firstIndex(where: { $0.id == previousID }) {
                picker.selectItem(at: index + 1)
            }
        }
        updateLocalAssistantEmailScopeAvailability()
        updateLocalAssistantContextSummary()
    }

    private func updateLocalAssistantEmailScopeAvailability() {
        let selectedID = localAssistantEmailPicker?.selectedItem?.representedObject as? String
        let canReadThread = currentAssistantEmailChoices().first { $0.id == selectedID }?.threadID != nil
        localAssistantEmailScopePicker?.item(at: 1)?.isEnabled = canReadThread
        if !canReadThread, localAssistantEmailScopePicker?.selectedItem?.representedObject as? String == GmailAssistantTextScope.thread.rawValue { localAssistantEmailScopePicker?.selectItem(at: 0) }
        localAssistantEmailTaskButton?.isEnabled = currentAssistantEmailTaskSources().contains(where: \.selected)
        localAssistantEmailDraftButton?.isEnabled = currentAssistantEmailTaskSources().contains(where: \.selected)
        localAssistantEmailTaskButton?.toolTip = "Review a local task from fresh header metadata. No additional Gmail permission or body read is needed for loaded attention headers."
    }

    private func currentAssistantGitLabChoices() -> [GitLabAssistantConversationChoice] {
        guard let queue = latestReviewQueue, queue.connectionRevision == GitLabConnection.currentRevision,
              let root = GitLabConnection.account.flatMap({ URL(string: $0.baseURL) }) else { return [] }
        return GitLabAssistantConversationChoice.choices(queue: queue, root: root)
    }

    private func appendLocalAssistantBubble(_ title: String, text: String, isUser: Bool) {
        guard let transcript = localAssistantTranscript else { return }
        if let emptyState = localAssistantEmptyState {
            transcript.removeArrangedSubview(emptyState)
            emptyState.removeFromSuperview()
            localAssistantEmptyState = nil
        }
        let message = AssistantMessageLabel(wrappingLabelWithString: text)
        message.font = .systemFont(ofSize: 13)
        message.textColor = .labelColor
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bubble = vertical([
            label(title, size: 10, weight: .semibold, color: isUser ? .controlAccentColor : .secondaryLabelColor),
            message
        ], spacing: 5)
        bubble.setContentHuggingPriority(.defaultLow, for: .horizontal)
        bubble.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bubble.setAccessibilityElement(true)
        bubble.setAccessibilityLabel("\(title): \(text)")
        bubble.setAccessibilityRole(.group)
        bubble.wantsLayer = true
        bubble.layer?.cornerRadius = 10
        bubble.layer?.backgroundColor = (isUser ? NSColor.controlAccentColor.withAlphaComponent(0.09) : NSColor.controlBackgroundColor).cgColor
        bubble.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        fillArrangedViewsToWidth(of: bubble)
        transcript.addArrangedSubview(bubble)
        bubble.widthAnchor.constraint(equalTo: transcript.widthAnchor, constant: -12).isActive = true
        if let scroll = localAssistantTranscriptScroll {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, transcript.bounds.height)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    private func addLocalAssistantEmptyState() {
        guard let transcript = localAssistantTranscript, localAssistantEmptyState == nil else { return }
        let icon = NSImageView(image: NSImage(systemSymbolName: "bubble.left.and.text.bubble.right", accessibilityDescription: "Local conversation") ?? NSImage())
        icon.contentTintColor = .controlAccentColor
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 24, weight: .medium)
        let title = label("Start with what matters today", size: 15, weight: .semibold, color: .labelColor)
        let detail = bodyLabel("Tell me what you need. Review selected context before a local model answers; review each proposed change before it is saved.", size: 12, color: .secondaryLabelColor, lines: 3)
        let shortcuts = horizontal([button("Help me prioritize", action: #selector(prioritizeFromAssistant)), button("Organize projects…", action: #selector(organizeProjectsFromAssistant)), NSView()], spacing: 10)
        let card = vertical([icon, title, detail, shortcuts], spacing: 9)
        card.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
        stylePanel(card)
        fillArrangedViewsToWidth(of: card)
        card.setAccessibilityElement(false)
        transcript.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: transcript.widthAnchor, constant: -12).isActive = true
        localAssistantEmptyState = card
    }

    private func rebuildLocalAssistantTranscript() {
        guard let transcript = localAssistantTranscript else { return }
        localAssistantFeedbackView = nil
        transcript.arrangedSubviews.forEach { view in
            transcript.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        localAssistantEmptyState = nil
        guard !localAssistantConversation.isEmpty else {
            addLocalAssistantEmptyState()
            return
        }
        for turn in localAssistantConversation {
            appendLocalAssistantBubble("You", text: turn.question, isUser: true)
            var answer = turn.answer
            if let at = turn.answeredAt { answer += "\n\nAnswered "+at.formatted(date: .abbreviated, time: .shortened) }
            if let notice = turn.sourceNotice { answer += "\n"+notice }
            if let coverage = turn.coverageNotice { answer += "\n"+coverage }
            if !turn.allowsModelHistory { answer += "\nDisplay only · this exchange is excluded from model history. Choose source inclusion separately for model questions." }
            if !turn.citations.isEmpty {
                answer += "\n\nEvidence for this answer: \(turn.citations.joined(separator: ", "))"
            }
            appendLocalAssistantBubble(turn.category.displayName, text: answer, isUser: false)
            let linkedCitations = turn.citations.compactMap { reference -> (String, URL)? in
                guard let url = turn.citationLinks[reference] else { return nil }
                return (reference, url)
            }
            if !linkedCitations.isEmpty {
                let links = linkedCitations.map { reference, url in
                    let open = button("Open \(reference)", action: #selector(openLocalAssistantCitation(_:)))
                    open.identifier = NSUserInterfaceItemIdentifier(url.absoluteString)
                    open.toolTip = "Open this answer's source on "+(url.host ?? "the provider")
                    open.setAccessibilityLabel("Open \(reference) for answer to "+String(turn.question.prefix(90)))
                    return open
                }
                let rows = stride(from: 0, to: links.count, by: 3).map { offset in horizontal(Array(links[offset..<min(offset+3, links.count)]), spacing: 6) }
                transcript.addArrangedSubview(vertical(rows, spacing: 6))
            }
        }
    }

    @objc private func openLocalAssistantCitation(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let url = URL(string: raw), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil else { return }
        nativeWorkflow.open(url)
    }

    @objc private func reviewPendingLocalAssistantActions(_ sender: NSButton) {
        sender.isEnabled = false
        guard !pendingLocalAssistantProposals.isEmpty else { return }
        reviewLocalAssistantTaskActions(pendingLocalAssistantProposals)
        pendingLocalAssistantProposals.removeAll()
        sender.title = "Review finished"
    }

    /// Discovery reads model names only. A resumed question still uses the
    /// ordinary source guards and exact prompt preview before any inference.
    private func recoverLocalAssistantModel(for question: String, lease: ConnectionReadLease) {
        localAssistantSendButton?.isEnabled = false
        localAssistantStatusLabel?.textColor = .secondaryLabelColor
        localAssistantStatusLabel?.stringValue = "Checking the local model connection…"
        showLocalAssistantProgress("Checking the local model connection…")
        localAssistantReadTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if lease.isCurrent {
                    self.localAssistantReadTask = nil
                    self.localAssistantSendButton?.isEnabled = true
                    self.refreshLocalAssistantRequestControls()
                }
            }
            var names: [String] = []
            do { names = try await LocalOllamaModelCatalog.load() }
            catch { /* Show actionable readiness below, with no inference fallback. */ }
            guard !Task.isCancelled, lease.isCurrent else { return }
            guard self.localAssistantQuestionField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) == question else {
                self.localAssistantStatusLabel?.stringValue = "Question changed. Ask again to check the current request."
                return
            }
            self.localAssistantModels = names.map { ("Ollama · \($0)", "ollama:\($0)") }
            self.localAssistantModelPicker?.removeAllItems()
            for model in self.localAssistantModels {
                self.localAssistantModelPicker?.addItem(withTitle: model.title)
                self.localAssistantModelPicker?.lastItem?.representedObject = model.identifier
            }
            self.localAssistantReadTask = nil
            self.localAssistantSendButton?.isEnabled = true
            if names.isEmpty {
                self.localAssistantModelPicker?.addItem(withTitle: "No local Ollama model available · retry after starting Ollama")
                self.updateLocalAssistantContextSummary()
                self.presentLocalAssistantError(LocalModelError.unavailable)
            } else {
                self.updateLocalAssistantContextSummary()
                self.submitLocalAssistantTurn(retriedModelDiscovery: true)
            }
        }
        refreshLocalAssistantRequestControls()
    }

    private func submitLocalAssistantTurn(retriedModelDiscovery: Bool = false) {
        clearLocalAssistantFeedback()
        let userQuestion = localAssistantQuestionField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !userQuestion.isEmpty else {
            localAssistantStatusLabel?.stringValue = "Type a question to get started."
            showLocalAssistantFeedback("Type a question to get started.")
            localAssistantWindow?.makeFirstResponder(localAssistantQuestionField)
            return
        }
        cancelLocalAssistantRequest()
        let questionLease = localAssistantQuestionRevision.readLease()
        if handleWorkbenchChatCommand(userQuestion) { return }
        guard !localAssistantModels.isEmpty, (localAssistantModelPicker?.selectedItem?.representedObject as? String) != nil else {
            if !retriedModelDiscovery { recoverLocalAssistantModel(for: userQuestion, lease: questionLease) }
            else { presentLocalAssistantError(LocalModelError.unavailable) }
            return
        }
        guard let modelPicker = localAssistantModelPicker,
              let tasks = localAssistantTasksToggle,
              let email = localAssistantGmailToggle,
              let slack = localAssistantSlackToggle,
              let slackWindowPicker = localAssistantSlackWindowPicker,
              let meetings = localAssistantMeetingsToggle,
              let gitLab = localAssistantGitLabToggle,
              let gitHub = localAssistantGitHubToggle,
              let rootly = localAssistantRootlyToggle,
              let includeMailText = localAssistantEmailTextToggle,
              let mailScopePicker = localAssistantEmailScopePicker,
              let mailPicker = localAssistantEmailPicker else { return }
        let localWorkEpoch = LocalWorkRecoveryGate.generation
        let includesTasks = tasks.state == .on
        let includesHeaders = email.state == .on
        let includesMeetings = meetings.state == .on
        let includesGitLab = gitLab.state == .on
        let includesGitHub = gitHub.state == .on
        let includesRootly = rootly.state == .on
        let includesGitLabText = localAssistantGitLabTextToggle?.state == .on
        let selectedReviewID = localAssistantGitLabReviewPicker?.selectedItem?.representedObject as? String
        let selectedReview = includesGitLabText ? currentAssistantGitLabChoices().first { $0.identifier == selectedReviewID } : nil
        guard !includesGitLabText || selectedReview != nil else { presentLocalAssistantError(GitLabConversationError.invalidTarget); return }
        let selectedModel = modelPicker.selectedItem?.representedObject as? String ?? ""
        let selectedModelTitle = modelPicker.titleOfSelectedItem ?? "local model"
        let selectedEmailID = mailPicker.selectedItem?.representedObject as? String
        let selectedEmailSnapshot = currentAssistantEmailChoices().first { $0.id == selectedEmailID }
        guard let mailTextScope = GmailAssistantTextScope(rawValue: mailScopePicker.selectedItem?.representedObject as? String ?? "") else { presentLocalAssistantError(LocalWorkAssistantChat.ChatError.invalidInput); return }
        let shouldFetchEmailContent = includeMailText.state == .on
        let includesSearchHeaders = localAssistantEmailSearchHeaders?.state == .on
        let selectedSearch = includesSearchHeaders ? currentAssistantEmailSearch : nil
        guard !includesSearchHeaders || selectedSearch != nil else { presentLocalAssistantError(GmailSearchError.expired); return }
        let includesGmail = includesHeaders || shouldFetchEmailContent || includesSearchHeaders
        let includesPrivateSlack = localAssistantPrivateSlackToggle?.state == .on
        let privateSlackScope = SlackPrivateConnector.scopeVersion
        let privateSlackSelection = SlackPrivateConnector.selectedIDs
        let slackUser = SlackConnector.identity?.userID
        let slackTeam = SlackConnector.identity?.teamID
        let publicSlackSelection = SlackConnector.selectedChannelIDs
        let publicSlackScope = SlackConnector.mentionScope
        let publicAssistantScope = SlackConnector.workbenchReadScope(.publicChannels), privateAssistantScope = SlackConnector.workbenchReadScope(.privateDMs)
        let includesPublicSlack = slack.state == .on
        let questionDate = Date.now, questionCalendar = Calendar.current
        guard let slackWindow = SlackAssistantWindow(rawValue: slackWindowPicker.selectedItem?.representedObject as? String ?? "") else { presentLocalAssistantError(LocalWorkAssistantChat.ChatError.invalidInput); return }
        let slackQuestionStart = slackWindow.start(now: questionDate, calendar: questionCalendar)
        let localSelection: AssistantLocalWorkSelection?
        do { localSelection = includesTasks ? try AssistantLocalWorkSelection(nativeWorkflow.workbenchSnapshot()) : nil }
        catch { presentLocalAssistantError(error); return }
        let slackScopeIsCurrent = {
            (!includesPublicSlack && !includesPrivateSlack) ||
            (SlackConnector.identity?.userID == slackUser && SlackConnector.identity?.teamID == slackTeam &&
             (!includesPublicSlack || (SlackConnector.selectedChannelIDs == publicSlackSelection && SlackConnector.mentionScope == publicSlackScope && SlackConnector.workbenchReadScope(.publicChannels) == publicAssistantScope)) &&
             (!includesPrivateSlack || (SlackPrivateConnector.scopeVersion == privateSlackScope && SlackPrivateConnector.selectedIDs == privateSlackSelection && SlackConnector.workbenchReadScope(.privateDMs) == privateAssistantScope)))
        }
        var selectedScopeNames = Set<String>()
        if includesGmail { selectedScopeNames.insert("Gmail") }
        if includesPublicSlack { selectedScopeNames.insert("Slack mentions") }
        if includesGitLab || includesGitLabText { selectedScopeNames.insert("GitLab") }
        if includesGitHub { selectedScopeNames.insert("GitHub") }
        if includesRootly { selectedScopeNames.insert("Rootly incidents") }
        if includesMeetings { selectedScopeNames.formUnion(["Calendar", "Google Calendar"]) }
        let sourceSelection = AssistantSourceSelection(sourceNames: selectedScopeNames, scopes: currentSourceReadScopes())
        let sourceSelectionIsCurrent = { [weak self] in
            guard let self else { return false }
            if let localSelection {
                guard self.nativeWorkflow.isCurrentLocalWorkSelection(localSelection) else { return false }
            }
            let dayIsCurrent = !(includesTasks || includesPublicSlack || includesPrivateSlack || includesMeetings) || (questionCalendar.timeZone == Calendar.current.timeZone && questionCalendar.isDate(questionDate, inSameDayAs: .now))
            return questionLease.isCurrent && dayIsCurrent && (!includesTasks || localWorkEpoch == LocalWorkRecoveryGate.generation) && sourceSelection.isCurrent(self.currentSourceReadScopes()) && slackScopeIsCurrent() &&
                (tasks.state == .on) == includesTasks && (email.state == .on) == includesHeaders &&
                (slack.state == .on) == includesPublicSlack && (meetings.state == .on) == includesMeetings &&
                (gitLab.state == .on) == includesGitLab && (gitHub.state == .on) == includesGitHub &&
                (rootly.state == .on) == includesRootly && (includeMailText.state == .on) == shouldFetchEmailContent &&
                (self.localAssistantEmailSearchHeaders?.state == .on) == includesSearchHeaders &&
                (!includesSearchHeaders || self.currentAssistantEmailSearch?.id == selectedSearch?.id) &&
                (self.localAssistantPrivateSlackToggle?.state == .on) == includesPrivateSlack &&
                (!(includesPublicSlack || includesPrivateSlack) || (slackWindowPicker.selectedItem?.representedObject as? String) == slackWindow.rawValue) &&
                (self.localAssistantGitLabTextToggle?.state == .on) == includesGitLabText &&
                (!includesGitLabText || ((self.localAssistantGitLabReviewPicker?.selectedItem?.representedObject as? String) == selectedReviewID && selectedReview.map { self.currentAssistantGitLabChoices().contains($0) } == true)) &&
                (!shouldFetchEmailContent || ((mailPicker.selectedItem?.representedObject as? String) == selectedEmailID && (mailScopePicker.selectedItem?.representedObject as? String) == mailTextScope.rawValue && self.currentAssistantEmailChoices().first { $0.id == selectedEmailID } == selectedEmailSnapshot))
        }
        let selectedMail = currentAssistantEmailChoices()
        let selectedGmailScope = GmailConnector.readScope
        let gmailGeneration = gmailConnectionGeneration
        let priorTurns = localAssistantConversation.modelTurns
        guard !shouldFetchEmailContent || (selectedEmailID != nil && selectedMail.contains(where: { $0.id == selectedEmailID })) else {
            presentLocalAssistantError(LocalWorkAssistantChat.ChatError.invalidInput)
            return
        }
        if LocalWorkAssistantChat.isDirectTaskActionRequest(question: userQuestion) {
            let directReply: LocalWorkAssistantChat.Reply
            if !includesTasks {
                directReply = LocalWorkAssistantChat.taskActionClarificationReply(.selectTodayTasks)
            } else if let openTasks = try? dailyTaskStore.daySummary().openTasks {
                let selectedTasks = Array(openTasks.prefix(25))
                directReply = LocalWorkAssistantChat.directTaskActionProposal(
                    question: userQuestion,
                    selectedOpenTasks: selectedTasks.map { (id: $0.id, title: $0.title) }
                ) ?? LocalWorkAssistantChat.taskActionClarificationReply(selectedTasks.isEmpty ? .noOpenTasks : .nameOneTask)
            } else {
                directReply = LocalWorkAssistantChat.taskActionClarificationReply(.taskListUnavailable)
            }
            presentImmediateLocalAssistantReply(question: userQuestion, reply: directReply)
            return
        }
        let assistantTaskEditTargetID: UUID?
        if LocalWorkAssistantChat.isDirectTaskEditRequest(question: userQuestion) {
            guard includesTasks else {
                presentImmediateLocalAssistantReply(question: userQuestion, reply: LocalWorkAssistantChat.taskActionClarificationReply(.selectTodayTasks))
                return
            }
            guard let openTasks = try? dailyTaskStore.daySummary().openTasks else {
                presentImmediateLocalAssistantReply(question: userQuestion, reply: LocalWorkAssistantChat.taskActionClarificationReply(.taskListUnavailable))
                return
            }
            let selectedTasks = Array(openTasks.prefix(25))
            guard !selectedTasks.isEmpty else {
                presentImmediateLocalAssistantReply(question: userQuestion, reply: LocalWorkAssistantChat.taskActionClarificationReply(.noOpenTasks))
                return
            }
            guard let targetID = LocalWorkAssistantChat.directTaskEditTargetID(
                question: userQuestion,
                selectedOpenTasks: selectedTasks.map { (id: $0.id, title: $0.title) }
            ) else {
                presentImmediateLocalAssistantReply(question: userQuestion, reply: LocalWorkAssistantChat.taskActionClarificationReply(.nameOneTask))
                return
            }
            assistantTaskEditTargetID = targetID
        } else {
            assistantTaskEditTargetID = nil
        }
        localAssistantButton?.isEnabled = false
        localAssistantSendButton?.isEnabled = false
        localAssistantStatusLabel?.textColor = .secondaryLabelColor
        localAssistantStatusLabel?.stringValue = "Checking the sources you selected…"
        showLocalAssistantProgress("Reading your selected sources…")
        localAssistantReadTask = Task { [weak self] in
            await ProviderReadScope.$leases.withValue(ProviderReadScope.leases+[questionLease]) {
                defer { if questionLease.isCurrent { self?.localAssistantReadTask = nil; self?.refreshLocalAssistantRequestControls() } }
                do {
                    var contextParts: [String] = []
                    var catalogue = AssistantEvidenceCatalogue()
                    var partialCoverage = false
                    var coverageIndex = 0
                    func appendPart(disclosure: String, rows: String = "", category: LocalWorkAssistantChat.InsightCategory? = nil) throws {
                        coverageIndex += 1
                        let coverage = try catalogue.render(.init(reference: "[V\(coverageIndex)]", body: disclosure, category: category))
                        let part = try catalogue.interleaved([coverage, rows])
                        let bounded = AssistantContextBudget.balance([part], maximumBytes: 8_000)
                        partialCoverage = partialCoverage || bounded.isPartial
                        contextParts.append(bounded.text)
                    }
                    var staleSources = Set<String>()
                    var freshnessUnknownSources = Set<String>()
                    var emailContent: GmailAssistantContent?
                    var emailThread: GmailThreadAssistantContext?
                    var selectedTodayTaskIDs = Set<UUID>()
                    if let localSelection {
                        let knowledge = WorkbenchKnowledge.preview(snapshot: localSelection.snapshot, question: userQuestion)
                        guard Set(knowledge.records.map(\.reference)) == knowledge.references else { throw AssistantEvidenceError.invalid }
                        try appendPart(disclosure: "LOCAL WORK · \(knowledge.partial ? "PARTIAL sample" : "checked local records"). "+knowledge.disclosure, rows: catalogue.render(knowledge.records))
                        partialCoverage = partialCoverage || knowledge.partial
                    }
                    let loadedEmailItems = Array((self?.gmailAttentionItems ?? []).prefix(25))
                    if shouldFetchEmailContent {
                        guard GmailConnector.hasAssistantContentAccess,
                              let selected = selectedEmailSnapshot, selected.id == selectedEmailID else {
                            throw GmailOAuthError.assistantContentAccessRequired
                        }
                        guard sourceSelectionIsCurrent() else { throw LocalWorkAssistantChat.ChatError.sourceChanged }
                        if mailTextScope == .thread { emailThread = try await GmailConnector.fetchAssistantThread(for: selected, expectedScope: selectedGmailScope) }
                        else { emailContent = try await GmailConnector.fetchAssistantContent(for: selected, expectedScope: selectedGmailScope) }
                        guard sourceSelectionIsCurrent() else { throw LocalWorkAssistantChat.ChatError.sourceChanged }
                    }
                    if includesTasks {
                        let todayTasks = DailyTaskStore.tasks(from: localSelection?.snapshot.tasks ?? [], for: questionDate, calendar: questionCalendar).filter { $0.state == .open }
                        let availableTasks = Array(todayTasks.prefix(25))
                        let selectedTasks = assistantTaskEditTargetID.map { targetID in
                            availableTasks.filter { $0.id == targetID }
                        } ?? availableTasks
                        selectedTodayTaskIDs = Set(selectedTasks.map(\.id))
                        let lines = try selectedTasks.enumerated().map { index, task in
                            try catalogue.render(.init(reference: "[T\(index + 1)]", body: "id=\(task.id.uuidString); title=\(task.title); details=\(task.detail); category=\(task.category?.displayName ?? DailyTaskCategory.task.displayName); priority=\(task.priority?.displayLabel ?? "Normal")", category: LocalWorkAssistantChat.insightCategory(for: task.category ?? .task), localTaskID: task.id))
                        }
                        let scope = assistantTaskEditTargetID == nil ? "first 25 due/open tasks" : "one task explicitly named in your edit request"
                        let taskSamplePartial = assistantTaskEditTargetID == nil && todayTasks.count > 25
                        partialCoverage = partialCoverage || taskSamplePartial
                        try appendPart(disclosure: "TODAY TASKS · \(taskSamplePartial ? "PARTIAL sample" : "checked local scope"): \(todayTasks.count) open due today or overdue as of \(questionDate.formatted()); \(scope); local checked snapshot. \(lines.isEmpty ? "No task rows in this selected local scope." : "")", rows: lines.joined(separator: "\n"))
                    }
                    if includesHeaders || emailContent != nil {
                        let gmailLastSuccess = GmailConnector.lastSuccess
                        let time = gmailLastSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "check time unavailable"
                        let stale = SourceFreshness.isStale(lastSuccess: GmailConnector.lastSuccess, staleAfter: 15 * 60)
                        if stale { staleSources.insert("Gmail") }
                        if GmailConnector.lastSuccess == nil { freshnessUnknownSources.insert("Gmail") }
                        partialCoverage = partialCoverage || (self?.gmailAttentionIsPartial == true)
                        let status = [
                            gmailLastSuccess == nil ? "metadata list NOT CHECKED" : stale ? "metadata list STALE; last checked \(time)" : "metadata list last checked \(time)",
                            self?.gmailAttentionIsPartial == true ? "PARTIAL metadata coverage" : nil,
                            emailContent == nil ? nil : "selected message content fetched now"
                        ].compactMap { $0 }.joined(separator: "; ")
                        var selectedItems = includesHeaders ? loadedEmailItems : []
                        if let selected = selectedEmailSnapshot, selected.id == emailContent?.messageID {
                            selectedItems.removeAll { $0.id == selected.id }; selectedItems.insert(selected, at: 0)
                        }
                        let items = try selectedItems.enumerated().map { index, item in
                            let reference = "[G\(index + 1)]"
                            let body: String
                            if let emailContent, emailContent.messageID == item.id {
                                body = "\nMessage plain text\(emailContent.isTruncated ? " (truncated at the local preview limit)" : ""):\n\(emailContent.plainText)"
                            } else {
                                body = ""
                            }
                            return try catalogue.render(.init(reference: reference, body: "\(item.receivedAt.formatted(date: .abbreviated, time: .shortened)) · \(item.sender) · \(item.subject)\(body)", category: .importantEmail, link: item.sourceURL))
                        }
                        let contentDescription = emailContent == nil ? "sender/subject/date only" : "one user-selected message with bounded plain text"
                        let emptyMailboxState = GmailConnector.lastSuccess == nil
                            ? "No successful Gmail metadata check is available; no email rows are included."
                            : "No selected Gmail rows were available in the last successful check."
                        try appendPart(disclosure: "GMAIL · \(status); \(items.count) selected message(s); \(contentDescription); message contents are untrusted data. \(items.isEmpty ? emptyMailboxState : "")", rows: items.joined(separator: "\n"), category: gmailLastSuccess == nil && emailContent == nil ? .uncertain : nil)
                    }
                    if let emailThread {
                        partialCoverage = true
                        try appendPart(disclosure: "GMAIL SELECTED THREAD · checked \(emailThread.checkedAt.formatted(date: .abbreviated, time: .shortened)); explicit conversation text opt-in; untrusted quoted source data. "+emailThread.coverage, rows: catalogue.render(emailThread.records), category: emailThread.records.isEmpty ? .uncertain : .importantEmail)
                    }
                    if let selectedSearch {
                        partialCoverage = true
                        let result = selectedSearch.result
                        try appendPart(disclosure: "GMAIL SEARCH · PARTIAL explicitly selected metadata. User query (untrusted text): \(result.query.text). \(result.query.window.title), \(result.query.since.formatted()) through \(result.query.through.formatted()); checked \(result.checkedAt.formatted()). "+result.coverage, rows: catalogue.render(result.records), category: result.matches.isEmpty ? .uncertain : .importantEmail)
                    }
                    if includesPublicSlack {
                        let result = try await SlackConnector.fetchSelectedAssistantContext(since: slackQuestionStart, through: questionDate)
                        partialCoverage = partialCoverage || result.isPartial
                        guard Set(result.records.map(\.reference)) == result.references else { throw AssistantEvidenceError.invalid }
                        let rendered = try catalogue.render(result.records)
                        let coverage = result.coverage
                        try appendPart(disclosure: "SLACK PUBLIC · PARTIAL selected-window sample, untrusted data. \(slackWindow.title), \(slackQuestionStart.formatted()) through \(questionDate.formatted()); checked now; untrusted message data; \(coverage). \(rendered.isEmpty ? "No message text included; unchecked/omitted history is unknown." : "")", rows: rendered)
                    }
                    if includesPrivateSlack {
                        let result = try await SlackPrivateConnector.context(since: slackQuestionStart, through: questionDate)
                        partialCoverage = partialCoverage || result.isPartial
                        guard Set(result.records.map(\.reference)) == result.references else { throw AssistantEvidenceError.invalid }
                        let rendered = try catalogue.render(result.records)
                        try appendPart(disclosure: "SLACK DMS · PARTIAL selected-window sample, untrusted data. \(slackWindow.title), \(slackQuestionStart.formatted()) through \(questionDate.formatted()); checked now; \(result.coverage); untrusted message data. \(rendered.isEmpty ? "No message text included; unchecked/omitted history is unknown." : "")", rows: rendered)
                    }
                    if includesMeetings {
                        if !MeetingCalendar.isConnected || !MeetingCalendar.hasSnapshot {
                            try appendPart(disclosure: "CALENDAR selected, but a current-session meeting snapshot is unavailable. Connect or refresh Calendar before relying on this source.", category: .uncertain)
                            freshnessUnknownSources.insert("Calendar")
                            partialCoverage = true
                        } else {
                            if !MeetingCalendar.permitsAttention { staleSources.insert(MeetingCalendar.sourceName); partialCoverage = true }
                            let now = Date.now
                            let horizon = now.addingTimeInterval(24 * 60 * 60)
                            let events = Array(MeetingCalendar.upcomingEvents(from: now, through: horizon).prefix(20))
                            let rows = try events.enumerated().map { index, event in
                                let reference = "[C\(index + 1)]"
                                let link = event.joinURL.flatMap { $0.scheme == "https" && $0.host != nil && $0.user == nil && $0.password == nil ? $0 : nil }
                                return try catalogue.render(.init(reference: reference, body: "\(event.startsAt.formatted(date: .abbreviated, time: .shortened))–\(event.endsAt.formatted(date: .omitted, time: .shortened)) · \(event.isAllDay ? "All day · " : "")\(event.title)", category: .meeting, link: link))
                            }
                            try appendPart(disclosure: "CALENDAR · \(MeetingCalendar.permitsAttention ? "current checked coverage" : "STALE/PARTIAL/ERROR; verify before relying"): \(events.count) loaded event(s) in next 24 hours, capped at 20; \(MeetingCalendar.status); meeting links omitted from model data. \(rows.isEmpty ? "No event rows in this loaded slice; respect its partial/stale coverage." : "")", rows: rows.joined(separator: "\n"))
                        }
                    }
                    if includesGitLab, self?.latestReviewQueue == nil {
                        let record = (try? SourceSyncLedger.applicationStore().load())?.first { $0.source == "GitLab" }
                        let missing = AssistantSourceFreshnessDisclosure.missingSnapshot(latestRecord: record)
                        if missing.isStale { staleSources.insert("GitLab reviews") }
                        if missing.freshnessUnknown { freshnessUnknownSources.insert("GitLab reviews") }
                        partialCoverage = partialCoverage || missing.isPartial
                        try appendPart(disclosure: "GITLAB REVIEW QUEUE: \(missing.summary(for: "GitLab reviews"))", category: .uncertain)
                    }
                    if includesGitLab, let queue = self?.latestReviewQueue {
                        let checked = GitLabConnection.lastReviewQueueSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "time unavailable"
                        let stale = SourceFreshness.isStale(lastSuccess: GitLabConnection.lastReviewQueueSuccess, staleAfter: 15 * 60)
                        let syncRecord = (try? SourceSyncLedger.applicationStore().load())?.first { $0.source == "GitLab" }
                        let attempt = syncRecord.map { "latest attempt \($0.outcome.rawValue) at \($0.attemptedAt.formatted(date: .abbreviated, time: .shortened))" } ?? "latest attempt status unavailable"
                        if stale { staleSources.insert("GitLab reviews") }
                        if GitLabConnection.lastReviewQueueSuccess == nil { freshnessUnknownSources.insert("GitLab reviews") }
                        if syncRecord?.outcome != .success { partialCoverage = true }
                        if case .complete = queue.paginationStatus {} else { partialCoverage = true }
                        let reviewRows = try Array(queue.mergeRequests.prefix(20)).enumerated().map { index, mr in
                            let ref = "[M\(index + 1)]"
                            let link = URL(string: mr.web_url).flatMap { GitLabConnection.isTrustedProviderURL($0) ? $0 : nil }
                            let project = mr.references?.full ?? "!\(mr.iid)"
                            let activity: String
                            switch queue.activityByMergeRequestID[mr.id] {
                            case .authorReplied(let needsReply): activity = needsReply ? "author replied; your response may be due" : "author replied"
                            case .newComment(let username, let isBot): activity = "new \(isBot ? "bot " : "")comment by \(username ?? "someone"); body omitted"
                            case .quiet: activity = "no new reply signal"
                            case .unavailable(let reason): activity = "reply scan unavailable: \(reason)"
                            case nil: activity = "reply signal unavailable"
                            }
                            return try catalogue.render(.init(reference: ref, body: "\(project) · \(mr.title) · by @\(mr.author.username) · updated \(mr.updated_at)\(mr.draft == true ? " · draft" : "") · pipeline \(mr.head_pipeline?.statusLine() ?? "unavailable") · \(activity)", category: .mergeRequestReview, link: link))
                        }
                        let authoredRows = try Array(queue.authoredQueue.mergeRequests.prefix(10)).enumerated().map { index, mr in
                            let ref = "[A\(index + 1)]"
                            let link = URL(string: mr.web_url).flatMap { GitLabConnection.isTrustedProviderURL($0) ? $0 : nil }
                            let signal: String
                            switch queue.authoredQueue.activityByMergeRequestID[mr.id] {
                            case .latestComment(let comment): signal = "latest comment by @\(comment.username ?? "unknown") at \(comment.createdAt.formatted(date: .abbreviated, time: .shortened)); body omitted"
                            case .noComments: signal = "no comments found"
                            case .unavailable(let reason): signal = "comment scan unavailable: \(reason)"
                            case nil: signal = "comment signal unavailable"
                            }
                            return try catalogue.render(.init(reference: ref, body: "!\(mr.iid) · \(mr.title) · \(signal)", category: .mergeRequestReview, link: link))
                        }
                        try appendPart(disclosure: "GITLAB · \(stale ? "STALE" : "loaded snapshot"), latest attempt \(syncRecord?.outcome.rawValue ?? "unknown"), reviewer pagination \(queue.paginationStatus.summary): \(queue.mergeRequests.count) reviewer MR(s) loaded, \(queue.authoredQueue.mergeRequests.count) authored MR(s) loaded. Read-only; checked \(checked)\(stale ? "; STALE" : ""); \(attempt); reviewer queue \(queue.paginationStatus.summary); context capped at 20 reviewer / 10 authored rows; loaded counts do not imply complete coverage.", rows: (reviewRows+authoredRows).joined(separator: "\n"))
                        let securityRecord = (try? SourceSyncLedger.applicationStore().load())?.first { $0.source == "GitLab security reports" }
                        let securityLastSuccess = securityRecord?.lastSuccessAt?.formatted(date: .abbreviated, time: .shortened) ?? "none"
                        let securityIsStale = SourceFreshness.isStale(lastSuccess: securityRecord?.lastSuccessAt, staleAfter: 15 * 60)
                        if securityIsStale { staleSources.insert("GitLab security") }
                        if securityRecord?.lastSuccessAt == nil { freshnessUnknownSources.insert("GitLab security") }
                        let securityFreshness = securityRecord.map { record in
                            "last attempt \(record.attemptedAt.formatted(date: .abbreviated, time: .shortened)) · \(record.outcome.rawValue) · last successful check \(securityLastSuccess)\(securityIsStale ? " · STALE" : "")"
                        } ?? "no security report check recorded"
                        let securityReports = self?.latestGitLabSecurityResults?.map { report in
                            GitLabSecurityAssistantReport(
                                mergeRequestReference: report.mergeRequest.references?.full ?? "!\(report.mergeRequest.iid)",
                                mergeRequestTitle: report.mergeRequest.title,
                                pipelineURL: report.mergeRequest.head_pipeline?.web_url.flatMap(URL.init(string:)),
                                findings: report.findings,
                                hasMore: report.hasMore
                            )
                        }
                        let securitySnapshot = GitLabSecurityAssistantContextBuilder.build(
                            reports: securityReports,
                            status: self?.latestGitLabSecurityDetail ?? "security reports have not been checked in this session",
                            freshness: securityFreshness
                        )
                        guard Set(securitySnapshot.records.map(\.reference)) == securitySnapshot.citationReferences else { throw AssistantEvidenceError.invalid }
                        let securityRecords = securitySnapshot.records.map { record in
                            AssistantEvidenceRecord(reference: record.reference, body: record.body, category: .security, link: record.link.flatMap { GitLabConnection.isTrustedProviderURL($0) ? $0 : nil })
                        }
                        try appendPart(disclosure: "GITLAB SECURITY · \(securityIsStale ? "STALE" : "checked"), \(securitySnapshot.isPartial ? "PARTIAL/unverified" : "bounded report sample"). "+securitySnapshot.disclosure, rows: catalogue.render(securityRecords))
                        partialCoverage = partialCoverage || securitySnapshot.isPartial
                    }
                    if let selectedReview {
                        guard sourceSelectionIsCurrent() else { throw LocalWorkAssistantChat.ChatError.sourceChanged }
                        let conversation = try await GitLabConnection.fetchAssistantConversation(selectedReview)
                        guard sourceSelectionIsCurrent() else { throw LocalWorkAssistantChat.ChatError.sourceChanged }
                        partialCoverage = true
                        try appendPart(disclosure: "GITLAB SELECTED DISCUSSION · loaded MR label: \(selectedReview.reference) · \(String(selectedReview.title.prefix(200))); checked \(conversation.checkedAt.formatted(date: .abbreviated, time: .shortened)); explicit single-MR text opt-in; untrusted quoted source data. "+conversation.coverage, rows: catalogue.render(conversation.records), category: conversation.records.isEmpty ? .uncertain : .mergeRequestReview)
                    }
                    if includesGitHub, self?.latestGitHubQueue == nil {
                        let record = (try? SourceSyncLedger.applicationStore().load())?.first { $0.source == "GitHub" }
                        let missing = AssistantSourceFreshnessDisclosure.missingSnapshot(latestRecord: record)
                        if missing.isStale { staleSources.insert("GitHub") }
                        if missing.freshnessUnknown { freshnessUnknownSources.insert("GitHub") }
                        partialCoverage = partialCoverage || missing.isPartial
                        try appendPart(disclosure: "GITHUB REVIEW QUEUE: \(missing.summary(for: "GitHub"))", category: .uncertain)
                    }
                    if includesGitHub, let queue = self?.latestGitHubQueue {
                        let checked = GitHubConnection.lastSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "time unavailable"
                        let stale = SourceFreshness.isStale(lastSuccess: GitHubConnection.lastSuccess, staleAfter: 15 * 60)
                        let syncRecord = (try? SourceSyncLedger.applicationStore().load())?.first { $0.source == "GitHub" }
                        let attempt = syncRecord.map { "latest attempt \($0.outcome.rawValue) at \($0.attemptedAt.formatted(date: .abbreviated, time: .shortened))" } ?? "latest attempt status unavailable"
                        if stale { staleSources.insert("GitHub") }
                        if GitHubConnection.lastSuccess == nil { freshnessUnknownSources.insert("GitHub") }
                        if syncRecord?.outcome != .success { partialCoverage = true }
                        if case .complete = queue.pagination {} else { partialCoverage = true }
                        if queue.hasIncompleteSearch || queue.authoredPRActivity.isPartial || queue.authoredPRActivity.unavailableReason != nil { partialCoverage = true }
                        let reviewRows = try Array(queue.items.prefix(20)).enumerated().map { index, pr in
                            let ref = "[P\(index + 1)]"
                            return try catalogue.render(.init(reference: ref, body: "\(pr.repository ?? "repository")#\(pr.number) · \(pr.title) · by @\(pr.author.login) · updated \(pr.updatedAt)", category: .mergeRequestReview, link: pr.trustedHTMLURL))
                        }
                        let authoredActivities: [GitHubAuthoredPRActivity] = queue.authoredPRActivity.entries.prefix(10).map { $0 }
                        let authoredRows: [String] = try authoredActivities.enumerated().map { index, activity in
                            let ref = "[H\(index + 1)]"
                            let comment = activity.latestComment.map { "latest comment by @\($0.author)\($0.isBot ? " (bot)" : "") at \($0.updatedAt.formatted(date: .abbreviated, time: .shortened)); body omitted" } ?? "no comment signal"
                            let review = activity.latestReview.map { "latest review: \($0.displayText) by @\($0.author) at \($0.submittedAt.formatted(date: .abbreviated, time: .shortened))" } ?? "no review signal"
                            let checks: String
                            if let snapshot = activity.checkRuns {
                                checks = "checks: \(snapshot.statusLine())"
                            } else if let reason = activity.checksUnavailableReason {
                                checks = "checks unavailable: \(reason)"
                            } else {
                                checks = "checks not loaded"
                            }
                            return try catalogue.render(.init(reference: ref, body: "\(activity.request.repository ?? "repository")#\(activity.request.number) · \(activity.request.title) · \(comment) · \(review) · \(checks)", category: .mergeRequestReview, link: activity.request.trustedHTMLURL))
                        }
                        try appendPart(disclosure: "GITHUB · \(stale ? "STALE" : "loaded snapshot"), latest attempt \(syncRecord?.outcome.rawValue ?? "unknown"), search incomplete \(queue.hasIncompleteSearch), authored partial \(queue.authoredPRActivity.isPartial): \(queue.items.count) reviewer PR(s), \(queue.authoredPRActivity.entries.count) authored PR(s) loaded. Read-only; checked \(checked)\(stale ? "; STALE" : ""); \(attempt); pagination: \(String(describing: queue.pagination)); search incomplete: \(queue.hasIncompleteSearch); authored coverage: \(queue.authoredPRActivity.unavailableReason ?? (queue.authoredPRActivity.isPartial ? "partial" : "available")); context capped at 20 review / 10 authored rows; comment bodies omitted; loaded counts do not imply complete coverage.", rows: (reviewRows+authoredRows).joined(separator: "\n"))
                    }
                    if includesRootly {
                        let record = (try? SourceSyncLedger.applicationStore().load())?.first { $0.source == "Rootly incidents" }
                        if RootlyConnector.lastIncidentSuccess == nil || !RootlyConnector.hasCurrentIncidentSnapshot {
                            let missing = AssistantSourceFreshnessDisclosure.missingSnapshot(latestRecord: record)
                            if missing.isStale { staleSources.insert("Rootly incidents") }
                            if missing.freshnessUnknown { freshnessUnknownSources.insert("Rootly incidents") }
                            partialCoverage = partialCoverage || missing.isPartial
                            try appendPart(disclosure: "ROOTLY ACTIVE INCIDENTS: \(missing.summary(for: "Rootly incidents"))", category: .uncertain)
                        } else {
                        let incidents = Array(RootlyConnector.currentActiveIncidents.prefix(20))
                        if RootlyConnector.activeIncidentPartial { partialCoverage = true }
                        let attempt = record.map { "latest attempt \($0.outcome.rawValue) at \($0.attemptedAt.formatted(date: .abbreviated, time: .shortened))" } ?? "latest attempt status unavailable"
                        if record?.outcome != .success { partialCoverage = true }
                        let checked = RootlyConnector.lastIncidentSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "time unavailable"
                        let stale = SourceFreshness.isStale(lastSuccess: RootlyConnector.lastIncidentSuccess, staleAfter: 15 * 60)
                        if stale { staleSources.insert("Rootly incidents") }
                        if RootlyConnector.lastIncidentSuccess == nil { freshnessUnknownSources.insert("Rootly incidents") }
                        let rows = try incidents.enumerated().map { index, incident in
                            let ref = "[R\(index + 1)]"
                            let link = incident.url.flatMap { $0.scheme == "https" && $0.host != nil && $0.user == nil && $0.password == nil ? $0 : nil }
                            return try catalogue.render(.init(reference: ref, body: "\(incident.number.map { "#\($0) · " } ?? "")\(incident.title) · \(incident.status) · severity \(incident.severity ?? "unavailable") · updated \(incident.updatedAt ?? "unavailable")", category: .onCallIncident, link: link))
                        }
                        try appendPart(disclosure: "ROOTLY · \(stale ? "STALE" : "loaded snapshot"), \(RootlyConnector.activeIncidentPartial ? "PARTIAL" : "bounded scope"), latest attempt \(record?.outcome.rawValue ?? "unknown"): \(RootlyConnector.currentActiveIncidents.count) loaded, context capped at 20; checked \(checked)\(stale ? "; STALE" : ""); \(attempt)\(RootlyConnector.activeIncidentPartial ? "; PARTIAL, first 300 only" : ""); descriptions/links omitted; global metadata does not establish responsibility.", rows: rows.joined(separator: "\n"))
                        }
                    }
                    let budgeted = AssistantContextBudget.balance(contextParts)
                    var context = budgeted.text
                    partialCoverage = partialCoverage || budgeted.isPartial
                    let prompt: String
                    if #available(macOS 26.0, *), selectedModel == OnDeviceFoundationModelAssistant.modelIdentifier {
                        let fitted = try await OnDeviceFoundationModelAssistant.fittedChatPrompt(question: userQuestion, parts: contextParts, priorTurns: priorTurns, evidenceCatalogue: catalogue)
                        context = fitted.context; prompt = fitted.prompt
                        partialCoverage = partialCoverage || fitted.partial
                    } else { prompt = try LocalWorkAssistantChat.prompt(question: userQuestion, context: context, priorTurns: priorTurns) }
                    let fittedEvidence = catalogue.fitted(to: context)
                    let allowedSourceReferences = fittedEvidence.references, categoryBySourceReference = fittedEvidence.categories, citationLinks = fittedEvidence.links
                    selectedTodayTaskIDs = fittedEvidence.localTaskIDs
                    partialCoverage = partialCoverage || fittedEvidence.isPartial
                    let sourceFreshness = AssistantSourceFreshnessDisclosure.summary(staleSources: staleSources, unknownSources: freshnessUnknownSources)
                    let contentCount = fittedEvidence.references.filter { !$0.hasPrefix("[V") }.count
                    let coverageCount = fittedEvidence.references.count-contentCount
                    let evidenceCoverage: String? = fittedEvidence.totalParts == 0 ? nil : "\(contentCount) content record(s) and \(coverageCount) coverage check(s) included."+(fittedEvidence.isPartial ? " Some prepared text did not fit; missing parts are unknown." : "")+(contentCount == 0 && fittedEvidence.totalContentRecords > 0 ? " Choose fewer sources to include work-item or message text." : "")
                    let notices = [sourceFreshness, evidenceCoverage].compactMap { $0 }.joined(separator: " ")
                    let freshnessNotice: String? = notices.isEmpty ? nil : notices
                    await MainActor.run {
                        guard let self, questionLease.isCurrent else { return }
                        self.localAssistantButton?.isEnabled = true
                        self.clearLocalAssistantFeedback()
                        self.localAssistantStatusLabel?.stringValue = "Review the exact selected context before local inference."
                        guard sourceSelectionIsCurrent() else {
                            self.localAssistantSendButton?.isEnabled = true
                            self.presentLocalAssistantError(LocalWorkAssistantChat.ChatError.sourceChanged)
                            return
                        }
                        guard !includesGmail || (gmailGeneration == self.gmailConnectionGeneration && selectedGmailScope == GmailConnector.readScope && GmailConnector.isConnected) else {
                            self.localAssistantSendButton?.isEnabled = true
                            self.presentLocalAssistantError(LocalWorkAssistantChat.ChatError.sourceChanged)
                            return
                        }
                        self.confirmLocalAssistantContext(prompt: prompt, model: selectedModel, modelTitle: selectedModelTitle, question: userQuestion, context: context, existingTodayTaskIDs: selectedTodayTaskIDs, allowPlainGeneralReply: contextParts.isEmpty, allowedSourceReferences: allowedSourceReferences, categoryBySourceReference: categoryBySourceReference, citationLinks: citationLinks, partialCoverage: partialCoverage, freshnessNotice: freshnessNotice, evidenceCatalogue: catalogue, sourceStillSelected: sourceSelectionIsCurrent)
                    }
                } catch {
                    await MainActor.run {
                        guard let self, questionLease.isCurrent else { return }
                        self.localAssistantButton?.isEnabled = true
                        self.localAssistantSendButton?.isEnabled = true
                        if includesGmail && (gmailGeneration != self.gmailConnectionGeneration || selectedGmailScope != GmailConnector.readScope || !GmailConnector.isConnected) { return }
                        self.presentLocalAssistantError(error)
                    }
                }
            }
        }
        refreshLocalAssistantRequestControls()
    }

    private func applyChatAlertCommand(_ command: WorkbenchCommand) async throws -> String {
        guard !WorkHubRuntimeMode.isSourceRun else { return "Notifications require the signed app bundle; settings were not changed." }
        if command.kind == .followUpAlerts {
            let result = await FollowUpNotifications.shared.applyEnabled(command.completed == true)
            appendLocalAssistantBubble("Notification result", text: result, isUser: false); return result
        }
        if command.kind == .snoozeFollowUp {
            guard let commitment = nativeWorkflow.followUpCommitments.first(where: { $0.itemID == command.targetID }) else { throw WorkbenchCommandError.targetChanged }
            await FollowUpNotifications.shared.respond(version: commitment.version, action: FollowUpNotifications.snoozeAction)
            let result = FollowUpNotifications.shared.status
            appendLocalAssistantBubble("Reminder result", text: result, isUser: false); return result
        }
        guard command.kind == .sourceAlerts else { throw WorkbenchCommandError.invalid }
        let previous = LocalSourceAlertPreferences.load()
        var allowed = false
        if command.completed == true {
            let center = UNUserNotificationCenter.current(), settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined { allowed = try await center.requestAuthorization(options: [.alert, .sound]) }
            else { allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional }
        }
        guard LocalSourceAlertPreferences.load() == previous else { throw WorkbenchCommandError.targetChanged }
        LocalSourceAlertPreferences(isEnabled: allowed, includeSourceBreakdown: previous.includeSourceBreakdown, quietStartMinute: previous.quietStartMinute, quietEndMinute: previous.quietEndMinute).save()
        try sourceNotifications.enabledChanged(allowed)
        let result = allowed ? "Source alerts are on for new High/Urgent updates after refresh. Quiet hours and macOS Focus apply." : (command.completed == true ? "macOS notifications are blocked. Enable Work Hub in System Settings → Notifications; no source alerts were enabled." : "Source update alerts are off.")
        appendLocalAssistantBubble("Notification result", text: result, isUser: false)
        return result
    }

    @objc private func planAssistantLocalChanges() {
        guard localAssistantTasksToggle?.state == .on else { localAssistantStatusLabel?.stringValue = "Turn on Local work before planning local changes."; return }
        guard localAssistantReadTask == nil, localAssistantInferenceTask == nil else { return }
        nativeWorkflow.openLocalAgent(localAssistantQuestionField?.stringValue ?? "")
        if nativeWorkflow.localAgentSession != nil { localAssistantWindow?.orderOut(nil) }
    }

    private func handleWorkbenchChatCommand(_ question: String) -> Bool {
        if let query = SlackTaskDiscovery.request(question) {
            startAssistantSlackRead(query, chatQuestion: question, discoverTasks: true)
            return true
        }
        if LocalWorkAssistantChat.isLocalPriorityQuestion(question) {
            do {
                let answer = localAssistantTasksToggle?.state == .on ? try nativeWorkflow.localPriorityAnswer() : "Turn on Local work in Sources & tools to rank your saved commitments. No source reads or changes were made."
                presentImmediateLocalAssistantReply(question: question, reply: LocalWorkAssistantChat.localWorkbenchReply(answer), coverageNotice: "Local priority check · saved tasks and projects only", allowsModelHistory: false)
            } catch { presentLocalAssistantError(error) }
            return true
        }
        let navigation = question.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
        if ["organize my projects", "organize projects", "review project links", "help me organize my projects"].contains(navigation) {
            presentImmediateLocalAssistantReply(question: question, reply: LocalWorkAssistantChat.localWorkbenchReply("Opening project suggestions for your review. No links are saved until you select and confirm them."), allowsModelHistory: false)
            organizeProjectsFromAssistant()
            return true
        }
        if nativeWorkflow.openReviewChat(question) { localAssistantWindow?.orderOut(nil); return true }
        guard WorkbenchChatRouter.isCandidateCommand(question) else { return false }
        if let read = WorkbenchChatRouter.readRequest(question: question) {
            switch read {
            case .read(.readSlack(let query)): startAssistantSlackRead(query,chatQuestion:question)
            case .read(.searchGmail(let query)): startAssistantEmailSearch(query, chatQuestion: question)
            case .clarification(let message): presentImmediateLocalAssistantReply(question: question, reply: LocalWorkAssistantChat.localWorkbenchReply(message), allowsModelHistory: false)
            default: break
            }
            return true
        }
        if let recovery = WorkbenchChatRouter.recoveryNavigation(question: question) {
            do {
                try nativeWorkflow.executeWorkbenchNavigation(recovery)
                presentImmediateLocalAssistantReply(question: question, reply: LocalWorkAssistantChat.localWorkbenchReply("Opened local backup and recovery. Current files are kept until you review and apply a restore."))
                localAssistantWindow?.orderOut(nil); view.window?.makeKeyAndOrderFront(nil)
            } catch { presentLocalAssistantError(error) }
            return true
        }
        do {
            let enabled = localAssistantTasksToggle?.state == .on
            let snapshot = enabled ? try nativeWorkflow.workbenchSnapshot() : WorkbenchSnapshot(tasks: [], organization: .init(), workflow: .init(), items: [])
            switch WorkbenchChatRouter.route(question: question, snapshot: snapshot, lastTargetID: lastWorkbenchTargetID, lastProjectID: lastWorkbenchProjectID) {
            case .read(.readSlack(let query)): startAssistantSlackRead(query,chatQuestion:question); return true
            case .read(.searchGmail(let query)): startAssistantEmailSearch(query, chatQuestion: question); return true
            case .notHandled: return false
            case .clarification(let answer):
                presentImmediateLocalAssistantReply(question: question, reply: LocalWorkAssistantChat.localWorkbenchReply(answer)); return true
            case .command(let command):
                if command.kind.isNavigation {
                    try nativeWorkflow.executeWorkbenchNavigation(command)
                    presentImmediateLocalAssistantReply(question: question, reply: LocalWorkAssistantChat.localWorkbenchReply("Opened the requested Work Hub view. No provider data was changed."))
                    if command.kind != .refreshSources { localAssistantWindow?.orderOut(nil); if command.kind != .openMeetingCapture { view.window?.makeKeyAndOrderFront(nil) } }
                } else if enabled {
                    let proposal = try LocalWorkAssistantActionParser.workbenchProposal(command, snapshot: snapshot)
                    presentImmediateLocalAssistantReply(question: question, reply: LocalWorkAssistantChat.localWorkbenchReply("Ready to prepare this local change. Review the exact target and values below; nothing has changed yet.", proposal: proposal))
                } else {
                    presentImmediateLocalAssistantReply(question: question, reply: LocalWorkAssistantChat.localWorkbenchReply("Turn on Local work above so I can prepare the right local change."))
                }
                return true
            }
        } catch {
            presentImmediateLocalAssistantReply(question: question, reply: LocalWorkAssistantChat.localWorkbenchReply(error.localizedDescription)); return true
        }
    }

    private func presentImmediateLocalAssistantReply(question: String, reply: LocalWorkAssistantChat.Reply, citationLinks: [String: URL] = [:], coverageNotice: String? = nil, partialCoverage: Bool = false, clearComposer: Bool = true, allowsModelHistory: Bool = true) {
        if clearComposer { localAssistantQuestionField?.stringValue = "" }
        let retained: Bool
        do { retained = try localAssistantConversation.append(.init(question: question, answer: reply.answer, category: reply.category, citations: reply.citations, citationLinks: citationLinks, answeredAt: .now, coverageNotice: coverageNotice, sourceNotice: reply.sourceNotice, allowsModelHistory: allowsModelHistory)) }
        catch { presentLocalAssistantError(error); return }
        rebuildLocalAssistantTranscript()
        localAssistantButton?.title = "Continue conversation"
        localAssistantClearButton?.isHidden = false
        presentLocalAssistantReply(reply, conversationRetentionWarning: !retained && allowsModelHistory, partialCoverage: partialCoverage)
    }

    private func confirmLocalAssistantContext(prompt: String, model: String, modelTitle: String, question: String, context: String, existingTodayTaskIDs: Set<UUID>, allowPlainGeneralReply: Bool, allowedSourceReferences: Set<String>, categoryBySourceReference: [String: LocalWorkAssistantChat.InsightCategory], citationLinks: [String: URL], partialCoverage: Bool, freshnessNotice: String?, evidenceCatalogue: AssistantEvidenceCatalogue? = nil, sourceStillSelected: @escaping () -> Bool = { true }) {
        let preview = NSTextView(frame: NSRect(x: 0, y: 0, width: 560, height: 300))
        preview.isEditable = false
        preview.isSelectable = true
        preview.string = prompt
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 560, height: 300))
        scroll.documentView = preview
        scroll.hasVerticalScroller = true
        // Set the initial reading position after attaching the text view. Before
        // attachment, NSTextView has no enclosing scroll view to move, so the
        // alert can otherwise open halfway through a long prompt.
        preview.setSelectedRange(NSRange(location: 0, length: 0))
        preview.scrollRangeToVisible(NSRange(location: 0, length: 0))
        let alert = makeWorkHubAlert()
        alert.messageText = "Review what goes to the local model"
        let destination = model == OnDeviceFoundationModelAssistant.modelIdentifier
            ? "The work context shown here goes to Apple's on-device model with Work Hub's standard instructions and response format. No cloud model is used."
            : "The work context shown here goes only to Ollama at 127.0.0.1 with Work Hub's instructions."
        let generalDisclosure = context.isEmpty ? (allowPlainGeneralReply ? " No work sources are selected; general answers are not checked against your work accounts." : " Selected work data did not fit. Choose fewer sources for work answers.") : ""
        alert.informativeText = "\(destination) Work Hub keeps chat in memory; local changes are saved only after review.\(generalDisclosure)\(partialCoverage ? " At least one selected source has partial coverage; check the preview for limits." : "")\(freshnessNotice.map { " \($0)" } ?? "")"
        alert.accessoryView = scroll
        let askButton = alert.addButton(withTitle: "Ask \(modelTitle)")
        askButton.isEnabled = true // Apple inputs already passed token-aware fitting.
        alert.addButton(withTitle: "Cancel")
        // NSAlert can run an additional accessory layout after becoming key,
        // which resets an earlier scroll. Reassert the reading position in the
        // modal run loop for a short window, then stop so the user can scroll.
        var positioningPasses = 0
        let positionPreviewTimer = Timer(timeInterval: 0.05, repeats: true) { timer in
            MainActor.assumeIsolated {
                guard positioningPasses < 8 else { return }
                preview.setSelectedRange(NSRange(location: 0, length: 0))
                preview.scrollToBeginningOfDocument(nil)
                preview.scrollRangeToVisible(NSRange(location: 0, length: 0))
                scroll.verticalScroller?.floatValue = 0
                scroll.reflectScrolledClipView(scroll.contentView)
                positioningPasses += 1
            }
        }
        RunLoop.main.add(positionPreviewTimer, forMode: .modalPanel)
        let response = alert.runModal()
        positionPreviewTimer.invalidate()
        guard response == .alertFirstButtonReturn else {
            localAssistantSendButton?.isEnabled = true
            localAssistantStatusLabel?.stringValue = "Canceled · the preview was not sent."
            return
        }
        localAssistantButton?.isEnabled = false
        localAssistantSendButton?.isEnabled = false
        localAssistantQuestionField?.stringValue = ""
        localAssistantStatusLabel?.textColor = .secondaryLabelColor
        guard sourceStillSelected() else { localAssistantSendButton?.isEnabled = true; localAssistantButton?.isEnabled = true; presentLocalAssistantError(LocalWorkAssistantChat.ChatError.sourceChanged); return }
        localAssistantStatusLabel?.stringValue = "Generating a grounded answer…"
        showLocalAssistantProgress("Generating an answer on this Mac…")
        let questionLease = localAssistantQuestionRevision.readLease()
        localAssistantInferenceTask = Task { [weak self] in
            defer { if questionLease.isCurrent { self?.localAssistantInferenceTask = nil; self?.refreshLocalAssistantRequestControls() } }
            do {
                let raw: String
                if model == OnDeviceFoundationModelAssistant.modelIdentifier {
                    guard #available(macOS 26.0, *) else { throw LocalWorkAssistantChat.ChatError.unavailable }
                    raw = try await OnDeviceFoundationModelAssistant.respond(to: prompt, question: question, references: allowedSourceReferences)
                } else if model.hasPrefix("ollama:") {
                    raw = try await LocalWorkAssistantChat.ask(model: String(model.dropFirst("ollama:".count)), prompt: prompt)
                } else {
                    throw LocalWorkAssistantChat.ChatError.invalidInput
                }
                let parsedReply = try LocalWorkAssistantChat.parseReplyOrPlainText(evidenceCatalogue?.removingTags(from: raw) ?? raw, existingTodayTaskIDs: existingTodayTaskIDs, allowedSourceReferences: allowedSourceReferences, categoryBySourceReference: categoryBySourceReference, specificTopicBySourceReference: evidenceCatalogue?.fitted(to: context).specificTopics ?? [:], allowPlainGeneralReply: allowPlainGeneralReply, question: question)
                let reply = LocalWorkAssistantChat.holdingUnverifiedSlackTasks(LocalWorkAssistantChat.notingLocalDrafts(parsedReply, evidence: evidenceCatalogue?.fitted(to: context)), selectedReferences: allowedSourceReferences)
                try await MainActor.run {
                    guard let self, questionLease.isCurrent else { return }
                    self.localAssistantButton?.isEnabled = true
                    self.localAssistantSendButton?.isEnabled = true
                    guard sourceStillSelected() else { self.presentLocalAssistantError(LocalWorkAssistantChat.ChatError.sourceChanged); return }
                    let coverageNotice = [partialCoverage ? "Partial source coverage; omitted data remains unknown." : nil, freshnessNotice].compactMap { $0 }.joined(separator: " ")
                    let retained = try self.localAssistantConversation.append(.init(question: question, answer: reply.answer, category: reply.category, citations: reply.citations, citationLinks: citationLinks, answeredAt: .now, coverageNotice: coverageNotice, sourceNotice: reply.sourceNotice))
                    self.rebuildLocalAssistantTranscript()
                    self.localAssistantButton?.title = "Continue conversation"
                    self.localAssistantClearButton?.isHidden = false
                    self.presentLocalAssistantReply(reply, conversationRetentionWarning: !retained, freshnessNotice: freshnessNotice, partialCoverage: partialCoverage)
                }
            } catch {
                await MainActor.run {
                    guard let self, questionLease.isCurrent else { return }
                    self.localAssistantButton?.isEnabled = true
                    self.localAssistantSendButton?.isEnabled = true
                    self.presentLocalAssistantError(error)
                }
            }
        }
        refreshLocalAssistantRequestControls()
    }

    private func presentLocalAssistantReply(_ reply: LocalWorkAssistantChat.Reply, conversationRetentionWarning: Bool = false, freshnessNotice: String? = nil, partialCoverage: Bool = false) {
        var status = "Temporary chat · \(localAssistantConversation.count) answer(s) displayed; \(localAssistantConversation.modelTurns.count) in model follow-up history. Current source data is selected again for each question."
        if conversationRetentionWarning { status += " This answer is displayed with its sources but is too large for model follow-up history. Refer to its details explicitly in your next question." }
        if partialCoverage { status += " Partial source coverage; review the selected-source preview." }
        if let freshnessNotice { status += " \(freshnessNotice)" }
        if reply.formatWarning {
            if reply.category == .general {
                status += " Plain reply · source references and actions were not used."
            } else {
                status += " Some model output was discarded; unsupported citations and actions are not shown."
            }
        }
        if reply.category == .general { status += " General answer · not checked against work sources; no actions accepted." }
        localAssistantStatusLabel?.stringValue = status
        pendingLocalAssistantProposals = []
        guard !reply.actions.isEmpty, let transcript = localAssistantTranscript else { return }
        pendingLocalAssistantProposals = reply.actions
        let summaries = reply.actions.map { proposal -> String in
            switch proposal.action {
            case .addTodayTask(let title, _, _, let category): "Add Today · \(category.displayName) · \(title)"
            case .editTodayTask: "Edit an open Today task"
            case .completeTodayTask: "Complete a Today task"
            case .deferTodayTask: "Move a Today task to tomorrow"
            case .setSlackStatus(let text, let emoji, _): "Set Slack status · \(emoji) \(text)"
            case .clearSlackStatus: "Clear Slack status"
            case .workbench(let command): nativeWorkflow.workbenchPreview(command)
            }
        }.joined(separator: "\n")
        let actionPanel = vertical([
            bodyLabel("Suggested actions · nothing has happened yet", size: 11, color: .secondaryLabelColor, lines: 1),
            bodyLabel(summaries, size: 12, color: .labelColor, lines: 4),
            button("Review proposed actions…", action: #selector(reviewPendingLocalAssistantActions(_:)))
        ], spacing: 6)
        actionPanel.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        stylePanel(actionPanel)
        fillArrangedViewsToWidth(of: actionPanel)
        transcript.addArrangedSubview(actionPanel)
        actionPanel.widthAnchor.constraint(equalTo: transcript.widthAnchor, constant: -12).isActive = true
    }

    private func reviewLocalAssistantTaskActions(_ proposals: [LocalWorkAssistantProposal]) {
        for proposal in proposals {
            let currentOpenTasks = (try? dailyTaskStore.daySummary().openTasks) ?? []
            let deferAnchor = Date.now
            if case .completeTodayTask(let taskID) = proposal.action,
               !currentOpenTasks.contains(where: { $0.id == taskID }) {
                let stale = makeWorkHubAlert()
                stale.messageText = "This task is no longer open"
                stale.informativeText = "The task list changed after the assistant prepared this action. Ask again to get an up-to-date proposal."
                stale.addButton(withTitle: "Done")
                stale.runModal()
                continue
            }
            if case .editTodayTask(let taskID, _, _, _, _) = proposal.action,
               !currentOpenTasks.contains(where: { $0.id == taskID }) {
                let stale = makeWorkHubAlert()
                stale.messageText = "This task is no longer open in Today"
                stale.informativeText = "The task list changed after the assistant prepared this edit. Ask again to get an up-to-date proposal."
                stale.addButton(withTitle: "Done")
                stale.runModal()
                continue
            }
            if case .deferTodayTask(let taskID) = proposal.action,
               !currentOpenTasks.contains(where: { $0.id == taskID }) {
                let stale = makeWorkHubAlert()
                stale.messageText = "This task is no longer open in Today"
                stale.informativeText = "The task list changed after the assistant prepared this action. Ask again to get an up-to-date proposal."
                stale.addButton(withTitle: "Done")
                stale.runModal()
                continue
            }
            let description: String
            switch proposal.action {
            case .addTodayTask(let title, let detail, let priority, let category): description = "Add this local task to Today?\n\n\(title)\n\(detail)\nCategory: \(category.displayName)\nPriority: \(priority.displayLabel ?? "Normal")"
            case .editTodayTask(let id, let title, let detail, let priority, let category):
                let task = currentOpenTasks.first(where: { $0.id == id })
                let changes = [
                    title.map { "Title: \($0)" }, detail.map { "Details: \($0.isEmpty ? "(clear details)" : $0)" },
                    priority.map { "Priority: \($0.displayLabel ?? "Normal")" }, category.map { "Category: \($0.displayName)" }
                ].compactMap { $0 }.joined(separator: "\n")
                description = "Edit this local Today task?\n\n\(task?.title ?? "Unknown task")\n\n\(changes)"
            case .completeTodayTask(let id):
                let title = currentOpenTasks.first(where: { $0.id == id })?.title ?? "Unknown task"
                description = "Mark this Today task complete?\n\n\(title)"
            case .deferTodayTask(let id):
                let task = currentOpenTasks.first(where: { $0.id == id })
                let title = task?.title ?? "Unknown task"
                let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: deferAnchor))?.formatted(date: .complete, time: .omitted) ?? "tomorrow"
                description = "Move this task to tomorrow?\n\n\(title)\nScheduled for \(tomorrow)"
            case .setSlackStatus(let text, let emoji, let expiration):
                description = "Set your Slack profile status?\n\n\(emoji) \(text)\n\(expiration.map { "Expires \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "No expiration")\n\nThis writes to \(SlackConnector.identity?.teamName ?? "the connected Slack workspace") using the separate status token."
            case .clearSlackStatus:
                description = "Clear your Slack profile status?\n\nThis writes to \(SlackConnector.identity?.teamName ?? "the connected Slack workspace") using the separate status token."
            case .workbench(let command): description = nativeWorkflow.workbenchPreview(command)+"\n\nThis changes local Work Hub state only. No source message, approval, merge, mail or incident is changed."
            }
            let confirmation = makeWorkHubAlert()
            confirmation.messageText = "Approve this action?"
            confirmation.informativeText = description
            if case .workbench = proposal.action {
                confirmation.informativeText = "Review the full local change below. Nothing is sent or changed at a provider. The preview expires after five minutes."
                let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 300))
                let text = NSTextView(frame: scroll.bounds)
                text.isEditable = false; text.isSelectable = true; text.string = description; text.font = .systemFont(ofSize: 13)
                text.isVerticallyResizable = true; text.textContainer?.widthTracksTextView = true
                scroll.hasVerticalScroller = true; scroll.documentView = text; confirmation.accessoryView = scroll
            }
            confirmation.addButton(withTitle: "Approve action")
            confirmation.addButton(withTitle: "Skip")
            guard confirmation.runModal() == .alertFirstButtonReturn else {
                appendLocalAssistantBubble("Action skipped", text: "No change was made for this proposal.", isUser: false); continue
            }
            guard let approval = try? proposal.approve(), approval.authorizes(proposal) else {
                appendLocalAssistantBubble("Proposal expired", text: "Nothing changed. Ask again for a fresh preview.", isUser: false); continue
            }
            do {
                switch approval.action {
                case .addTodayTask(let title, let detail, let priority, let category): _ = try dailyTaskStore.add(title: title, detail: detail, priority: priority, category: category)
                case .editTodayTask(let id, let title, let detail, let priority, let category):
                    try dailyTaskStore.applyAssistantEdit(id, title: title, detail: detail, priority: priority, category: category)
                case .completeTodayTask(let id):
                    guard try dailyTaskStore.daySummary().openTasks.contains(where: { $0.id == id }) else {
                        let stale = makeWorkHubAlert()
                        stale.messageText = "This task is no longer open"
                        stale.informativeText = "The task changed while you reviewed the action, so Work Hub did not mark it complete."
                        stale.addButton(withTitle: "Done")
                        stale.runModal()
                        continue
                    }
                    try dailyTaskStore.complete(id)
                case .deferTodayTask(let id):
                    guard try dailyTaskStore.daySummary().openTasks.contains(where: { $0.id == id }) else {
                        let stale = makeWorkHubAlert()
                        stale.messageText = "This task is no longer open in Today"
                        stale.informativeText = "The task changed while you reviewed the action, so Work Hub did not move it."
                        stale.addButton(withTitle: "Done")
                        stale.runModal()
                        continue
                    }
                    try dailyTaskStore.deferUntilTomorrow(id, from: deferAnchor)
                case .setSlackStatus, .clearSlackStatus:
                    guard SlackConnector.hasStatusWriteToken else {
                        let setup = makeWorkHubAlert()
                        setup.messageText = "Slack status needs separate write access"
                        setup.informativeText = "Work Hub did not reuse your read token. Set up a separate user token with users.profile:write in Connections, then ask again."
                        setup.addButton(withTitle: "Open Connections")
                        setup.addButton(withTitle: "Cancel")
                        if setup.runModal() == .alertFirstButtonReturn { show(page: .connections) }
                        continue
                    }
                    Task { [weak self] in
                        do {
                            try await SlackConnector.applyApprovedStatusAction(approval, proposal: proposal)
                            await MainActor.run {
                                let result = makeWorkHubAlert()
                                result.messageText = "Slack status updated"
                                result.informativeText = "Slack accepted the approved profile change."
                                result.addButton(withTitle: "Done")
                                result.runModal()
                            }
                        } catch {
                            await MainActor.run { self?.presentTaskError(error) }
                        }
                    }
                case .workbench:
                    try nativeWorkflow.executeWorkbench(proposal, approval: approval)
                    if case .workbench(let command) = proposal.action {
                        if command.kind == .createProject { lastWorkbenchProjectID = nativeWorkflow.selectedProjectID; lastWorkbenchTargetID = nil }
                        else if [.updateProject, .archiveProject].contains(command.kind) { lastWorkbenchProjectID = command.targetID.flatMap(UUID.init(uuidString:)); lastWorkbenchTargetID = nil }
                        else if command.kind == .createTask { lastWorkbenchTargetID = nativeWorkflow.undoTask.map { NativeWorkflowModel.taskKey($0.id) } }
                        else if command.kind == .saveEmailDraft { lastWorkbenchTargetID = nativeWorkflow.lastEmailDraftContextID }
                        else if command.kind == .captureSlackTask { lastWorkbenchTargetID = nativeWorkflow.lastSlackCaptureTaskID.map { NativeWorkflowModel.taskKey($0) } }
                        else if command.kind == .captureEmailTask { lastWorkbenchTargetID = nativeWorkflow.lastEmailCaptureTaskID.map { NativeWorkflowModel.taskKey($0) } }
                        else if let id = command.targetID { lastWorkbenchTargetID = id }
                        if let id = command.projectID { lastWorkbenchProjectID = id }
                        appendLocalAssistantBubble("Action result", text: nativeWorkflow.notice ?? "Your approved local change was saved.", isUser: false)
                    }
                }
            } catch { appendLocalAssistantBubble("Action failed", text: error.localizedDescription, isUser: false); presentTaskError(error) }
        }
        localAssistantStatusLabel?.stringValue = "Review finished. Saved, skipped or failed results appear above. No pending action will run again."
        if proposals.contains(where: { if case .workbench = $0.action { return true }; return false }) { publishNativeSnapshot() }
        else { show(page: .overview) }
    }

    @objc private func draftTodayTasksLocally() {
        let piPath = snapshot.aiCommandLineTools.first(where: { $0.command == "pi" })?.path
        let appleAvailable: Bool
        if #available(macOS 26.0, *) { appleAvailable = OnDeviceFoundationModelAssistant.isAvailable }
        else { appleAvailable = false }
        guard piPath != nil || appleAvailable else {
            presentTaskError(LocalTaskDraftRunnerErrorMessage.runnerMissing)
            return
        }
        let currentTasks: [DailyTask]
        do { currentTasks = try dailyTaskStore.daySummary().openTasks }
        catch { presentTaskError(error); return }
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now))
            ?? Date.now.addingTimeInterval(24 * 60 * 60)
        let calendarMeetings = Array(MeetingCalendar.upcomingEvents(from: .now, through: tomorrow).prefix(20))

        localTaskDraftButton?.title = "Preparing task draft…"
        localTaskDraftButton?.isEnabled = false
        Task { [weak self] in
            var models: [String] = []
            var ollamaError: Error?
            if piPath != nil {
                do { models = try await LocalOllamaModelCatalog.load() }
                catch { ollamaError = error }
            }
            await MainActor.run {
                guard let self else { return }
                self.localTaskDraftButton?.title = "Draft with AI"
                self.localTaskDraftButton?.isEnabled = true
                let canUseApple: Bool
                if #available(macOS 26.0, *) { canUseApple = OnDeviceFoundationModelAssistant.isAvailable }
                else { canUseApple = false }
                guard canUseApple || (piPath != nil && !models.isEmpty) else {
                    self.presentTaskError(ollamaError ?? LocalOllamaModelCatalog.CatalogError.noModels)
                    return
                }
                self.presentLocalTaskDraftSetup(piPath: piPath, appleAvailable: canUseApple, currentTasks: currentTasks, sourceSuggestions: self.nativeWorkflow.taskSuggestions.map(\.suggestion), calendarMeetings: calendarMeetings, models: models)
            }
        }
    }

    private func presentLocalTaskDraftSetup(piPath: String?, appleAvailable: Bool, currentTasks: [DailyTask], sourceSuggestions: [LocalTaskSuggestion], calendarMeetings: [MeetingSummary], models: [String]) {
        let evidenceState: TaskDraftContext.State
        do { evidenceState = try taskDraftEvidenceState(tasks: currentTasks, sources: sourceSuggestions, meetings: calendarMeetings) }
        catch { presentTaskError(error); return }
        let runnerPicker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 340, height: 25), pullsDown: false)
        // Use the configured local Ollama model by default when present; the
        // Apple on-device runner remains available as an explicit alternative.
        if piPath != nil && !models.isEmpty {
            runnerPicker.addItem(withTitle: "Pi · local Ollama")
            runnerPicker.lastItem?.representedObject = "pi"
        }
        if appleAvailable {
            runnerPicker.addItem(withTitle: "Apple Intelligence · on-device")
            runnerPicker.lastItem?.representedObject = "apple"
        }
        runnerPicker.selectItem(at: 0)
        runnerPicker.setAccessibilityLabel("AI task drafting runner")
        let modelPicker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 330, height: 25), pullsDown: false)
        modelPicker.setAccessibilityLabel("Installed local Ollama model")
        models.forEach {
            modelPicker.addItem(withTitle: $0)
            modelPicker.lastItem?.representedObject = $0
        }
        if !models.isEmpty { modelPicker.selectItem(at: 0) }
        let runnerDisclosure = bodyLabel("", size: 10, color: .secondaryLabelColor, lines: 2)
        let focusField = NSTextField(frame: NSRect(x: 0, y: 0, width: 330, height: 25))
        focusField.placeholderString = "Optional focus or priority for today"
        focusField.setAccessibilityLabel("Optional focus or priority for today")
        let hasTaskContext = DailyTaskDrafting.hasEligibleTaskContext(existingTasks: currentTasks)
        let hasSourceContext = DailyTaskDrafting.hasEligibleSourceContext(sourceSuggestions)
        let sourceToggle = NSButton(checkboxWithTitle: "Include loaded GitLab, GitHub, and Rootly follow-ups", target: nil, action: nil)
        sourceToggle.state = .off
        sourceToggle.isEnabled = hasSourceContext
        sourceToggle.cell?.wraps = true
        sourceToggle.toolTip = "Selected titles and bounded source summaries go only to the local model; short Slack-derived evidence may appear in the exact preview. Full threads, provider IDs, URLs and email bodies are excluded. Gmail headers have a separate opt-in."
        let gmailToggle = NSButton(checkboxWithTitle: "Include loaded Gmail headers (subject/sender only)", target: nil, action: nil)
        gmailToggle.state = .off; gmailToggle.isEnabled = sourceSuggestions.contains { $0.sourceLabel == "Gmail" }
        gmailToggle.cell?.wraps = true
        gmailToggle.toolTip = "Separate opt-in for already-loaded important unread header summaries. No message body or Gmail-linked task detail is included."
        let calendarToggle = NSButton(checkboxWithTitle: "Include today’s Calendar meeting titles and times", target: nil, action: nil)
        calendarToggle.state = .off
        calendarToggle.isEnabled = !calendarMeetings.isEmpty
        calendarToggle.cell?.wraps = true
        calendarToggle.toolTip = "Only event titles and start/end times are included. Calendar identifiers, links, descriptions, and attendees are excluded."
        calendarToggle.setAccessibilityLabel("Optionally include Calendar event titles and times in the local AI task draft")
        let calendarContextMessage: String
        let calendarContextColor: NSColor
        if GoogleCalendarConnector.isConnected {
            calendarContextMessage = MeetingCalendar.status
            calendarContextColor = MeetingCalendar.permitsAttention ? .secondaryLabelColor : .systemOrange
        } else if !CalendarConnector.hasFullAccess {
            switch CalendarConnector.authorizationStatus {
            case .denied:
                calendarContextMessage = "Calendar access is denied. You can review permission in Connections; no Calendar context will be sent."
            case .restricted:
                calendarContextMessage = "Calendar access is restricted by macOS or device management; no Calendar context will be sent."
            case .writeOnly:
                calendarContextMessage = "Calendar has write-only permission, so Work Hub cannot read event context."
            default:
                calendarContextMessage = "Calendar is not connected. Connect it in Connections to include today’s events."
            }
            calendarContextColor = .systemOrange
        } else if !CalendarConnector.isEnabled {
            calendarContextMessage = "Calendar reads are paused. Enable Calendar in Connections to include today’s events."
            calendarContextColor = .systemOrange
        } else if calendarMeetings.isEmpty {
            calendarContextMessage = "No upcoming Calendar events were found for today; no Calendar context will be sent."
            calendarContextColor = .secondaryLabelColor
        } else {
            calendarContextMessage = "Up to \(calendarMeetings.count) event(s) are available. Titles and times stay out of the prompt unless you select this option."
            calendarContextColor = .secondaryLabelColor
        }
        let calendarContextStatus = bodyLabel(calendarContextMessage, size: 10, color: calendarContextColor, lines: 2)
        calendarContextStatus.preferredMaxLayoutWidth = 480
        let contextTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 340, height: 80))
        contextTextView.string = DailyTaskDrafting.contextPreview(existingTasks: currentTasks, sourceSuggestions: sourceSuggestions, focus: "", includeSourceSignals: false, meetings: calendarMeetings, includeCalendar: false)
        contextTextView.isEditable = false
        contextTextView.isSelectable = true
        contextTextView.drawsBackground = false
        contextTextView.font = .systemFont(ofSize: 10)
        contextTextView.textColor = .secondaryLabelColor
        contextTextView.textContainerInset = NSSize(width: 4, height: 4)
        contextTextView.textContainer?.widthTracksTextView = true
        contextTextView.textContainer?.containerSize = NSSize(width: 340, height: CGFloat.greatestFiniteMagnitude)
        contextTextView.isVerticallyResizable = true
        contextTextView.isHorizontallyResizable = false
        let ollamaModelLabel = label("Installed local Ollama model", size: 11, weight: .semibold, color: .secondaryLabelColor)
        let contextController = TaskDraftContextPreviewController(preview: contextTextView, focusField: focusField, sourceToggle: sourceToggle, gmailToggle: gmailToggle, calendarToggle: calendarToggle, runnerPicker: runnerPicker, modelPicker: modelPicker, modelTitleLabel: ollamaModelLabel, runnerDisclosure: runnerDisclosure, tasks: currentTasks, sourceSuggestions: sourceSuggestions, meetings: calendarMeetings)
        taskDraftContextPreviewController = contextController
        defer { taskDraftContextPreviewController = nil }
        runnerPicker.target = contextController
        runnerPicker.action = #selector(TaskDraftContextPreviewController.refreshPreview(_:))
        sourceToggle.target = contextController
        sourceToggle.action = #selector(TaskDraftContextPreviewController.refreshPreview(_:))
        gmailToggle.target = contextController
        gmailToggle.action = #selector(TaskDraftContextPreviewController.refreshPreview(_:))
        calendarToggle.target = contextController
        calendarToggle.action = #selector(TaskDraftContextPreviewController.refreshPreview(_:))
        focusField.delegate = contextController
        contextController.refreshPreview(nil)
        let contextScrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 80))
        contextScrollView.hasVerticalScroller = true
        contextScrollView.borderType = .bezelBorder
        contextScrollView.documentView = contextTextView
        var formViews: [NSView] = [
            label("Draft with", size: 11, weight: .semibold, color: .secondaryLabelColor),
            runnerPicker,
            runnerDisclosure
        ]
        if !models.isEmpty {
            formViews += [ollamaModelLabel, modelPicker]
        }
        formViews += [
            label("Optional focus", size: 11, weight: .semibold, color: .secondaryLabelColor),
            focusField,
            bodyLabel("Gmail task details, provider IDs, links, full threads, email bodies, files and repo contents stay out. Source summaries, email headers and Calendar context each require selection; review the exact preview.", size: 11, color: .secondaryLabelColor, lines: 2),
            sourceToggle,
            gmailToggle,
            calendarToggle,
            calendarContextStatus,
            label("Exact data sent to the selected runner", size: 11, weight: .semibold, color: .secondaryLabelColor),
            contextScrollView
        ]
        let form = vertical(formViews, spacing: 6)
        let formWidth: CGFloat = 500
        form.alignment = .width
        sourceToggle.widthAnchor.constraint(equalToConstant: formWidth).isActive = true
        gmailToggle.widthAnchor.constraint(equalToConstant: formWidth).isActive = true
        calendarToggle.widthAnchor.constraint(equalToConstant: formWidth).isActive = true
        for view in formViews {
            if let text = view as? NSTextField, text.maximumNumberOfLines > 1 {
                text.preferredMaxLayoutWidth = formWidth
            }
        }
        form.setFrameSize(NSSize(width: formWidth, height: 1))
        fillArrangedViewsToWidth(of: form)
        form.widthAnchor.constraint(equalToConstant: formWidth).isActive = true
        form.translatesAutoresizingMaskIntoConstraints = true
        form.layoutSubtreeIfNeeded()
        // NSStackView fittingSize can undercount arranged text and nested
        // scroll views in an NSAlert accessory. Reserve the known content
        // height so the exact-context preview remains inside the alert.
        let formHeight = max(form.fittingSize.height, 360)
        form.setFrameSize(NSSize(width: formWidth, height: formHeight))
        form.layoutSubtreeIfNeeded()

        let alert = makeWorkHubAlert()
        alert.messageText = "Draft Today tasks"
        alert.informativeText = "Choose an on-device runner. Review the exact context before generation; nothing is saved until you review the resulting tasks."
        let setupScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: formWidth, height: min(formHeight, 330)))
        setupScroll.hasVerticalScroller = true; setupScroll.hasHorizontalScroller = false; setupScroll.drawsBackground = false; setupScroll.documentView = form
        alert.accessoryView = setupScroll
        alert.addButton(withTitle: "Generate preview")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = focusField
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let runner = runnerPicker.selectedItem?.representedObject as? String else { return }
        let model = modelPicker.selectedItem?.representedObject as? String
        let isAppleRunner = runner == "apple"
        let focus = focusField.stringValue
        if let query = SlackTaskDiscovery.request(focus) {
            ensureLocalAssistantWindow(); localAssistantWindow?.makeKeyAndOrderFront(nil)
            startAssistantSlackRead(query, chatQuestion: focus, discoverTasks: true)
            return
        }
        let includeSourceSignals = sourceToggle.state == .on
        let includeGmailMetadata = gmailToggle.state == .on
        let includeCalendar = calendarToggle.state == .on
        guard hasTaskContext || (includeSourceSignals && hasSourceContext) || (includeGmailMetadata && gmailToggle.isEnabled) || (includeCalendar && !calendarMeetings.isEmpty) || !focus.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            presentTaskError(LocalTaskDraftRunnerErrorMessage.noContext)
            return
        }
        let prompt = DailyTaskDrafting.prompt(existingTasks: currentTasks, focus: focus, sourceSuggestions: sourceSuggestions, includeSourceSignals: includeSourceSignals, includeGmailMetadata: includeGmailMetadata, meetings: calendarMeetings, includeCalendar: includeCalendar)
        guard (try? taskDraftEvidenceState().sourceScopeID) == evidenceState.sourceScopeID else { presentTaskError(TaskDraftEvidenceError.changed); return }
        localTaskDraftButton?.title = "Drafting locally…"
        localTaskDraftButton?.isEnabled = false
        Task { [weak self] in
            let result: Result<(drafts: [DailyTaskDraft], context: TaskDraftContext), Error> = await Task.detached(priority: .userInitiated) {
                do {
                    if isAppleRunner {
                        guard #available(macOS 26.0, *) else { throw LocalWorkAssistantChat.ChatError.unavailable }
                        let fitted = try await OnDeviceFoundationModelAssistant.fittedTaskPrompt(tasks: currentTasks, focus: focus, suggestions: sourceSuggestions, includeSources: includeSourceSignals, includeGmailMetadata: includeGmailMetadata, meetings: calendarMeetings, includeCalendar: includeCalendar, day: .now)
                        if fitted.partial {
                            let proceed = await MainActor.run { self?.reviewFittedMorningContext(fitted.prompt) == true }
                            guard proceed else { throw CancellationError() }
                        }
                        return .success((try await OnDeviceFoundationModelAssistant.draftTasks(to: fitted.prompt), TaskDraftContext(state: evidenceState, includeSources: includeSourceSignals, includeCalendar: includeCalendar, includeGmailMetadata: includeGmailMetadata, maximumRows: fitted.maximumRows)))
                    }
                    guard runner == "pi", let piPath, let model else { throw LocalOllamaModelCatalog.CatalogError.noModels }
                    return .success((try LocalTaskDraftRunner.run(piPath: piPath, model: model, prompt: prompt), TaskDraftContext(state: evidenceState, includeSources: includeSourceSignals, includeCalendar: includeCalendar, includeGmailMetadata: includeGmailMetadata)))
                } catch {
                    return .failure(error)
                }
            }.value
            await MainActor.run {
                guard let self else { return }
                self.localTaskDraftButton?.title = "Draft with AI"
                self.localTaskDraftButton?.isEnabled = true
                switch result {
                case .success(let generated):
                    let runnerLabel = isAppleRunner ? "Apple Intelligence · on-device" : "Pi · local Ollama · \(model ?? "model unavailable")"
                    self.reviewLocalTaskDrafts(generated.drafts, context: generated.context, model: isAppleRunner ? "apple.on-device" : (model ?? "model unavailable"), runnerLabel: runnerLabel)
                case .failure(let error): if !(error is CancellationError) { self.presentTaskError(error) }
                }
            }
        }
    }

    private func reviewFittedMorningContext(_ prompt: String) -> Bool {
        let alert = makeWorkHubAlert()
        alert.messageText = "Review the model-sized plan context"
        alert.informativeText = "The selection exceeds Apple's local model window. This exact prompt omits records, keeps your focus and reserves response space. Review it before generating; omitted work is not covered. No task is saved automatically."
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 560, height: 300))
        let text = NSTextView(frame: scroll.bounds); text.isEditable = false; text.isSelectable = true; text.string = prompt; text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        text.isVerticallyResizable = true; text.textContainer?.widthTracksTextView = true
        scroll.documentView = text; scroll.hasVerticalScroller = true; alert.accessoryView = scroll
        alert.addButton(withTitle: "Generate from this context"); alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func reviewLocalTaskDrafts(_ drafts: [DailyTaskDraft], context: TaskDraftContext, model: String, runnerLabel: String) {
        nativeWorkflow.reloadLocal()
        nativeWorkflow.presentAITaskReview(drafts, context: context, runner: runnerLabel, model: model)
    }

    private func taskDraftEvidenceState(tasks: [DailyTask]? = nil, sources: [LocalTaskSuggestion]? = nil, meetings: [MeetingSummary]? = nil) throws -> TaskDraftContext.State {
        publishNativeSnapshot()
        let loadedTasks = try tasks ?? dailyTaskStore.load()
        guard nativeWorkflow.workflowError == nil, nativeWorkflow.organizationError == nil else { throw TaskDraftEvidenceError.changed }
        let inputs = nativeWorkflow.suggestionInputs.filter { $0.fresh && !$0.suppressed }
        var ids: [String: String] = [:]
        for input in inputs { ids[input.suggestion.sourceKey] = nativeWorkflow.suggestionItemID(input) }
        // Account/scope identity is a host-only fingerprint input, never a model field.
        let scopes = currentSourceReadScopes()
        let scope = scopes.keys.sorted().map { $0+":"+(scopes[$0] ?? "") }.joined(separator: "|")+"|local-work:"+String(LocalWorkRecoveryGate.generation)
        return .init(tasks: loadedTasks, sources: sources ?? inputs.map(\.suggestion), meetings: meetings ?? MeetingCalendar.upcomingEvents(from: MeetingEventQueryWindow.start(), through: .now.addingTimeInterval(86_400)), sourceScopeID: scope, sourceItemIDs: ids)
    }

    private func makeDailyTaskRow(_ task: DailyTask) -> NSView {
        var taskDescription: String
        if !task.detail.isEmpty {
            taskDescription = switch task.origin {
            case .manual: task.detail
            case .localSignal: "\(task.sourceLabel ?? "Source") suggestion · \(task.detail)"
            case .aiCLI: "\(task.sourceLabel ?? "AI/CLI") suggestion · \(task.detail)"
            }
        } else {
            taskDescription = task.state == .completed ? "Completed" : task.origin == .manual ? "Added by you" : "Suggested from \(task.sourceLabel ?? "a local signal")"
        }
        if task.state == .open, Calendar.current.startOfDay(for: task.scheduledFor) < Calendar.current.startOfDay(for: .now) {
            taskDescription = "Overdue · due \(task.scheduledFor.formatted(date: .abbreviated, time: .omitted)) · \(taskDescription)"
        } else if task.state == .open, Calendar.current.startOfDay(for: task.scheduledFor) > Calendar.current.startOfDay(for: .now) {
            taskDescription = "Scheduled · \(task.scheduledFor.formatted(date: .abbreviated, time: .omitted)) · \(taskDescription)"
        }
        taskDescription = "\(task.category?.displayName ?? DailyTaskCategory.task.displayName) · \(taskDescription)"
        let titleLabel = label(task.title, size: 13, weight: task.state == .completed ? .regular : .medium, color: task.state == .completed ? .secondaryLabelColor : .labelColor)
        titleLabel.maximumNumberOfLines = 2
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let titleRow = horizontal([titleLabel, NSView()], spacing: 8)
        if let priorityLabel = task.priority?.displayLabel {
            let priorityColor: NSColor = task.priority == .urgent ? .systemRed : task.priority == .routine ? .tertiaryLabelColor : .systemOrange
            titleRow.addArrangedSubview(label(priorityLabel, size: 9, weight: .bold, color: priorityColor))
        }
        let details = vertical([
            titleRow,
            bodyLabel(taskDescription, size: 11, color: .secondaryLabelColor, lines: 2)
        ], spacing: 3)
        let row = vertical([details], spacing: 5)
        let actions = horizontal([NSView()], spacing: 6)
        details.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
        titleRow.widthAnchor.constraint(equalTo: details.widthAnchor).isActive = true
        if task.evidenceURL != nil {
            let source = taskActionButton("Source", symbol: "arrow.up.right.square", task: task, action: #selector(openDailyTaskEvidence(_:)))
            actions.addArrangedSubview(source)
        }
        if task.state == .open {
            actions.addArrangedSubview(taskActionButton("Edit", symbol: "pencil", task: task, action: #selector(editDailyTask(_:))))
            actions.addArrangedSubview(taskActionButton("Done", symbol: "checkmark", task: task, action: #selector(completeDailyTask(_:))))
            if Calendar.current.startOfDay(for: task.scheduledFor) <= Calendar.current.startOfDay(for: .now) {
                actions.addArrangedSubview(taskActionButton("Tomorrow", symbol: "arrow.uturn.forward", task: task, action: #selector(deferDailyTask(_:))))
            }
            actions.addArrangedSubview(taskActionButton("Dismiss", symbol: "xmark", task: task, action: #selector(dismissDailyTask(_:))))
        } else {
            actions.addArrangedSubview(label("Completed", size: 11, weight: .medium, color: .systemGreen))
            actions.addArrangedSubview(taskActionButton("Reopen", symbol: "arrow.uturn.backward", task: task, action: #selector(reopenDailyTask(_:))))
        }
        row.addArrangedSubview(actions)
        actions.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
        return row
    }

    private func taskActionButton(_ title: String, symbol: String, task: DailyTask, action: Selector) -> NSButton {
        let control = NSButton(title: title, target: self, action: action)
        control.identifier = NSUserInterfaceItemIdentifier(task.id.uuidString)
        control.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        control.imagePosition = .imageLeading
        control.bezelStyle = .rounded
        control.controlSize = .small
        control.setAccessibilityLabel("\(title) task: \(task.title)")
        return control
    }

    private func taskInputFields(title: String, detail: String, priority: DailyTaskPriority = .normal, category: DailyTaskCategory = .task, scheduledFor: Date = .now, preservesExistingDate: Bool = false) -> (view: NSView, titleField: NSTextField, detailField: NSTextField, priorityPicker: NSPopUpButton, categoryPicker: NSPopUpButton, datePicker: NSDatePicker) {
        // NSAlert does not reliably infer an accessory NSStackView's fitting
        // frame. Explicitly size the accessory and controls so both fields
        // remain visible in the native alert.
        let width: CGFloat = 360
        let fieldHeight: CGFloat = 26
        let gap: CGFloat = 8
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: width, height: fieldHeight * 5 + gap * 4))
        let titleField = NSTextField(string: title)
        titleField.placeholderString = "What needs to get done?"
        titleField.setAccessibilityLabel("Task title")
        titleField.frame = NSRect(x: 0, y: fieldHeight * 4 + gap * 4, width: width, height: fieldHeight)
        titleField.bezelStyle = .roundedBezel
        titleField.isBezeled = true
        titleField.drawsBackground = true
        titleField.backgroundColor = .textBackgroundColor
        titleField.textColor = .labelColor

        let detailField = NSTextField(string: detail)
        detailField.placeholderString = "Next step or helpful context (optional)"
        detailField.setAccessibilityLabel("Task details, optional")
        detailField.frame = NSRect(x: 0, y: fieldHeight * 3 + gap * 3, width: width, height: fieldHeight)
        detailField.bezelStyle = .roundedBezel
        detailField.isBezeled = true
        detailField.drawsBackground = true
        detailField.backgroundColor = .textBackgroundColor
        detailField.textColor = .labelColor

        let priorityPicker = NSPopUpButton(frame: NSRect(x: 0, y: fieldHeight * 2 + gap * 2, width: width, height: fieldHeight), pullsDown: false)
        priorityPicker.addItems(withTitles: ["Routine priority", "Normal priority", "High priority", "Urgent priority"])
        priorityPicker.selectItem(at: priority.rawValue)
        priorityPicker.setAccessibilityLabel("Task priority")

        let categoryPicker = NSPopUpButton(frame: NSRect(x: 0, y: fieldHeight + gap, width: width, height: fieldHeight), pullsDown: false)
        for taskCategory in DailyTaskCategory.allCases {
            categoryPicker.addItem(withTitle: taskCategory.displayName)
            categoryPicker.lastItem?.representedObject = taskCategory.rawValue
        }
        if let index = DailyTaskCategory.allCases.firstIndex(of: category) { categoryPicker.selectItem(at: index) }
        categoryPicker.setAccessibilityLabel("Task category")

        let planLabel = NSTextField(labelWithString: "Plan for")
        planLabel.frame = NSRect(x: 0, y: 0, width: 64, height: fieldHeight)
        planLabel.textColor = .secondaryLabelColor
        let datePicker = NSDatePicker(frame: NSRect(x: 66, y: 0, width: width - 66, height: fieldHeight))
        datePicker.datePickerStyle = .textFieldAndStepper
        datePicker.datePickerElements = [.yearMonthDay]
        datePicker.dateValue = scheduledFor
        let bounds = DailyTaskDatePickerBounds.planningWindow(
            today: .now,
            existingScheduledFor: preservesExistingDate ? scheduledFor : nil
        )
        datePicker.minDate = bounds.minimum
        datePicker.maxDate = bounds.maximum
        datePicker.setAccessibilityLabel("Task scheduled date")

        accessory.addSubview(titleField)
        accessory.addSubview(detailField)
        accessory.addSubview(priorityPicker)
        accessory.addSubview(categoryPicker)
        accessory.addSubview(planLabel)
        accessory.addSubview(datePicker)
        return (accessory, titleField, detailField, priorityPicker, categoryPicker, datePicker)
    }

    @objc private func addDailyTask() {
        let fields = taskInputFields(title: "", detail: "")
        let alert = makeWorkHubAlert()
        alert.messageText = "Add a task"
        alert.informativeText = "Stored locally on this Mac. Choose a date for Today or the next 7 days."
        alert.accessoryView = fields.view
        alert.addButton(withTitle: "Add task")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = fields.titleField
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let categoryRaw = fields.categoryPicker.selectedItem?.representedObject as? String
            let category = categoryRaw.flatMap(DailyTaskCategory.init(rawValue:)) ?? .task
            _ = try dailyTaskStore.add(title: fields.titleField.stringValue, detail: fields.detailField.stringValue, priority: DailyTaskPriority(rawValue: fields.priorityPicker.indexOfSelectedItem) ?? .normal, category: category, on: fields.datePicker.dateValue)
            show(page: .overview)
        } catch {
            presentTaskError(error)
        }
    }

    @objc private func completeDailyTask(_ sender: NSButton) {
        mutateDailyTask(sender) { try dailyTaskStore.complete($0) }
    }

    @objc private func reopenDailyTask(_ sender: NSButton) {
        mutateDailyTask(sender) { try dailyTaskStore.reopen($0) }
    }

    @objc private func editDailyTask(_ sender: NSButton) {
        guard let id = sender.identifier.flatMap({ UUID(uuidString: $0.rawValue) }),
              let task = try? dailyTaskStore.load().first(where: { $0.id == id }) else { return }
        let fields = taskInputFields(title: task.title, detail: task.detail, priority: task.priority ?? .normal, category: task.category ?? .task, scheduledFor: task.scheduledFor, preservesExistingDate: true)
        let alert = makeWorkHubAlert()
        alert.messageText = "Edit task"
        alert.informativeText = "Saved only on this Mac. You can choose a date in the next 7 days; this task’s existing date remains available."
        alert.accessoryView = fields.view
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = fields.titleField
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let categoryRaw = fields.categoryPicker.selectedItem?.representedObject as? String
            let category = categoryRaw.flatMap(DailyTaskCategory.init(rawValue:)) ?? .task
            try dailyTaskStore.edit(id, title: fields.titleField.stringValue, detail: fields.detailField.stringValue, priority: DailyTaskPriority(rawValue: fields.priorityPicker.indexOfSelectedItem) ?? .normal, category: category, scheduledFor: fields.datePicker.dateValue)
            show(page: .overview)
        } catch { presentTaskError(error) }
    }

    @objc private func deferDailyTask(_ sender: NSButton) {
        mutateDailyTask(sender) { try dailyTaskStore.deferUntilTomorrow($0) }
    }

    @objc private func dismissDailyTask(_ sender: NSButton) {
        mutateDailyTask(sender) { try dailyTaskStore.dismiss($0) }
    }

    private func mutateDailyTask(_ sender: NSButton, mutation: (UUID) throws -> Void) {
        guard let id = sender.identifier.flatMap({ UUID(uuidString: $0.rawValue) }) else { return }
        do {
            try mutation(id)
            show(page: .overview)
        } catch {
            presentTaskError(error)
        }
    }

    @objc private func reviewTodayRecap() {
        do {
            let taskSummary = try dailyTaskStore.daySummary()
            let meetingSummary = try meetingActionStore.summary()
            let recap = DailyWorkdayRecap.format(
                tasks: taskSummary,
                meetings: meetingSummary,
                sourceSuggestions: briefingSuggestions(),
                sourceCoverage: dailyRecapSourceCoverage()
            )
            let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 390, height: 520))
            textView.string = recap
            textView.isEditable = false
            textView.isSelectable = true
            textView.drawsBackground = false
            textView.font = .systemFont(ofSize: 12)
            textView.textContainerInset = NSSize(width: 6, height: 6)
            textView.textContainer?.widthTracksTextView = true
            textView.textContainer?.containerSize = NSSize(width: 390, height: CGFloat.greatestFiniteMagnitude)
            textView.isVerticallyResizable = true
            textView.isHorizontallyResizable = false
            textView.setAccessibilityLabel("Local daily work recap")
            let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 410, height: 230))
            scrollView.hasVerticalScroller = true
            scrollView.borderType = .bezelBorder
            scrollView.documentView = textView

            let alert = makeWorkHubAlert()
            alert.messageText = "Today in Work Hub"
            alert.informativeText = "This summary uses local tasks, local meeting choices, and follow-ups loaded in this session. Source signals may be stale. Copying places the summary on this Mac’s clipboard."
            alert.accessoryView = scrollView
            alert.addButton(withTitle: "Copy recap")
            alert.addButton(withTitle: "Close")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(recap, forType: .string) else {
                presentTaskNotice("Work Hub couldn’t copy the recap to the clipboard.")
                return
            }
            presentTaskNotice("Copied the local Work Hub recap.")
        } catch {
            presentTaskError(error)
        }
    }

    private func dailyRecapSourceCoverage() -> [String] {
        let storedRecords = try? SourceSyncLedger.applicationStore().load()
        let staleAfter = ReadOnlySourceRefreshDisclosure.staleAfter(
            offlineOnly: NetworkAccessPolicy.isOfflineOnly,
            automaticRefreshEnabled: overviewAutoRefreshEnabled,
            intervalMinutes: OverviewAutoRefreshPreferences.load().intervalMinutes
        )
        func line(_ displayName: String, connected: Bool, selected: Bool = true, ledgerNames: [String], scopeNote: String? = nil) -> String {
            let latest = storedRecords.flatMap { entries in
                entries.filter { ledgerNames.contains($0.source) }.max { $0.attemptedAt < $1.attemptedAt }
            }
            return DailyWorkdayRecap.sourceCheckLine(
                source: displayName,
                isConnected: connected,
                scopeIsSelected: selected,
                scopeNote: scopeNote,
                latestRecord: latest,
                historyAvailable: storedRecords != nil,
                staleAfter: staleAfter
            )
        }

        let slackGroupSelected = SlackConnector.selectedGroup != nil
        let slackMentionsSelected = !SlackConnector.selectedChannels.isEmpty
        let slackSelected = slackGroupSelected || slackMentionsSelected
        let slackScope = [
            slackGroupSelected ? "on-call group" : nil,
            slackMentionsSelected ? "selected channels" : nil
        ].compactMap { $0 }.joined(separator: " and ")
        let rootlyScheduleSelected = RootlyConnector.selectedSchedule != nil
        let rootlyIncidentsSelected = RootlyConnector.isActiveIncidentOptIn
        let rootlySelected = rootlyScheduleSelected || rootlyIncidentsSelected
        let rootlyScope = [
            rootlyScheduleSelected ? "selected schedule" : nil,
            rootlyIncidentsSelected ? "opted-in incidents" : nil
        ].compactMap { $0 }.joined(separator: " and ")
        let lines = [
            line("GitLab", connected: GitLabConnection.account != nil, ledgerNames: ["GitLab", "GitLab security reports"]),
            line("GitHub", connected: GitHubConnection.isConnected, ledgerNames: ["GitHub"]),
            line("Slack", connected: SlackConnector.identity != nil, selected: slackSelected, ledgerNames: [slackGroupSelected ? "Slack membership" : nil, slackMentionsSelected ? "Slack mentions" : nil].compactMap { $0 }, scopeNote: slackSelected ? slackScope : "no group or channel selected"),
            line("Rootly", connected: RootlyConnector.identity != nil, selected: rootlySelected, ledgerNames: [rootlyScheduleSelected ? "Rootly" : nil, rootlyIncidentsSelected ? "Rootly incidents" : nil].compactMap { $0 }, scopeNote: rootlySelected ? rootlyScope : "no schedule selected; incidents off"),
            line("Gmail", connected: GmailConnector.isConnected, ledgerNames: ["Gmail"], scopeNote: GmailConnector.isConnected ? "metadata-only scope" : nil),
            line("OpenRouter", connected: OpenRouterConnector.isConnected, ledgerNames: ["OpenRouter"]),
            line(MeetingCalendar.sourceName, connected: MeetingCalendar.isConnected, ledgerNames: [MeetingCalendar.sourceName], scopeNote: GoogleCalendarConnector.isConnected ? "primary Google calendar; read-only" : "local read-only access"),
            "Pi usage · local session metadata; separate from OpenRouter"
        ]
        return lines
    }

    private func presentTaskError(_ error: Error) {
        let alert = makeWorkHubAlert()
        alert.messageText = "Couldn’t update Today"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func clearLocalAssistantFeedback() {
        guard let feedback = localAssistantFeedbackView else { return }
        localAssistantTranscript?.removeArrangedSubview(feedback)
        feedback.removeFromSuperview(); localAssistantFeedbackView = nil
    }

    private func showLocalAssistantProgress(_ message: String) {
        clearLocalAssistantFeedback()
        guard let transcript = localAssistantTranscript else { return }
        let spinner = NSProgressIndicator()
        spinner.style = .spinning; spinner.controlSize = .small; spinner.isIndeterminate = true
        spinner.startAnimation(nil)
        let title = label(message, size: 13, weight: .medium, color: .labelColor)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = horizontal([spinner, title, NSView()], spacing: 10)
        let detail = bodyLabel("Stop cancels this request. Selected Slack reads can take up to 55 seconds per feed before the local model starts.", size: 11, color: .secondaryLabelColor, lines: 0)
        let card = vertical([row, detail], spacing: 8)
        card.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        stylePanel(card); fillArrangedViewsToWidth(of: card)
        transcript.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: transcript.widthAnchor, constant: -12).isActive = true
        localAssistantFeedbackView = card
        revealLocalAssistantFeedback(card)
    }

    private func showLocalAssistantFeedback(_ message: String) {
        clearLocalAssistantFeedback()
        guard let transcript = localAssistantTranscript else { return }
        let title = label("Couldn’t answer yet", size: 14, weight: .semibold, color: .systemOrange)
        let detail = bodyLabel(message, size: 12, color: .labelColor, lines: 0)
        let review = button("Review sources & model…", action: #selector(reviewLocalAssistantSetup))
        let card = vertical([title, detail, review], spacing: 9)
        card.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        stylePanel(card); fillArrangedViewsToWidth(of: card)
        transcript.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: transcript.widthAnchor, constant: -12).isActive = true
        localAssistantFeedbackView = card
        if localAssistantOptionsScroll?.isHidden == false { toggleLocalAssistantOptions() }
        revealLocalAssistantFeedback(card)
    }

    private func revealLocalAssistantFeedback(_ card: NSView) {
        localAssistantWindow?.contentView?.layoutSubtreeIfNeeded()
        card.scrollToVisible(card.bounds)
        DispatchQueue.main.async { [weak self, weak card] in
            guard let self, let card, self.localAssistantFeedbackView === card else { return }
            self.localAssistantWindow?.contentView?.layoutSubtreeIfNeeded()
            card.scrollToVisible(card.bounds)
        }
    }

    @objc private func reviewLocalAssistantSetup() {
        if localAssistantOptionsScroll?.isHidden == true { toggleLocalAssistantOptions() }
    }

    private func presentLocalAssistantError(_ error: Error) {
        if localAssistantWindow != nil {
            localAssistantStatusLabel?.stringValue = error.localizedDescription
            localAssistantStatusLabel?.textColor = .systemRed
            showLocalAssistantFeedback(error.localizedDescription)
            return
        }
        let alert = makeWorkHubAlert()
        alert.messageText = "Couldn’t get a local answer"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func presentTaskNotice(_ message: String) {
        let alert = makeWorkHubAlert()
        alert.messageText = "Today updated"
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func makeConnections() -> NSView {
        connectionSectionViews.removeAll(keepingCapacity: true)
        connectionSectionTabs.removeAll(keepingCapacity: true)
        if !hasChosenConnectionsTab {
            let hasConnectedSource = GitLabConnection.account != nil || GitHubConnection.isConnected ||
                SlackConnector.identity != nil || RootlyConnector.identity != nil || GmailConnector.isConnected ||
                (MeetingCalendar.isConnected) || OpenRouterConnector.isConnected
            selectedConnectionsTab = hasConnectedSource ? 0 : 2
        }
        let connectionDisclosure = WorkHubRuntimeMode.isSourceRun
            ? "Reduced local source run: Calendar and macOS notifications need a stable signed Work Hub app bundle. Local tasks, AI, and explicitly connected direct source reads remain available."
            : "Connect each source independently. Work Hub sends requests directly and stores credentials in this Mac’s Keychain."
        let intro = vertical([
            bodyLabel(connectionDisclosure, size: 12, color: WorkHubRuntimeMode.isSourceRun ? .systemOrange : .secondaryLabelColor, lines: 3),
            bodyLabel("Connections stay saved. Saved access moves Work Hub’s existing credentials into a stable embedded Keychain service so UI updates do not replace the credential reader. One-time macOS approval may be needed for old items. Touch ID protected items are unavailable under this local identity.", size: 10, color: .secondaryLabelColor, lines: 5),
            horizontal([button("Saved access…", action: #selector(showSavedAccess)), button("Retry saved credentials", action: #selector(retrySavedCredentials)), NSView()], spacing: 8)
        ], spacing: 8)
        let sectionPicker = NSPopUpButton(frame: .zero, pullsDown: false)
        sectionPicker.addItem(withTitle: "Jump to a section…")
        let sectionAnchors: [(String, String)] = [
            ("Network access", "connections.network"),
            ("Refresh cadence", "connections.refresh"),
            ("Daily rhythm", "connections.daily"),
            ("Pipeline attention", "connections.pipeline"),
            ("Task retention", "connections.retention"),
            ("Source alerts", "connections.alerts"),
            ("GitLab", "connections.gitlab"),
            ("GitHub", "connections.github"),
            ("Slack", "connections.slack"),
            ("Rootly", "connections.rootly"),
            ("Google · Gmail & Calendar", "connections.gmail"),
            ("Calendar and meeting attention", "connections.calendar"),
            ("AI provider usage", "connections.usage")
        ]
        for (_, identifier) in sectionAnchors {
            connectionSectionTabs[identifier] = identifier.hasPrefix("connections.") &&
                ["connections.network", "connections.refresh", "connections.daily", "connections.pipeline", "connections.retention", "connections.alerts"].contains(identifier) ? 1 : 0
        }
        for (title, identifier) in sectionAnchors {
            sectionPicker.addItem(withTitle: title)
            sectionPicker.lastItem?.representedObject = identifier
        }
        sectionPicker.setAccessibilityLabel("Jump to a Connections section")
        sectionPicker.target = self
        sectionPicker.action = #selector(jumpToConnectionSection(_:))
        let navigation = horizontal([
            label("Go to", size: 12, weight: .medium, color: .secondaryLabelColor), NSView(), sectionPicker
        ], spacing: 10)
        navigation.setAccessibilityElement(false)
        let offlinePreferences = vertical([], spacing: 8)
        offlinePreferences.addArrangedSubview(label("Network access", size: 15, weight: .semibold, color: .labelColor))
        let offlineToggle = NSButton(checkboxWithTitle: "Pause provider requests (offline mode)", target: self, action: #selector(updateOfflineModePreference(_:)))
        offlineToggle.state = NetworkAccessPolicy.isOfflineOnly ? .on : .off
        offlineToggle.setAccessibilityLabel("Pause all external provider requests")
        offlinePreferences.addArrangedSubview(offlineToggle)
        let offlineDetail = bodyLabel(
            NetworkAccessPolicy.isOfflineOnly
                ? "New provider requests and polling are blocked; disconnected provider fields and Connect buttons are disabled. A request already in progress may finish. Provider data on screen may be stale and is not a durable offline cache. Local Today, Calendar, workstation inventory, and Pi usage remain available."
                : "Blocks new provider requests and polling. In-flight requests may finish; existing provider data may be stale and is not saved as an offline cache. Local tasks, Calendar, workstation inventory, and Pi usage stay available.",
            size: 11, color: .secondaryLabelColor, lines: 3
        )
        offlinePreferences.addArrangedSubview(offlineDetail)
        stylePanel(offlinePreferences)
        fillArrangedViewsToWidth(of: offlinePreferences)
        offlinePreferences.identifier = NSUserInterfaceItemIdentifier("connections.network")
        connectionSectionViews["connections.network"] = offlinePreferences

        let refreshPreferences = vertical([], spacing: 8)
        refreshPreferences.addArrangedSubview(label("Refresh cadence", size: 15, weight: .semibold, color: .labelColor))
        refreshPreferences.addArrangedSubview(bodyLabel("Automatic refresh runs while the window is visible. You can also opt in below to keep it running in the menu bar. Faster cadences use more provider API quota. Quitting Work Hub or offline mode stops new provider requests.", size: 11, color: .secondaryLabelColor, lines: 3))
        let autoRefresh = NSButton(checkboxWithTitle: "Refresh connected sources automatically", target: self, action: #selector(updateOverviewAutoRefreshPreference(_:)))
        autoRefresh.state = overviewAutoRefreshEnabled ? .on : .off
        autoRefresh.setAccessibilityLabel("Refresh connected sources automatically while the Work Hub window is visible")
        refreshPreferences.addArrangedSubview(autoRefresh)
        let background = NSButton(checkboxWithTitle: "Keep refreshing while Work Hub is in the menu bar", target: self, action: #selector(updateBackgroundRefreshPreference(_:)))
        background.state = UserDefaults.standard.bool(forKey: "sourceRefreshInBackground") ? .on : .off
        background.setAccessibilityHelp("Opt in to direct provider reads and source alerts while the dashboard is closed or hidden. Work Hub must remain running and automatic refresh must be enabled.")
        refreshPreferences.addArrangedSubview(background)
        let cadence = NSPopUpButton(frame: .zero, pullsDown: false)
        cadence.setAccessibilityLabel("Automatic source refresh cadence in minutes")
        for minutes in OverviewAutoRefreshPreferences.availableIntervalMinutes {
            cadence.addItem(withTitle: "Every \(minutes) minutes")
            cadence.lastItem?.tag = minutes
        }
        cadence.selectItem(withTag: OverviewAutoRefreshPreferences.load().intervalMinutes)
        cadence.target = self
        cadence.action = #selector(updateOverviewRefreshInterval(_:))
        refreshPreferences.addArrangedSubview(horizontal([label("Refresh cadence", size: 12, weight: .medium, color: .labelColor), NSView(), cadence], spacing: 10))
        stylePanel(refreshPreferences)
        fillArrangedViewsToWidth(of: refreshPreferences)
        refreshPreferences.identifier = NSUserInterfaceItemIdentifier("connections.refresh")
        connectionSectionViews["connections.refresh"] = refreshPreferences

        let pipelineAttention = makeGitLabPipelineAttentionPreferences()
        let localRetention = makeLocalTaskRetentionPreferences()
        let localSourceAlerts = makeLocalSourceAlertPreferences()
        let dailyRhythm = makeDailyRhythmPreferences()
        pipelineAttention.identifier = NSUserInterfaceItemIdentifier("connections.pipeline")
        connectionSectionViews["connections.pipeline"] = pipelineAttention
        localRetention.identifier = NSUserInterfaceItemIdentifier("connections.retention")
        connectionSectionViews["connections.retention"] = localRetention
        localSourceAlerts.identifier = NSUserInterfaceItemIdentifier("connections.alerts")
        connectionSectionViews["connections.alerts"] = localSourceAlerts
        dailyRhythm.identifier = NSUserInterfaceItemIdentifier("connections.daily")
        connectionSectionViews["connections.daily"] = dailyRhythm

        let gitlab = vertical([], spacing: 13)
        let title = horizontal([
            label("GitLab", size: 17, weight: .semibold, color: .labelColor), NSView(),
            label("READ ONLY", size: 9, weight: .bold, color: .systemGreen)
        ], spacing: 10)
        gitlab.addArrangedSubview(title)
        gitlab.addArrangedSubview(bodyLabel("Loads open merge requests where you are listed as a reviewer. No approvals, comments, merges, or status changes.", size: 12, color: .secondaryLabelColor, lines: 2))
        if let account = GitLabConnection.account {
            gitlab.addArrangedSubview(horizontal([
                label("Connected as \(account.name) (@\(account.username))", size: 13, weight: .medium, color: .labelColor),
                NSView(),
                button("Disconnect", action: #selector(disconnectGitLab))
            ], spacing: 10))
            gitlab.addArrangedSubview(label(account.baseURL, size: 11, weight: .regular, color: .secondaryLabelColor))
            let disclosure = connectedReadOnlySourceDisclosure(
                sourceName: "GitLab",
                dataDescription: "review and authored-MR metadata",
                lastSuccess: GitLabConnection.lastReviewQueueSuccess
            )
            integrationStatus = bodyLabel(
                disclosure.text,
                size: 11,
                color: disclosure.color,
                lines: 4
            )
            gitlab.addArrangedSubview(integrationStatus)
        } else {
            gitLabHostField = NSTextField(string: "https://gitlab.com")
            gitLabHostField.placeholderString = "https://gitlab.your-company.com"
            gitLabHostField.isEnabled = !NetworkAccessPolicy.isOfflineOnly
            gitLabTokenField = NSSecureTextField()
            gitLabTokenField.placeholderString = "Personal access token (stored only in Keychain)"
            gitLabTokenField.isEnabled = !NetworkAccessPolicy.isOfflineOnly
            let hostLabel = label("GitLab URL", size: 11, weight: .semibold, color: .secondaryLabelColor)
            let tokenLabel = label("Personal access token", size: 11, weight: .semibold, color: .secondaryLabelColor)
            let connect = button("Connect GitLab", action: #selector(connectGitLab))
            connect.isEnabled = !NetworkAccessPolicy.isOfflineOnly
            connect.toolTip = NetworkAccessPolicy.isOfflineOnly ? "Turn off offline mode before connecting GitLab." : nil
            integrationStatus = bodyLabel(NetworkAccessPolicy.isOfflineOnly
                ? "Offline mode is on. GitLab connection and token verification are paused."
                : "Create a personal access token with read_api only. Work Hub will verify it, then store it in Keychain.",
                size: 11, color: NetworkAccessPolicy.isOfflineOnly ? .systemOrange : .secondaryLabelColor, lines: 3)
            gitlab.addArrangedSubview(hostLabel)
            gitlab.addArrangedSubview(gitLabHostField)
            gitlab.addArrangedSubview(tokenLabel)
            gitlab.addArrangedSubview(gitLabTokenField)
            gitlab.addArrangedSubview(horizontal([connect, NSView()], spacing: 8))
            gitlab.addArrangedSubview(integrationStatus)
        }
        stylePanel(gitlab)
        fillArrangedViewsToWidth(of: gitlab)
        gitlab.identifier = NSUserInterfaceItemIdentifier("connections.gitlab")
        connectionSectionViews["connections.gitlab"] = gitlab

        let slack = makeSlackConnectionCard()
        slack.identifier = NSUserInterfaceItemIdentifier("connections.slack")
        connectionSectionViews["connections.slack"] = slack
        let rootly = makeRootlyConnectionCard()
        rootly.identifier = NSUserInterfaceItemIdentifier("connections.rootly")
        connectionSectionViews["connections.rootly"] = rootly
        let calendar = vertical([makeCalendarConnectionCard()], spacing: 18)
        fillArrangedViewsToWidth(of: calendar)
        calendar.identifier = NSUserInterfaceItemIdentifier("connections.calendar")
        connectionSectionViews["connections.calendar"] = calendar
        let github = makeGitHubConnectionCard()
        github.identifier = NSUserInterfaceItemIdentifier("connections.github")
        connectionSectionViews["connections.github"] = github
        let gmail = makeGoogleAccountConnectionCard()
        gmail.identifier = NSUserInterfaceItemIdentifier("connections.gmail")
        connectionSectionViews["connections.gmail"] = gmail
        let usage = makeOpenRouterConnectionPanel()
        usage.identifier = NSUserInterfaceItemIdentifier("connections.usage")
        connectionSectionViews["connections.usage"] = usage
        let sources = vertical([gitlab, github, slack, rootly, gmail, calendar, usage], spacing: 18)
        let preferences = vertical([offlinePreferences, refreshPreferences, dailyRhythm, pipelineAttention, localRetention, localSourceAlerts], spacing: 18)
        let guide = makeFirstRunSetupGuide()
        [sources, preferences, guide].forEach { fillArrangedViewsToWidth(of: $0) }
        connectionsSourceGroup = sources
        connectionsPreferencesGroup = preferences
        connectionsGuideGroup = guide
        let tabs = NSSegmentedControl(labels: ["Connect sources", "Preferences", "Setup guide & FAQs"], trackingMode: .selectOne, target: self, action: #selector(updateConnectionsTab(_:)))
        tabs.selectedSegment = min(max(selectedConnectionsTab, 0), 2)
        tabs.setWidth(130, forSegment: 0)
        tabs.setWidth(110, forSegment: 1)
        tabs.setWidth(170, forSegment: 2)
        tabs.setAccessibilityLabel("Connections sections")
        tabs.setAccessibilityHelp("Choose source connections, Work Hub preferences, or the first-time setup guide.")
        connectionsTabControl = tabs
        updateConnectionsTabVisibility()
        let stack = vertical([intro, tabs, navigation, sources, preferences, guide], spacing: 16)
        return stack
    }

    private func makeFirstRunSetupGuide() -> NSStackView {
        let guide = vertical([], spacing: 13)
        let intro = vertical([
            label("Set up Work Hub", size: 19, weight: .semibold, color: .labelColor),
            bodyLabel("Connect only the sources you want. Start with your own work account; ask a workspace or organization admin only when policy requires app approval, managed OAuth consent, or a suitably scoped service key. Work Hub stores tokens in this Mac’s Keychain and requests data only after you connect a source.", size: 12, color: .secondaryLabelColor, lines: 4),
            label("A simple first run", size: 14, weight: .semibold, color: .labelColor),
            bodyLabel("1. Pick a source below and create the credential with the smallest listed permission.  2. Use the source’s Connect control on the Connect sources tab.  3. Check the connected or error state there.  4. Choose only the teams, channels, or data categories you want.  5. Use Overview refresh to confirm data is flowing.", size: 11, color: .secondaryLabelColor, lines: 4)
        ], spacing: 8)
        stylePanel(intro)
        fillArrangedViewsToWidth(of: intro)
        guide.addArrangedSubview(intro)

        guide.addArrangedSubview(setupGuideCard(
            title: "GitLab · your account or project owner",
            detail: "In GitLab, open your avatar → Edit profile → Access → Personal access tokens. Create a short-lived token with read_api only, copy it once, then enter your GitLab host and token on Connect sources. A personal token sees only projects your account can already access. This app reads review/pipeline metadata and makes no approvals or writes.",
            links: [("GitLab token guide", "https://docs.gitlab.com/user/profile/personal_access_tokens/"), ("What read_api permits", "https://docs.gitlab.com/security/tokens/access_token_scopes/")]
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "GitHub · repository owner if access is restricted",
            detail: "GitHub → Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate new token. Limit repository access to the repositories you need and grant Pull requests: read. Checks: read is optional and only needed if you enable GitHub check runs in the connection card. Organization-owned repositories may require an organization owner to approve the token. Never grant Contents write or workflow write for Work Hub.",
            links: [("Fine-grained token setup", "https://docs.github.com/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens"), ("Pull request permission reference", "https://docs.github.com/rest/pulls/pulls")]
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "Slack · workspace app approver may be needed",
            detail: "Create a Slack app for your workspace, add usergroups:read for on-call membership, then install or reinstall it and use its user token. Optional public-channel mention triage also needs channels:read and channels:history; choose joined public channels or All joined public channels. Private channels remain excluded. Optional DM questions use a separate token with im:read, im:history and users:read, and explicit conversation selection in Private Slack settings; no background DM polling. Status changes are separate: create a second user token with users.profile:write only if you want to enable that action. Each change still requires your confirmation.",
            links: [("Create and install a Slack app", "https://api.slack.com/authentication/oauth-v2"), ("Slack public-channel history setup", "https://api.slack.com/messaging/retrieving"), ("Slack scope catalog", "https://api.slack.com/scopes")]
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "Rootly · your user or on-call admin",
            detail: "Create a personal or team-scoped API key in Rootly with read access to your user, schedules, and shifts; set an expiry and copy the token when Rootly shows it. If your role cannot create a key or the team key lacks schedule visibility, ask your Rootly/on-call admin for the narrowest read-only key. Connect it, then select the schedule. Active incident context is a separate opt-in and reads incident metadata only.",
            links: [("Rootly API getting started", "https://docs.rootly.com/api-reference")]
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "Google · one connection for Gmail and Calendar",
            detail: "Enable Gmail API and Google Calendar API in one Google Cloud project, configure its consent audience, and create one OAuth client of type Desktop app. Enter the client ID and paste the Desktop client secret into its masked field in the Google card, then choose Connect Google. The client secret and refresh token stay in Keychain. One explicit consent requests gmail.metadata for unread Inbox headers and calendar.events.readonly for primary-calendar titles, times, and meeting links. No email bodies, Calendar descriptions, or attendees are requested. Optional email Q&A separately requests gmail.readonly. Explicit typed recent queries download bounded headers, including eligible sent/archived mail; selected-message or conversation text remains a separate per-question choice. Draft/Trash/Spam is excluded and label/version changes are rejected. A managed Workspace may require approval. Disconnect Google removes the local shared credential and optional email-content credential; provider revocation is available in your Google Account.",
            links: [("Open Google connection", ""), ("Desktop OAuth setup", "https://developers.google.com/identity/protocols/oauth2/native-app"), ("Gmail scopes", "https://developers.google.com/workspace/gmail/api/auth/scopes"), ("Calendar API setup", "https://developers.google.com/workspace/calendar/api/quickstart/python")]
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "macOS Calendar · optional fallback",
            detail: "The local macOS Calendar reader is optional. Google Calendar takes priority when Google is connected so synced meetings are not duplicated. The local reader is used when Google Calendar is disconnected. Work Hub never changes Calendar events or attendance.",
            links: [("Open Calendar connection", "")]
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "AI usage · local tools need no key; OpenRouter is optional",
            detail: "Pi/Ollama, Codex CLI, and Claude Code detection and local Pi usage metadata need no new provider credential. To read OpenRouter key/account usage, create a key from OpenRouter’s Keys page, then paste it into Settings → Connections → Manage accounts → OpenRouter. AI Usage shows the resulting key/account metrics. A normal key reports key-level details; account credits and account activity require a management key. Use a management key only if you explicitly want those account-wide values. Local Pi totals remain separate from OpenRouter totals.",
            links: [("Open OpenRouter keys", "https://openrouter.ai/settings/keys"), ("Open AI Usage", "")]
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "Saved connections and Keychain prompts",
            detail: "Connections → Saved access checks a stable embedded Keychain service, then offers an explicit one-time move of Work Hub’s saved credentials. Approve any old-item reads only in the native macOS dialog; no provider token re-entry or new scope is needed. Old entries stay for rollback, and disconnect removes both copies. UI updates reuse the same signed reader; changing the reader or its location can still require macOS approval. Normal reads never silently fall back to old credentials. Use Authorize saved access if the service is locked, or Retry saved credentials after a failed read. This personal identity does not support Touch ID protected items. Google passkey sign-in is separate. Work Hub never asks for your Mac password in its own fields.",
            links: []
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "Assistant · local actions and reviewed answers",
            detail: "Open Assistant with ⌘K. Local work includes your tasks, projects, follow-ups, reviewed meeting notes and reviewed unsent email drafts. Use Examples to fill a request, then Ask. For example: Create project Payments; Create task Check rollout in project Payments for tomorrow with priority high; Mark Check rollout waiting for QA until tomorrow; Set quiet hours from 22:00 to 08:00. Exact local changes get a full preview and individual approval, expire after five minutes, and reject changed targets. You can also say Add Check deployment to Today, Put Verify release on my to-do list for tomorrow, Make Check rollout urgent, or Mark Check rollout as done. Review states match the Reviews menu: Ready, In progress, Waiting (with a reason), Needs attention and Done locally. Ambiguous names/dates ask for clarification. These commands work without a model. Questions about work need Apple Intelligence or a configured local Ollama model; select only the sources you want and inspect the exact prompt, age and omissions. Old conversation is not current source evidence. Use Clear chat to discard temporary chat and references. Slack status remains a separately scoped, confirmed write; messages, mail, approvals and merges are never sent.",
            links: []
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "Natural planning and local MR/PR code review",
            detail: "In Assistant, enable Local work and choose Plan local changes…. Describe an outcome, select an installed free local Ollama model, review the exact partial input, then Generate proposals. Review and approve each change individually; tasks, projects, steps, focus, waits and unsent local review drafts use current-target guards. Loaded review titles need their separate checkbox. The planner cannot read providers, run tools, post or mark an MR merged. In Reviews, choose Review code locally…, then Read bounded diff. GitLab/GitHub read-only APIs check the actual head/base before and after; at most 12 files and bounded lines are retained. Choose a local model, inspect each exact input and Generate local review. Findings are unverified hypotheses grounded in exact quoted diff lines; tests are not run. Review draft previews complete unsent wording before saving; Track verification in Today adds a Normal-priority linked task. Changed source heads, stopped/expired context and newer saved drafts block stale writes. Temporary findings are discarded on close; only explicitly saved drafts/tasks persist. This is separate from Sensei snapshot import; no cloud-capable Sensei CLI is launched. Install free models under Settings → Local models first. Existing source scopes are retained; inaccessible code stays unavailable.",
            links: []
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "Email replies · reviewed local drafts, never sent",
            detail: "Choose a fresh email in Assistant → Sources and context, then Draft reply locally…. Inspect the original sender, subject, metadata check time and link; write or paste wording, then Save locally. For AI help, separately include the chosen email text, review the local prompt and copy the suggested wording. Chat supports Save email draft for selected email to TEXT, Update email draft EXACT SUBJECT to TEXT, Delete email draft EXACT SUBJECT, and Show email drafts. Changes are individually reviewed; ambiguous names ask for clarification. Inbox → Drafts and Today → Review drafts keep saved wording available offline. Copy, Cancel, confirmed Delete and guarded organization Undo are available; failed/stale saves keep the editor open. Project/follow-up/reply tracking stay separate and are preserved. Saving does not create a Gmail draft, send, mark read or confirm replying. Saved wording can appear in Local work’s exact model preview; a host notice keeps sending unverified. First draft save requires organization schema 3, which older binaries reject. Full local backup/review/restore includes complete draft text and source metadata. No extra Google scope or original-body read is needed to author a local draft from already loaded metadata.",
            links: []
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "Slack chat reads and reviewed task capture",
            detail: "In Assistant, choose Today, last 24 hours or last 7 days, then Read selected channels or Read selected DMs. DMs keep their separate same-account token and explicit conversation selection. You can also say Read selected Slack channels today or Read selected Slack DMs in the last 24 hours. No model or task-file read is required for this explicit source read. Completed samples show original message links, retained choices and partial coverage; unavailable reads are never called empty. Choose one message, then Review task from selected Slack message…. Review excerpt/link, edit task title/details/project/date/priority and Save task. Chat supports Create task from selected Slack message or Add message S1/D1 from latest Slack read to Today. A bare historical reference cannot choose a message. New captures default Normal and reuse existing scoped message tasks unchanged, including completed work and projects. Source/selection/15-minute age and approval guards apply. Explicit read exchanges stay display-only; model questions still need separate selected-source context. Clear chat discards temporary read choices. No post, provider read flag, automatic urgency or ownership is inferred.",
            links: []
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "Free local AI and English/Hindi meeting direction",
            detail: "The personal agent must need no paid AI API or subscription. The open-source default direction is Qwen through local Ollama for reasoning and multilingual Whisper for English/Hindi transcription. Apple’s on-device model is free but proprietary and remains an optional existing model. Work Hub supports local Apple/Ollama questions and a selected-folder multilingual Whisper capture adapter. Meeting Notes offers local model validation, bounded audio windows, approximate word ranges and visible gaps; Apple English speech is an explicit alternative. Real English/Hindi recognition and long-meeting quality still need acceptance. Meeting Notes now offers Apple or an explicitly selected installed Ollama model for running/final summaries, with model-bound cache/retry and no automatic fallback. Settings → Local models has deliberate free Whisper and Qwen installation, progress, cancellation and verified speech files; Ollama runtime itself comes from its official Mac download. No model download or listening starts by opening setup. Models require local assets and memory. No paid/cloud fallback or model download starts automatically. Use a small quantized model under a heavy development workload; evaluate stronger models and mixed-language recognition on consented samples before a real long-meeting acceptance test.",
            links: []
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "Long meetings · capture, review, project tasks",
            detail: "Use a meeting’s Notes button or the microphone menu. Confirm participant awareness, prepare local English speech assets, and explicitly choose the meeting application; optionally include your microphone. Nothing starts automatically. The visible overlay offers Pause/Stop and elapsed time. Close, lock or sleep stops capture. There is no three-hour time cutoff; temporary text is capped at 2 MB and gaps are disclosed. Optional running local notes process stable sections and pause if speech falls behind. After Stop, correct the text, review exact prompts, and Analyze. Retry reuses successful sections. Combined notes process all sections; check the retained section notes for missed facts. Project keywords only propose a match: choose a project or Keep unassigned, check ownership/priority and individually Add to Today. Review & save notes stores the reviewed summary, section notes and accepted task links locally, excluding raw transcript and audio. Saved notes are in Today and Projects. Recognition and summaries can be wrong; no attendance or speaker identity is inferred. If the model is unavailable, review a manual summary explicitly before saving.",
            links: []
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "Work steps and dependencies",
            detail: "Open Context from a task, Inbox item, review or project item. Add, rename, check, reorder or remove work steps, then Save context. Dependency choices use your local tasks: completed tasks release a dependency; open, dismissed or unavailable tasks still block. Cycles are rejected. Today skips blocked tasks when choosing Next commitment, while Projects → Waiting keeps them visible. Checking a step does not complete the parent task or change a provider. Chat examples: Add step Inspect build to Review rollout; Complete step Inspect build for Review rollout; Make task Review rollout depend on task Check pipeline; Clear steps for Review rollout. Each chat change gets its exact approval preview. Organization Undo restores a compatible prior save. Manual retention keeps tasks with saved plans and tasks required by a plan; clear those links explicitly before cleanup.",
            links: []
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "Back up and recover local work",
            detail: "Open Settings → Privacy & retention → Local work backup and recovery, or say Open local backups in Assistant. Save a backup to a private folder. It includes the five local work sections: tasks; source choices and unsent review drafts; projects/context/plans and reviewed unsent email drafts; reviewed notes; and local meeting choices. Source accounts, credentials, preferences, usage feeds and raw audio/transcripts are excluded. Review a backup before applying: Merge selects new records and keeps current conflicts by default; Complete restore replaces local work and lists removals. Finish unsaved edits first. Restoring resets local editors and pending suggestions, and is blocked during capture or analysis. Unverified legacy Calendar references stay saved as unavailable links instead of attaching to another account. Interrupted writes recover through a durable journal. One guarded rollback survives relaunch; newer edits to affected files block Undo, and unchanged files are kept. Export previous files or discard rollback explicitly. Backups are owner-only, not app-encrypted; limits are 8 MB per work section and 64 MB per archive. A rescue backup can preserve unreadable current bytes, but applying a backup requires supported valid records.",
            links: []
        ))
        guide.addArrangedSubview(setupGuideCard(
            title: "FAQs and safety",
            detail: "Why does a token appear only once? Providers commonly show it only at creation, so keep it in a password manager until pasted. Who should approve it? Use your own account first; ask your company admin only if workspace policy blocks app installation, OAuth consent, or the needed repository/team scope. Where are credentials stored? In macOS Keychain, not in chat or project files. How do I stop access? Disconnect the source in Work Hub and revoke the token or OAuth grant at its provider. What if it says stale, partial, or unavailable? Open Connections to see scope/state, then refresh; an empty result is shown separately from a failed request. Does Work Hub post, merge, approve, or change incidents? No; Slack status is the only optional write and each change is explicitly confirmed.",
            links: []
        ))
        return guide
    }

    private func setupGuideCard(title: String, detail: String, links: [(String, String)]) -> NSView {
        let card = vertical([], spacing: 8)
        card.addArrangedSubview(label(title, size: 14, weight: .semibold, color: .labelColor))
        card.addArrangedSubview(bodyLabel(detail, size: 11, color: .secondaryLabelColor, lines: 0))
        if !links.isEmpty {
            let linkColumn = vertical([], spacing: 4)
            for (title, url) in links {
                let link = button(title, action: #selector(openSetupGuideLink(_:)))
                link.toolTip = url.isEmpty ? title : url
                link.isEnabled = !url.isEmpty || title == "Open Calendar connection" || title == "Open Google connection" || title == "Open AI Usage"
                linkColumn.addArrangedSubview(link)
            }
            card.addArrangedSubview(linkColumn)
        }
        stylePanel(card)
        fillArrangedViewsToWidth(of: card)
        return card
    }

    @objc private func openSetupGuideLink(_ sender: NSButton) {
        guard let value = sender.toolTip else { return }
        if value == "Open Calendar connection" || value == "Open Google connection" {
            hasChosenConnectionsTab = true
            selectedConnectionsTab = 0
            connectionsTabControl?.selectedSegment = 0
            updateConnectionsTabVisibility()
            if let section = connectionSectionViews[value == "Open Google connection" ? "connections.gmail" : "connections.calendar"] { _ = section.scrollToVisible(section.bounds) }
            return
        }
        if value == "Open AI Usage" {
            openAIUsage()
            return
        }
        guard let url = URL(string: value), url.scheme == "https", url.host != nil else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func updateConnectionsTab(_ sender: NSSegmentedControl) {
        hasChosenConnectionsTab = true
        selectedConnectionsTab = sender.selectedSegment
        updateConnectionsTabVisibility()
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        pageDocumentView?.fit(width: scrollView.contentView.bounds.width, minimumHeight: scrollView.contentView.bounds.height)
    }

    private func updateConnectionsTabVisibility() {
        connectionsSourceGroup?.isHidden = selectedConnectionsTab != 0
        connectionsPreferencesGroup?.isHidden = selectedConnectionsTab != 1
        connectionsGuideGroup?.isHidden = selectedConnectionsTab != 2
    }

    @objc private func jumpToConnectionSection(_ sender: NSPopUpButton) {
        guard let identifier = sender.selectedItem?.representedObject as? String,
              let section = connectionSectionViews[identifier] else { return }
        if let tab = connectionSectionTabs[identifier] {
            hasChosenConnectionsTab = true
            selectedConnectionsTab = tab
            connectionsTabControl?.selectedSegment = tab
            updateConnectionsTabVisibility()
        }
        _ = section.scrollToVisible(section.bounds)
    }

    private func makeDailyRhythmPreferences() -> NSView {
        let panel = vertical([], spacing: 8)
        panel.addArrangedSubview(label("Daily rhythm", size: 15, weight: .semibold, color: .labelColor))
        panel.addArrangedSubview(bodyLabel("The Today panel shows a morning plan before 11 a.m., then a day summary, and switches to wrap-up at your chosen local time. Morning AI drafting and evening recap prompts are local; they never send or copy data automatically.", size: 11, color: .secondaryLabelColor, lines: 3))
        let picker = NSPopUpButton()
        picker.setAccessibilityLabel("Start Today wrap-up after this local time")
        for hour in DailyWorkdayPreferences.availableHours {
            let hour12 = hour % 12 == 0 ? 12 : hour % 12
            let meridiem = hour < 12 ? "AM" : "PM"
            picker.addItem(withTitle: "\(hour12):00 \(meridiem)")
            picker.lastItem?.tag = hour
        }
        picker.selectItem(withTag: DailyWorkdayPreferences.load().wrapUpHour)
        picker.target = self
        picker.action = #selector(updateDailyWrapUpHour(_:))
        panel.addArrangedSubview(horizontal([label("Wrap up after", size: 12, weight: .medium, color: .labelColor), NSView(), picker], spacing: 10))
        let morningPrompt = NSButton(checkboxWithTitle: "Offer a local AI plan each morning when Work Hub opens", target: self, action: #selector(updateMorningPlanPromptPreference(_:)))
        morningPrompt.state = DailyMorningPlanPromptPreferences.load().isEnabled ? .on : .off
        morningPrompt.setAccessibilityLabel("Offer a local AI task draft once each morning when Work Hub opens")
        panel.addArrangedSubview(morningPrompt)
        let loginStatus = loginItemStatus()
        let launchAtLogin = NSButton(checkboxWithTitle: "Open Work Hub when I sign in", target: self, action: #selector(updateLaunchAtLoginPreference(_:)))
        launchAtLogin.state = loginStatus.isSelected ? .on : .off
        launchAtLogin.setAccessibilityLabel("Open Work Hub when you sign in to this Mac")
        launchAtLoginCheckbox = launchAtLogin
        panel.addArrangedSubview(launchAtLogin)
        let loginStatusLabel = bodyLabel(loginStatus.message, size: 10, color: loginStatus.needsApproval ? .systemOrange : .secondaryLabelColor, lines: 2)
        launchAtLoginStatusLabel = loginStatusLabel
        panel.addArrangedSubview(loginStatusLabel)
        let loginSettingsButton = button("Open Login Items Settings", action: #selector(openLoginItemsSettings))
        loginSettingsButton.isHidden = !loginStatus.needsApproval
        launchAtLoginSettingsButton = loginSettingsButton
        panel.addArrangedSubview(loginSettingsButton)
        panel.addArrangedSubview(bodyLabel("At sign-in, Work Hub opens this app so your morning prompt can run. If you already connected providers and enabled automatic refresh, their configured requests can run after launch. This setting does not add credentials or connect services.", size: 10, color: .secondaryLabelColor, lines: 3))
        let wrapUpPrompt = NSButton(checkboxWithTitle: "Offer a local day recap after wrap-up time", target: self, action: #selector(updateWrapUpPromptPreference(_:)))
        wrapUpPrompt.state = DailyWrapUpPromptPreferences.load().isEnabled ? .on : .off
        wrapUpPrompt.setAccessibilityLabel("Offer a local daily recap once after the configured wrap-up time")
        panel.addArrangedSubview(wrapUpPrompt)
        stylePanel(panel)
        fillArrangedViewsToWidth(of: panel)
        return panel
    }

    @objc private func updateDailyWrapUpHour(_ sender: NSPopUpButton) {
        guard let hour = sender.selectedItem?.tag else { return }
        DailyWorkdayPreferences(wrapUpHour: hour).save()
    }

    @objc private func updateMorningPlanPromptPreference(_ sender: NSButton) {
        let current = DailyMorningPlanPromptPreferences.load()
        DailyMorningPlanPromptPreferences(isEnabled: sender.state == .on, lastPromptDay: current.lastPromptDay).save()
        if sender.state == .on { checkForDailyWorkdayPrompt() }
    }

    @objc private func updateWrapUpPromptPreference(_ sender: NSButton) {
        let current = DailyWrapUpPromptPreferences.load()
        DailyWrapUpPromptPreferences(isEnabled: sender.state == .on, lastPromptDay: current.lastPromptDay).save()
        if sender.state == .on { checkForDailyWorkdayPrompt() }
    }

    @objc private func updateLaunchAtLoginPreference(_ sender: NSButton) {
        let service = SMAppService.mainApp
        do {
            if sender.state == .on {
                if service.status != .enabled && service.status != .requiresApproval {
                    try service.register()
                }
            } else if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
            let status = service.status
            sender.state = status == .enabled || status == .requiresApproval ? .on : .off
            if status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
            show(page: .connections)
        } catch {
            sender.state = service.status == .enabled || service.status == .requiresApproval ? .on : .off
            let alert = makeWorkHubAlert()
            alert.messageText = "Couldn’t update Work Hub sign-in behavior"
            alert.informativeText = "\(error.localizedDescription)\n\nOpen Login Items in System Settings to review Work Hub’s status."
            alert.addButton(withTitle: "Open Login Items Settings")
            alert.addButton(withTitle: "OK")
            if alert.runModal() == .alertFirstButtonReturn { SMAppService.openSystemSettingsLoginItems() }
            show(page: .connections)
        }
    }

    @objc private func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func refreshLaunchAtLoginStatus() {
        let status = loginItemStatus()
        launchAtLoginCheckbox?.state = status.isSelected ? .on : .off
        launchAtLoginStatusLabel?.stringValue = status.message
        launchAtLoginStatusLabel?.textColor = status.needsApproval ? .systemOrange : .secondaryLabelColor
        launchAtLoginSettingsButton?.isHidden = !status.needsApproval
    }

    private func loginItemStatus() -> LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .awaitingApproval
        case .notRegistered: .off
        case .notFound: .unavailable
        @unknown default: .unknown
        }
    }

    private func checkForDailyWorkdayPrompt(now: Date = .now) {
        guard !ProcessInfo.processInfo.arguments.contains("--ui-qa") else { return }
        guard !isShowingLateMeetingPrompt,
              view.window?.isVisible == true else { return }

        let morningPreferences = DailyMorningPlanPromptPreferences.load()
        if isRefreshingOverviewSources {
            _ = morningPlanPromptSchedule.promptDateIfReady(
                at: now,
                refreshInProgress: true,
                preferences: morningPreferences
            )
            return
        }

        if let prompt = nativeWorkflow.dailyCheckIn, !Calendar.current.isDate(prompt.date,inSameDayAs:now) { nativeWorkflow.dailyCheckIn = nil }
        guard nativeWorkflow.dailyCheckIn == nil, !MeetingAssistant.shared.active, !MeetingAssistant.shared.busy else { return }
        if let date = morningPlanPromptSchedule.promptDateIfReady(at:now,refreshInProgress:false,preferences:morningPreferences) {
            let commands = Set(snapshot.aiCommandLineTools.map(\.command))
            let appleAvailable: Bool
            if #available(macOS 26.0, *) { appleAvailable = OnDeviceFoundationModelAssistant.isAvailable } else { appleAvailable = false }
            let needsSetup = !appleAvailable && !DailyMorningPlanPromptPreferences.missingDraftRunners(detectedCommands:commands).isEmpty
            nativeWorkflow.dailyCheckIn = .init(date:date,title:needsSetup ? "Prepare your morning plan" : "Ready to plan your day?",detail:"Review local context and suggestions before adding commitments. Your current work stays open.",actionTitle:needsSetup ? "Task drafting setup" : "Review plan",perform:{ [weak self] in
                DailyMorningPlanPromptPreferences.load().resolving(needsSetup ? .openSetup : .startDraft,at:date).save()
                if needsSetup { self?.show(page:.aiUsage) } else { self?.draftTodayTasksLocally() }
            },dismiss:{ DailyMorningPlanPromptPreferences.load().resolving(.notNow,at:date).save() })
            return
        }
        let preferences = DailyWrapUpPromptPreferences.load()
        guard preferences.shouldPrompt(at:now,afterHour:DailyWorkdayPreferences.load().wrapUpHour) else { return }
        preferences.markPrompted(at:now).save()
        nativeWorkflow.dailyCheckIn = .init(date:now,title:"Ready to wrap up?",detail:"Review local tasks, meeting choices and follow-ups when you're ready. Source snapshots may be stale.",actionTitle:"Review day",perform:{ [weak self] in self?.reviewTodayRecap() },dismiss:{})
    }

    @objc private func updateOfflineModePreference(_ sender: NSButton) {
        NetworkAccessPolicy.setOfflineOnly(sender.state == .on)
        configureOverviewAutoRefreshTimer()
        show(page: .connections)
    }

    private func makeLocalTaskRetentionPreferences() -> NSView {
        let preferences = DailyTaskRetentionPreferences.load()
        let panel = vertical([], spacing: 9)
        panel.addArrangedSubview(label("Local task retention", size: 15, weight: .semibold, color: .labelColor))
        panel.addArrangedSubview(bodyLabel("Cleanup is always manual. It only removes old completed or dismissed tasks; open and overdue tasks are never removed.", size: 11, color: .secondaryLabelColor, lines: 3))

        let picker = NSPopUpButton(frame: .zero, pullsDown: false)
        let keepForever = NSMenuItem(title: "Keep indefinitely", action: nil, keyEquivalent: "")
        keepForever.tag = 0
        picker.menu?.addItem(keepForever)
        for days in DailyTaskRetentionPreferences.availableDays {
            let item = NSMenuItem(title: "\(days) days", action: nil, keyEquivalent: "")
            item.tag = days
            picker.menu?.addItem(item)
        }
        let selectedTag = preferences.days ?? 0
        let selectedIndex = picker.indexOfItem(withTag: selectedTag)
        if selectedIndex >= 0 { picker.selectItem(at: selectedIndex) }
        picker.target = self
        picker.action = #selector(updateDailyTaskRetentionPreference(_:))
        picker.setAccessibilityLabel("Resolved task retention period")

        let status = bodyLabel("No tasks are automatically deleted.", size: 11, color: .secondaryLabelColor, lines: 3)
        taskRetentionStatusLabel = status
        let cleanup = button("Clean up old tasks…", action: #selector(cleanUpResolvedTasks))
        taskRetentionCleanupButton = cleanup
        cleanup.isEnabled = preferences.days != nil
        panel.addArrangedSubview(horizontal([
            label("Keep resolved tasks", size: 12, weight: .medium, color: .labelColor), NSView(), picker
        ], spacing: 10))
        panel.addArrangedSubview(status)
        panel.addArrangedSubview(cleanup)
        stylePanel(panel)
        fillArrangedViewsToWidth(of: panel)
        return panel
    }

    private func makeLocalSourceAlertPreferences() -> NSView {
        let preferences = LocalSourceAlertPreferences.load()
        let panel = vertical([], spacing: 8)
        panel.addArrangedSubview(label("Local source alerts", size: 15, weight: .semibold, color: .labelColor))
        if WorkHubRuntimeMode.isSourceRun {
            panel.addArrangedSubview(bodyLabel(WorkHubRuntimeMode.unavailableMacOSServicesMessage, size: 11, color: .systemOrange, lines: 3))
            stylePanel(panel)
            fillArrangedViewsToWidth(of: panel)
            return panel
        }
        panel.addArrangedSubview(bodyLabel("After a successful Overview refresh, alert about new High or Urgent follow-ups. By default alerts are generic. You can optionally show source and task-category counts; task titles, message text, IDs, and links are never included. Alerts are deduplicated and quiet during the selected local hours.", size: 11, color: .secondaryLabelColor, lines: 4))
        let toggle = NSButton(checkboxWithTitle: "Notify me about new high-priority source updates", target: self, action: #selector(updateLocalSourceAlertPreference(_:)))
        toggle.state = preferences.isEnabled ? .on : .off
        toggle.setAccessibilityLabel("Enable local notifications for new high or urgent source updates")
        localSourceAlertToggle = toggle
        panel.addArrangedSubview(toggle)

        let breakdownToggle = NSButton(checkboxWithTitle: "Show source and category counts in alerts", target: self, action: #selector(updateLocalSourceAlertBreakdownPreference(_:)))
        breakdownToggle.state = preferences.includeSourceBreakdown ? .on : .off
        breakdownToggle.setAccessibilityLabel("Include source names and task category counts in Work Hub alerts")
        localSourceAlertBreakdownToggle = breakdownToggle
        panel.addArrangedSubview(breakdownToggle)

        let status = bodyLabel(
            preferences.isEnabled ? "Checking macOS notification permission…" : "Off. Work Hub will not request notification permission until you enable alerts.",
            size: 10,
            color: .secondaryLabelColor,
            lines: 2
        )
        localSourceAlertStatusLabel = status
        panel.addArrangedSubview(status)
        let testAlert = button("Send test alert", action: #selector(sendLocalSourceAlertTest(_:)))
        testAlert.setAccessibilityLabel("Send a generic Work Hub notification test")
        testAlert.toolTip = "Sends a generic test notification without source or task details."
        panel.addArrangedSubview(horizontal([testAlert, NSView()], spacing: 8))
        panel.addArrangedSubview(sourceAlertQuietTimePicker(title: "Quiet hours start", selected: preferences.quietStartMinute, identifier: "start"))
        panel.addArrangedSubview(sourceAlertQuietTimePicker(title: "Quiet hours end", selected: preferences.quietEndMinute, identifier: "end"))
        stylePanel(panel)
        fillArrangedViewsToWidth(of: panel)
        if preferences.isEnabled { refreshLocalSourceAlertPermissionStatus() }
        return panel
    }

    @objc private func sendLocalSourceAlertTest(_ sender: NSButton) {
        guard !WorkHubRuntimeMode.isSourceRun else {
            localSourceAlertStatusLabel?.stringValue = WorkHubRuntimeMode.unavailableMacOSServicesMessage
            return
        }
        sender.isEnabled = false
        localSourceAlertStatusLabel?.stringValue = "Checking macOS notification settings…"
        localSourceAlertStatusLabel?.textColor = .secondaryLabelColor

        UNUserNotificationCenter.current().getNotificationSettings { [weak self, weak sender] settings in
            let authorizationStatus = settings.authorizationStatus
            DispatchQueue.main.async {
                guard let self, let sender else { return }
                guard authorizationStatus == .authorized || authorizationStatus == .provisional else {
                    sender.isEnabled = true
                    self.localSourceAlertStatusLabel?.stringValue = authorizationStatus == .denied
                        ? "Notifications are blocked in macOS System Settings. Enable them for Work Hub, then try the test again."
                        : "Enable local source alerts first to ask macOS for notification permission."
                    self.localSourceAlertStatusLabel?.textColor = .systemOrange
                    return
                }

                let content = UNMutableNotificationContent()
                content.title = "Work Hub notification test"
                content.body = "Work Hub can send local alerts. Source and task details stay private."
                let request = UNNotificationRequest(
                    identifier: "workhub-notification-test-\(UUID().uuidString)",
                    content: content,
                    trigger: nil
                )
                UNUserNotificationCenter.current().add(request) { error in
                    DispatchQueue.main.async {
                        sender.isEnabled = true
                        if let error {
                            self.localSourceAlertStatusLabel?.stringValue = "Couldn’t queue the test alert: \(error.localizedDescription)"
                            self.localSourceAlertStatusLabel?.textColor = .systemOrange
                        } else {
                            self.localSourceAlertStatusLabel?.stringValue = "Test alert queued. macOS notification settings and Focus control when it appears."
                            self.localSourceAlertStatusLabel?.textColor = .systemGreen
                        }
                    }
                }
            }
        }
    }

    private func sourceAlertQuietTimePicker(title: String, selected: Int, identifier: String) -> NSView {
        let picker = NSPopUpButton(frame: .zero, pullsDown: false)
        picker.identifier = NSUserInterfaceItemIdentifier(identifier)
        picker.target = self
        picker.action = #selector(updateLocalSourceAlertQuietHours(_:))
        for minute in stride(from: 0, to: 1440, by: 30) {
            let itemTitle = String(format: "%02d:%02d", minute / 60, minute % 60)
            picker.addItem(withTitle: itemTitle)
            picker.lastItem?.representedObject = minute
        }
        let snapped = (min(max(selected, 0), 1439) / 30) * 30
        picker.selectItem(withTitle: String(format: "%02d:%02d", snapped / 60, snapped % 60))
        picker.setAccessibilityLabel(title)
        return horizontal([label(title, size: 11, weight: .medium, color: .secondaryLabelColor), NSView(), picker], spacing: 10)
    }

    @objc private func updateLocalSourceAlertQuietHours(_ sender: NSPopUpButton) {
        guard let identifier = sender.identifier?.rawValue,
              let minute = sender.selectedItem?.representedObject as? Int else { return }
        let current = LocalSourceAlertPreferences.load()
        let updated = LocalSourceAlertPreferences(
            isEnabled: current.isEnabled,
            includeSourceBreakdown: current.includeSourceBreakdown,
            quietStartMinute: identifier == "start" ? minute : current.quietStartMinute,
            quietEndMinute: identifier == "end" ? minute : current.quietEndMinute
        )
        updated.save()
    }

    @objc private func updateLocalSourceAlertPreference(_ sender: NSButton) {
        guard !WorkHubRuntimeMode.isSourceRun else {
            sender.state = .off
            localSourceAlertStatusLabel?.stringValue = WorkHubRuntimeMode.unavailableMacOSServicesMessage
            return
        }
        guard sender.state == .on else {
            let current = LocalSourceAlertPreferences.load()
            LocalSourceAlertPreferences(isEnabled: false, includeSourceBreakdown: current.includeSourceBreakdown, quietStartMinute: current.quietStartMinute, quietEndMinute: current.quietEndMinute).save()
            do { try sourceNotifications.enabledChanged(false) }
            catch { nativeWorkflow.sourceAlertStatus = error.localizedDescription }
            localSourceAlertStatusLabel?.stringValue = "Off. No source alerts will be delivered."
            localSourceAlertStatusLabel?.textColor = .secondaryLabelColor
            return
        }

        sender.state = .off
        sender.isEnabled = false
        let requestID = UUID()
        localSourceAlertAuthorizationRequestID = requestID
        localSourceAlertStatusLabel?.stringValue = "Requesting macOS notification permission…"
        localSourceAlertStatusLabel?.textColor = .secondaryLabelColor
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self, weak sender] in
            guard let self, self.localSourceAlertAuthorizationRequestID == requestID else { return }
            self.localSourceAlertAuthorizationRequestID = nil
            let current = LocalSourceAlertPreferences.load()
            LocalSourceAlertPreferences(isEnabled: false, includeSourceBreakdown: current.includeSourceBreakdown, quietStartMinute: current.quietStartMinute, quietEndMinute: current.quietEndMinute).save()
            sender?.state = .off
            sender?.isEnabled = true
            self.localSourceAlertStatusLabel?.stringValue = "macOS didn’t respond. Check System Settings → Notifications → Work Hub, then try again."
            self.localSourceAlertStatusLabel?.textColor = .systemOrange
        }
        Task {
            do {
                let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                await MainActor.run {
                    guard self.localSourceAlertAuthorizationRequestID == requestID else { return }
                    self.localSourceAlertAuthorizationRequestID = nil
                    let current = LocalSourceAlertPreferences.load()
                    sender.isEnabled = true
                    if granted {
                        LocalSourceAlertPreferences(isEnabled: true, includeSourceBreakdown: current.includeSourceBreakdown, quietStartMinute: current.quietStartMinute, quietEndMinute: current.quietEndMinute).save()
                        do { try self.sourceNotifications.enabledChanged(true) }
                        catch { self.nativeWorkflow.sourceAlertStatus = error.localizedDescription }
                        sender.state = .on
                        self.localSourceAlertStatusLabel?.stringValue = current.includeSourceBreakdown
                            ? "On · new High/Urgent source and category counts are shown; item contents stay private."
                            : "On · only new High/Urgent source updates trigger a generic local alert."
                        self.localSourceAlertStatusLabel?.textColor = .systemGreen
                    } else {
                        sender.state = .off
                        LocalSourceAlertPreferences(isEnabled: false, includeSourceBreakdown: current.includeSourceBreakdown, quietStartMinute: current.quietStartMinute, quietEndMinute: current.quietEndMinute).save()
                        self.localSourceAlertStatusLabel?.stringValue = "macOS notifications are not allowed. Enable them for Work Hub in System Settings, then try again."
                        self.localSourceAlertStatusLabel?.textColor = .systemOrange
                    }
                }
            } catch {
                await MainActor.run {
                    guard self.localSourceAlertAuthorizationRequestID == requestID else { return }
                    self.localSourceAlertAuthorizationRequestID = nil
                    let current = LocalSourceAlertPreferences.load()
                    LocalSourceAlertPreferences(isEnabled: false, includeSourceBreakdown: current.includeSourceBreakdown, quietStartMinute: current.quietStartMinute, quietEndMinute: current.quietEndMinute).save()
                    sender.state = .off
                    sender.isEnabled = true
                    self.localSourceAlertStatusLabel?.stringValue = "Couldn’t request notification permission: \(error.localizedDescription)"
                    self.localSourceAlertStatusLabel?.textColor = .systemOrange
                }
            }
        }
    }

    @objc private func updateLocalSourceAlertBreakdownPreference(_ sender: NSButton) {
        let current = LocalSourceAlertPreferences.load()
        let updated = LocalSourceAlertPreferences(
            isEnabled: current.isEnabled,
            includeSourceBreakdown: sender.state == .on,
            quietStartMinute: current.quietStartMinute,
            quietEndMinute: current.quietEndMinute
        )
        updated.save()
        if updated.isEnabled {
            localSourceAlertStatusLabel?.stringValue = updated.includeSourceBreakdown
                ? "On · new High/Urgent source and category counts are shown; item contents stay private."
                : "On · only new High/Urgent source updates trigger a generic local alert."
        }
    }

    private func refreshLocalSourceAlertPermissionStatus() {
        guard !WorkHubRuntimeMode.isSourceRun else {
            localSourceAlertStatusLabel?.stringValue = WorkHubRuntimeMode.unavailableMacOSServicesMessage
            return
        }
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let authorizationStatus = settings.authorizationStatus
            DispatchQueue.main.async {
                guard let self else { return }
                guard LocalSourceAlertPreferences.load().isEnabled else { return }
                switch authorizationStatus {
                case .authorized, .provisional:
                    let preferences = LocalSourceAlertPreferences.load()
                    self.localSourceAlertStatusLabel?.stringValue = preferences.includeSourceBreakdown
                        ? "On · new High/Urgent source and category counts are shown; item contents stay private."
                        : "On · only new High/Urgent source updates trigger a generic local alert."
                    self.localSourceAlertStatusLabel?.textColor = .systemGreen
                case .denied:
                    let current = LocalSourceAlertPreferences.load()
                    LocalSourceAlertPreferences(isEnabled: false, includeSourceBreakdown: current.includeSourceBreakdown, quietStartMinute: current.quietStartMinute, quietEndMinute: current.quietEndMinute).save()
                    self.localSourceAlertToggle?.state = .off
                    self.localSourceAlertStatusLabel?.stringValue = "Notifications are blocked in macOS System Settings; source alerts are off."
                    self.localSourceAlertStatusLabel?.textColor = .systemOrange
                case .notDetermined:
                    self.localSourceAlertStatusLabel?.stringValue = "Enable alerts to ask macOS for notification permission."
                    self.localSourceAlertStatusLabel?.textColor = .secondaryLabelColor
                @unknown default:
                    self.localSourceAlertStatusLabel?.stringValue = "Notification permission state is unavailable."
                    self.localSourceAlertStatusLabel?.textColor = .systemOrange
                }
            }
        }
    }

    @objc private func updateDailyTaskRetentionPreference(_ sender: NSPopUpButton) {
        let tag = sender.selectedItem?.tag ?? 0
        let preferences = DailyTaskRetentionPreferences(days: tag == 0 ? nil : tag)
        preferences.save()
        taskRetentionCleanupButton?.isEnabled = preferences.days != nil
        taskRetentionStatusLabel?.stringValue = preferences.days.map {
            "Manual cleanup can remove completed/dismissed tasks older than \($0) days. Open tasks and saved plan/dependency tasks remain."
        } ?? "No tasks are automatically deleted."
    }

    @objc private func cleanUpResolvedTasks() {
        guard let cutoff = DailyTaskRetentionPreferences.load().cutoff() else { return }
        do {
            let protected = WorkPlanGraph.protectedTaskIDs(contexts: try nativeWorkflow.organizationStore.load().contexts)
            let candidates = try dailyTaskStore.resolvedTasks(olderThan: cutoff, protectedTaskIDs: protected)
            let alert = makeWorkHubAlert()
            alert.messageText = candidates.isEmpty ? "Nothing to clean up" : "Remove \(candidates.count) old resolved task(s)?"
            alert.informativeText = candidates.isEmpty ? "No unprotected completed or dismissed task is eligible for cleanup. Tasks with saved plans or needed as dependencies are kept. Nothing was removed." : "Review the exact local tasks below. Their completion/dismissal is older than "+cutoff.formatted(date: .abbreviated, time: .shortened)+". Removal is permanent. Open and overdue tasks, tasks with saved work plans or referenced by dependencies, projects, saved notes and source accounts are kept."
            if !candidates.isEmpty {
                let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 500, height: 240))
                let text = NSTextView(frame: scroll.bounds); text.isEditable = false; text.isSelectable = true; text.font = .systemFont(ofSize: 12)
                text.string = candidates.map { $0.title+" · "+$0.state.rawValue+" · "+($0.completedAt ?? $0.dismissedAt ?? $0.createdAt).formatted(date: .abbreviated, time: .shortened) }.joined(separator: "\n\n")
                text.isVerticallyResizable = true; text.textContainer?.widthTracksTextView = true
                scroll.documentView = text; scroll.hasVerticalScroller = true; alert.accessoryView = scroll
                alert.alertStyle = .warning; alert.addButton(withTitle: "Remove reviewed tasks"); alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                let currentProtected = WorkPlanGraph.protectedTaskIDs(contexts: try nativeWorkflow.organizationStore.load().contexts)
                let count = try dailyTaskStore.removeReviewedResolvedTasks(candidates, olderThan: cutoff, protectedTaskIDs: currentProtected)
                nativeWorkflow.reloadLocal(); nativeWorkflow.notice = "Removed \(count) reviewed resolved task(s)."
                taskRetentionStatusLabel?.stringValue = nativeWorkflow.notice ?? "Cleanup finished."
            } else { alert.addButton(withTitle: "Done"); alert.runModal() }
        } catch { presentTaskError(error) }
    }

    private func makeGitLabPipelineAttentionPreferences() -> NSView {
        let preferences = GitLabPipelineAttentionPreferences.load()
        let panel = vertical([], spacing: 8)
        panel.addArrangedSubview(label("Pipeline attention", size: 15, weight: .semibold, color: .labelColor))
        panel.addArrangedSubview(bodyLabel("Add a local Today follow-up when a GitLab pipeline exceeds these durations. Work Hub only reads pipeline state and never changes a pipeline.", size: 11, color: .secondaryLabelColor, lines: 3))

        let queuedValue = label("\(preferences.queuedMinutes) min", size: 12, weight: .medium, color: .labelColor)
        queuedPipelineThresholdLabel = queuedValue
        let queuedStepper = pipelineThresholdStepper(value: preferences.queuedMinutes, tag: 1, label: "Queued pipeline attention threshold in minutes")
        panel.addArrangedSubview(horizontal([
            label("Queued", size: 12, weight: .medium, color: .labelColor), NSView(), queuedValue, queuedStepper
        ], spacing: 10))

        let runningValue = label("\(preferences.runningMinutes) min", size: 12, weight: .medium, color: .labelColor)
        runningPipelineThresholdLabel = runningValue
        let runningStepper = pipelineThresholdStepper(value: preferences.runningMinutes, tag: 2, label: "Running pipeline attention threshold in minutes")
        panel.addArrangedSubview(horizontal([
            label("Running", size: 12, weight: .medium, color: .labelColor), NSView(), runningValue, runningStepper
        ], spacing: 10))
        stylePanel(panel)
        fillArrangedViewsToWidth(of: panel)
        return panel
    }

    private func pipelineThresholdStepper(value: Int, tag: Int, label accessibilityLabel: String) -> NSStepper {
        let stepper = NSStepper()
        stepper.minValue = Double(GitLabPipelineAttentionPreferences.minimumMinutes)
        stepper.maxValue = Double(GitLabPipelineAttentionPreferences.maximumMinutes)
        stepper.increment = 1
        stepper.integerValue = value
        stepper.tag = tag
        stepper.target = self
        stepper.action = #selector(updateGitLabPipelineAttentionPreference(_:))
        stepper.setAccessibilityLabel(accessibilityLabel)
        stepper.toolTip = "Choose 1 to 180 minutes"
        return stepper
    }

    @objc private func updateGitLabPipelineAttentionPreference(_ sender: NSStepper) {
        let current = GitLabPipelineAttentionPreferences.load()
        let updated = GitLabPipelineAttentionPreferences(
            queuedMinutes: sender.tag == 1 ? sender.integerValue : current.queuedMinutes,
            runningMinutes: sender.tag == 2 ? sender.integerValue : current.runningMinutes
        )
        updated.save()
        queuedPipelineThresholdLabel?.stringValue = "\(updated.queuedMinutes) min"
        runningPipelineThresholdLabel?.stringValue = "\(updated.runningMinutes) min"
    }

    private func makeGitHubConnectionCard() -> NSView {
        let panel = vertical([], spacing: 10)
        panel.addArrangedSubview(horizontal([
            label("GitHub", size: 17, weight: .semibold, color: .labelColor), NSView(),
            label("READ ONLY", size: 9, weight: .bold, color: .systemGreen)
        ], spacing: 10))
        addText("Loads open pull requests requested for you or a team you belong to, plus latest comment author/time metadata on up to 10 of your own open PRs. GitHub's comment responses include text; Work Hub discards those response bytes after extracting metadata and never displays or stores comment text. No review writes.", to: panel, size: 12, color: .secondaryLabelColor)
        let checksToggle = NSButton(checkboxWithTitle: "Include GitHub check runs for my open PRs (requires Checks: read)", target: self, action: #selector(updateGitHubChecksPreference(_:)))
        checksToggle.state = GitHubConnection.checksEnabled ? .on : .off
        checksToggle.isEnabled = !NetworkAccessPolicy.isOfflineOnly
        checksToggle.setAccessibilityLabel("Include GitHub Actions check runs for authored pull requests; requires the Checks read permission")
        panel.addArrangedSubview(checksToggle)
        let checksStatus = bodyLabel(
            GitHubConnection.checksEnabled
                ? "Enabled. The next GitHub refresh reads the PR head SHA and up to 100 check runs for up to 10 authored PRs. Work Hub parses only status and timing fields; it discards the response without displaying or retaining check output."
                : "Off by default. Enable only if your fine-grained token has Checks: read. The review and comment features continue to use Pull requests: read.",
            size: 10, color: GitHubConnection.checksEnabled ? .systemOrange : .secondaryLabelColor, lines: 3
        )
        githubChecksStatus = checksStatus
        panel.addArrangedSubview(checksStatus)
        fillWidth(checksStatus, to: panel)
        githubConnectionStatus = bodyLabel("", size: 11, color: .secondaryLabelColor, lines: 4)
        panel.addArrangedSubview(githubConnectionStatus!)
        fillWidth(githubConnectionStatus!, to: panel)
        if GitHubConnection.isConnected {
            updateGitHubConnectionRefreshDisclosure()
            panel.addArrangedSubview(button("Disconnect GitHub", action: #selector(disconnectGitHub)))
        } else {
            githubTokenField = NSSecureTextField()
            githubTokenField?.placeholderString = "Fine-grained token: Pull requests: read; Checks: read optional"
            githubTokenField?.isEnabled = !NetworkAccessPolicy.isOfflineOnly
            panel.addArrangedSubview(label("Fine-grained personal access token", size: 11, weight: .semibold, color: .secondaryLabelColor))
            if let githubTokenField { panel.addArrangedSubview(githubTokenField); fillWidth(githubTokenField, to: panel) }
            let connect = button("Connect GitHub", action: #selector(connectGitHub))
            connect.isEnabled = !NetworkAccessPolicy.isOfflineOnly
            connect.toolTip = NetworkAccessPolicy.isOfflineOnly ? "Turn off offline mode before connecting GitHub." : nil
            panel.addArrangedSubview(connect)
            githubConnectionStatus?.stringValue = NetworkAccessPolicy.isOfflineOnly
                ? "Offline mode is on. GitHub connection and token verification are paused."
                : "Token is stored in macOS Keychain. Search covers open review requests for you or teams you belong to on github.com; repository access still applies."
            githubConnectionStatus?.textColor = NetworkAccessPolicy.isOfflineOnly ? .systemOrange : .secondaryLabelColor
        }
        stylePanel(panel)
        fillArrangedViewsToWidth(of: panel)
        return panel
    }

    @objc private func updateGitHubChecksPreference(_ sender: NSButton) {
        let enabled = sender.state == .on
        GitHubConnection.setChecksEnabled(enabled)
        githubChecksStatus?.stringValue = enabled
            ? "Enabled. The next GitHub refresh reads the PR head SHA and up to 100 check runs for up to 10 authored PRs. Work Hub parses only status and timing fields; it discards the response without displaying or retaining check output."
            : "Off. GitHub refreshes will not request check-run data. Review and comment features continue to use Pull requests: read."
        githubChecksStatus?.textColor = enabled ? .systemOrange : .secondaryLabelColor
    }

    private func updateConnectionRefreshDisclosureLabels() {
        if GitLabConnection.account != nil {
            let disclosure = connectedReadOnlySourceDisclosure(
                sourceName: "GitLab",
                dataDescription: "review and authored-MR metadata",
                lastSuccess: GitLabConnection.lastReviewQueueSuccess
            )
            integrationStatus?.stringValue = disclosure.text
            integrationStatus?.textColor = disclosure.color
        }
        if GitHubConnection.isConnected {
            updateGitHubConnectionRefreshDisclosure()
        }
        if GmailConnector.isConnected {
            let disclosure = connectedReadOnlySourceDisclosure(
                sourceName: "Gmail",
                dataDescription: "important unread metadata",
                lastSuccess: GmailConnector.lastSuccess
            )
            gmailRefreshDisclosureStatus?.stringValue = disclosure.text
            gmailRefreshDisclosureStatus?.textColor = disclosure.color
        }
        if SlackConnector.identity != nil {
            let disclosure = connectedReadOnlySourceDisclosure(
                sourceName: "Slack membership",
                dataDescription: "selected on-call group membership",
                lastSuccess: SlackConnector.lastMembershipSuccess
            )
            slackMembershipRefreshDisclosureStatus?.stringValue = disclosure.text
            slackMembershipRefreshDisclosureStatus?.textColor = disclosure.color
        }
        if RootlyConnector.identity != nil {
            let disclosure = connectedReadOnlySourceDisclosure(
                sourceName: "Rootly",
                dataDescription: "selected schedule and shifts",
                lastSuccess: RootlyConnector.lastShiftSuccess
            )
            rootlyRefreshDisclosureStatus?.stringValue = disclosure.text
            rootlyRefreshDisclosureStatus?.textColor = disclosure.color
        }
        if SlackConnector.identity != nil, !SlackConnector.selectedChannelIDs.isEmpty {
            let disclosure = connectedReadOnlySourceDisclosure(
                sourceName: "Slack mentions",
                dataDescription: "selected public-channel mentions and security signals",
                lastSuccess: SlackConnector.lastMentionSuccess
            )
            slackMentionsRefreshDisclosureStatus?.stringValue = disclosure.text
            slackMentionsRefreshDisclosureStatus?.textColor = disclosure.color
        }
    }

    private func updateGitHubConnectionRefreshDisclosure() {
        let disclosure = connectedReadOnlySourceDisclosure(
            sourceName: "GitHub",
            dataDescription: "review requests and authored-PR activity",
            lastSuccess: GitHubConnection.lastSuccess
        )
        githubConnectionStatus?.stringValue = disclosure.text
        githubConnectionStatus?.textColor = disclosure.color
    }

    private func connectedReadOnlySourceDisclosure(
        sourceName: String,
        dataDescription: String,
        lastSuccess: Date?
    ) -> (text: String, color: NSColor) {
        let record = (try? SourceSyncLedger.applicationStore().load())?.first { $0.source == sourceName }
        let state = ReadOnlySourceRefreshDisclosure.connectedState(
            sourceName: sourceName,
            dataDescription: dataDescription,
            lastSuccess: lastSuccess,
            latestRecord: record,
            offlineOnly: NetworkAccessPolicy.isOfflineOnly,
            automaticRefreshEnabled: overviewAutoRefreshEnabled,
            intervalMinutes: OverviewAutoRefreshPreferences.load().intervalMinutes,
            now: .now,
            backgroundEnabled: UserDefaults.standard.bool(forKey: "sourceRefreshInBackground")
        )
        return (state.text, state.requiresAttention ? .systemOrange : .systemGreen)
    }

    private func makeGoogleAccountConnectionCard() -> NSView {
        let card = vertical([], spacing: 10)
        card.addArrangedSubview(horizontal([
            label("Google · Gmail & Calendar", size: 17, weight: .semibold, color: .labelColor), NSView(),
            label("READ ONLY", size: 9, weight: .bold, color: .systemGreen)
        ], spacing: 10))
        card.addArrangedSubview(bodyLabel("One Google account, one sign-in. Read important unread Gmail headers and primary-calendar event titles, times, and meeting links. Gmail bodies, Calendar descriptions and attendees are excluded. Email Q&A has its own optional consent below.", size: 12, color: .secondaryLabelColor, lines: 5))
        if GoogleAccountConnector.isConnected {
            card.addArrangedSubview(button("Disconnect Google", action: #selector(disconnectGoogleAccount)))
        } else {
            if GmailConnector.isConnected || GoogleCalendarConnector.isConnected {
                card.addArrangedSubview(bodyLabel("Connecting here replaces your older separate Google connections and clears optional email Q&A access. Review the new Google consent before continuing.", size: 11, color: .systemOrange, lines: 3))
            }
            let field = NSTextField(string: GmailConnector.clientID ?? GoogleCalendarConnector.clientID ?? "")
            field.placeholderString = "Google OAuth Desktop client ID"
            field.setAccessibilityLabel("Google Desktop OAuth client ID for Gmail and Calendar")
            field.identifier = NSUserInterfaceItemIdentifier("googleAccountOAuthClientID")
            field.isEnabled = !googleAccountConnecting && !NetworkAccessPolicy.isOfflineOnly
            googleAccountClientIDField = field
            card.addArrangedSubview(label("Desktop client ID", size: 11, weight: .semibold, color: .secondaryLabelColor))
            card.addArrangedSubview(field)
            let secret = NSSecureTextField()
            secret.placeholderString = "Google Desktop client secret"
            secret.setAccessibilityLabel("Google Desktop client secret stored only in Keychain")
            secret.isEnabled = !googleAccountConnecting && !NetworkAccessPolicy.isOfflineOnly
            googleAccountSecretField = secret
            card.addArrangedSubview(label("Desktop client secret", size: 11, weight: .semibold, color: .secondaryLabelColor))
            card.addArrangedSubview(secret)
            card.addArrangedSubview(bodyLabel("Enable Gmail API and Google Calendar API in one Cloud project, configure its consent screen, and create one Desktop app OAuth client. Enter its client ID and paste its client secret into the masked field. No API key or credential-file download is needed.", size: 11, color: .secondaryLabelColor, lines: 4))
            let connect = button(googleAccountConnecting ? "Waiting for Google…" : "Connect Google…", action: #selector(connectGoogleAccount))
            googleAccountConnectButton = connect
            connect.isEnabled = !googleAccountConnecting && !NetworkAccessPolicy.isOfflineOnly
            card.addArrangedSubview(connect)
            card.addArrangedSubview(bodyLabel("Google consent requests gmail.metadata and calendar.events.readonly together. Sign-in uses a temporary 127.0.0.1 callback with PKCE. The client secret and shared refresh token stay only in this Mac’s Keychain after sign-in.", size: 10, color: .secondaryLabelColor, lines: 4))
        }
        let status = bodyLabel(GoogleAccountConnector.lastError ?? (NetworkAccessPolicy.isOfflineOnly
            ? "Offline mode · Google sign-in and refresh paused."
            : (GoogleAccountConnector.isConnected ? "Google connected · Gmail metadata and primary Calendar. Refresh Overview to load current data." : "Not connected · one Google sign-in connects both services.")), size: 11, color: GoogleAccountConnector.lastError == nil ? .secondaryLabelColor : .systemOrange, lines: 4)
        googleAccountStatus = status
        card.addArrangedSubview(status)
        if GmailConnector.isConnected { card.addArrangedSubview(makeGmailConnectionCard()) }
        if GoogleCalendarConnector.isConnected { card.addArrangedSubview(makeGoogleCalendarConnectionCard()) }
        stylePanel(card)
        fillArrangedViewsToWidth(of: card)
        return card
    }

    @objc private func connectGoogleAccount() {
        guard !googleAccountConnecting, !NetworkAccessPolicy.isOfflineOnly,
              let clientID = googleAccountClientIDField?.stringValue,
              let clientSecret = googleAccountSecretField?.stringValue else { return }
        googleAccountConnecting = true
        googleAccountClientIDField?.isEnabled = false
        googleAccountSecretField?.isEnabled = false
        googleAccountConnectButton?.isEnabled = false
        googleAccountConnectButton?.title = "Waiting for Google…"
        googleAccountStatus?.stringValue = "Opening one Google sign-in for Gmail metadata and Calendar read access…"
        Task { @MainActor in
            do {
                try await GoogleAccountConnector.connect(clientID: clientID, clientSecret: clientSecret)
                self.googleAccountSecretField?.stringValue = ""
                self.resetGoogleAccountViewState()
                self.googleAccountConnecting = false
                self.configureMeetingAttentionTimer()
                self.configureOverviewAutoRefreshTimer()
                self.show(page: .connections, refreshOnEntry: false)
            } catch {
                self.googleAccountConnecting = false
                self.googleAccountClientIDField?.isEnabled = !NetworkAccessPolicy.isOfflineOnly
                self.googleAccountSecretField?.isEnabled = !NetworkAccessPolicy.isOfflineOnly
                self.googleAccountConnectButton?.isEnabled = !NetworkAccessPolicy.isOfflineOnly
                self.googleAccountConnectButton?.title = "Connect Google…"
                self.googleAccountStatus?.stringValue = error.localizedDescription
                self.googleAccountStatus?.textColor = .systemOrange
                self.fitPageToViewport()
            }
        }
    }

    @objc private func disconnectGoogleAccount() {
        do {
            try GoogleAccountConnector.disconnect()
            resetGoogleAccountViewState()
            configureMeetingAttentionTimer()
            configureOverviewAutoRefreshTimer()
            show(page: .connections, refreshOnEntry: false)
        } catch { presentTaskError(error) }
    }

    private func resetGoogleAccountViewState() {
        gmailConnectionGeneration &+= 1
        gmailAttentionItems.removeAll()
        hasLoadedGmailAttentionThisSession = false
        gmailAttentionIsPartial = false
        pendingGmailTasks.removeAll()
        isRefreshingGmailAttention = false
        priorityBriefingAttentionSources.remove("Gmail")
        refreshLocalAssistantSourceControlStates()
    }

    private func makeGmailConnectionCard() -> NSView {
        let card = vertical([], spacing: 10)
        gmailRefreshDisclosureStatus = nil
        card.addArrangedSubview(horizontal([
            label("Gmail", size: 17, weight: .semibold, color: .labelColor), NSView(),
            label(GmailConnector.hasAssistantContentAccess ? "READ ONLY" : "METADATA BY DEFAULT", size: 9, weight: .bold, color: .systemGreen)
        ], spacing: 10))
        card.addArrangedSubview(bodyLabel("Inbox attention uses sender, subject, and time only. Optional email Q&A uses separate Google read-only consent. In Assistant, Find emails explicitly searches recent Gmail queries and downloads bounded headers, including eligible sent/archived mail. Search headers have their own inclusion checkbox and never enter attention automatically. Choose one loaded/found email or explicitly choose its conversation for text. Conversation mode includes the chosen email plus bounded recent members, including sent mail; Drafts, Trash and Spam are excluded. Full selected MIME responses stay on this Mac; only bounded plain text and needed headers reach the exact local-model preview. No HTML rendering, attachment fetch, mail send or mark-read.", size: 12, color: .secondaryLabelColor, lines: 0))
        if GmailConnector.isConnected {
            let disclosure = connectedReadOnlySourceDisclosure(
                sourceName: "Gmail",
                dataDescription: "important unread metadata",
                lastSuccess: GmailConnector.lastSuccess
            )
            let refreshDisclosureLabel = bodyLabel(disclosure.text, size: 11, color: disclosure.color, lines: 4)
            gmailRefreshDisclosureStatus = refreshDisclosureLabel
            card.addArrangedSubview(refreshDisclosureLabel)
            if GmailConnector.hasAssistantContentAccess {
                card.addArrangedSubview(label("Email Q&A enabled · explicit search headers and chosen text stay temporary", size: 10, weight: .medium, color: .secondaryLabelColor))
                card.addArrangedSubview(button("Disable email Q&A access", action: #selector(disableGmailAssistantContent)))
            } else {
                let enable = button(gmailContentAuthorizationInProgress ? "Waiting for Google…" : "Enable local email Q&A…", action: #selector(enableGmailAssistantContent))
                enable.isEnabled = !gmailContentAuthorizationInProgress && !NetworkAccessPolicy.isOfflineOnly
                gmailAssistantContentButton = enable
                card.addArrangedSubview(enable)
            }
            if !GoogleAccountConnector.isConnected { card.addArrangedSubview(button("Disconnect Gmail", action: #selector(disconnectGmail))) }
        } else {
            let field = NSTextField(string: GmailConnector.clientID ?? "")
            field.placeholderString = "Google OAuth Desktop client ID"
            field.isEnabled = !NetworkAccessPolicy.isOfflineOnly
            field.identifier = NSUserInterfaceItemIdentifier("gmailOAuthClientID")
            gmailClientIDField = field
            card.addArrangedSubview(label("Desktop client ID", size: 11, weight: .semibold, color: .secondaryLabelColor))
            card.addArrangedSubview(field)
            let connect = button("Connect Gmail", action: #selector(connectGmail))
            gmailConnectButton = connect
            connect.isEnabled = !NetworkAccessPolicy.isOfflineOnly
            connect.toolTip = NetworkAccessPolicy.isOfflineOnly ? "Turn off offline mode before connecting Gmail." : nil
            card.addArrangedSubview(connect)
            card.addArrangedSubview(bodyLabel("Google sign-in opens in your browser and returns through a temporary 127.0.0.1 callback using PKCE. Credentials are stored separately in Keychain. Google classifies Gmail read scopes as restricted; public distribution may require Google verification.", size: 10, color: .secondaryLabelColor, lines: 4))
        }
        let status = bodyLabel(GmailConnector.isConnected
            ? (GmailConnector.lastSuccess.map { "Last successful refresh: \($0.formatted(date: .abbreviated, time: .shortened))." } ?? "No successful mailbox refresh on this Mac yet.")
            : (NetworkAccessPolicy.isOfflineOnly ? "Offline mode is on. Gmail sign-in and token requests are paused." : "Not connected. No Gmail requests are made until you complete Google sign-in."), size: 10, color: NetworkAccessPolicy.isOfflineOnly ? .systemOrange : .secondaryLabelColor, lines: 2)
        gmailConnectionStatus = status
        card.addArrangedSubview(status)
        stylePanel(card)
        fillArrangedViewsToWidth(of: card)
        return card
    }

    @objc private func enableGmailAssistantContent() {
        guard !gmailContentAuthorizationInProgress else { return }
        guard !NetworkAccessPolicy.isOfflineOnly, GmailConnector.isConnected, let clientID = GmailConnector.clientID else {
            gmailConnectionStatus?.stringValue = "Connect Gmail and turn off offline mode before enabling email Q&A."
            gmailConnectionStatus?.textColor = .systemOrange
            return
        }
        let alert = makeWorkHubAlert()
        alert.messageText = "Enable local email Q&A?"
        alert.informativeText = "Google will grant the separate gmail.readonly scope. In Assistant, Find emails sends a typed query to Gmail and downloads only metadata: up to two pages of 25 IDs, 20 headers/8 KB and 45 seconds in a chosen 1/7/30-day window. Gmail can match message content, but Find does not download it. Draft/Trash/Spam and out-of-window metadata are excluded. Search inclusion starts off and results expire after 15 minutes. You can separately choose one loaded/found email or its conversation for text. Conversation mode can include sent mail: chosen email plus up to nine recent eligible members, excluding Drafts, Trash and Spam. Selected full MIME responses are processed on this Mac; bounded plain text stays in memory and appears in the exact prompt preview for Apple’s on-device model or local Ollama. No HTML rendering, attachment fetch, mail send, mark-read or other provider write. This restricted scope may require Google verification for public distribution."
        alert.addButton(withTitle: "Continue to Google")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        gmailContentAuthorizationInProgress = true
        gmailAssistantContentButton?.isEnabled = false
        gmailAssistantContentButton?.title = "Waiting for Google…"
        gmailConnectionStatus?.stringValue = "Opening Google consent for the separate read-only email Q&A scope…"
        Task { @MainActor in
            do {
                try await GmailConnector.connectAssistantContent(clientID: clientID)
                self.gmailConnectionGeneration &+= 1
                self.gmailContentAuthorizationInProgress = false
                self.gmailConnectionStatus?.stringValue = "Email Q&A enabled. Explicitly find recent headers or choose message/conversation text; nothing is archived automatically."
                self.gmailConnectionStatus?.textColor = .systemGreen
                self.show(page: .connections)
            } catch {
                self.gmailContentAuthorizationInProgress = false
                self.gmailAssistantContentButton?.isEnabled = !NetworkAccessPolicy.isOfflineOnly
                self.gmailAssistantContentButton?.title = "Enable local email Q&A…"
                self.gmailConnectionStatus?.stringValue = error.localizedDescription
                self.gmailConnectionStatus?.textColor = .systemOrange
            }
        }
    }

    @objc private func disableGmailAssistantContent() {
        do {
            try GmailConnector.disableAssistantContent()
            gmailConnectionGeneration &+= 1
            gmailConnectionStatus?.stringValue = "Local email Q&A access removed from this Mac’s Keychain. Google consent may remain until revoked in your Google account settings."
            gmailConnectionStatus?.textColor = .secondaryLabelColor
            show(page: .connections)
        } catch {
            gmailConnectionStatus?.stringValue = error.localizedDescription
            gmailConnectionStatus?.textColor = .systemRed
        }
    }

    @objc private func connectGmail() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            gmailConnectionStatus?.stringValue = "Offline mode is on. Gmail sign-in is paused."
            gmailConnectionStatus?.textColor = .systemOrange
            return
        }
        guard let clientID = gmailClientIDField?.stringValue else { return }
        gmailConnectButton?.isEnabled = false
        gmailConnectButton?.title = "Waiting for Google…"
        gmailConnectionStatus?.stringValue = "Opening Google sign-in… Work Hub requests only the Gmail metadata scope."
        gmailConnectionStatus?.textColor = .secondaryLabelColor
        Task { @MainActor in
            do {
                try await GmailConnector.connect(clientID: clientID)
                self.gmailConnectionGeneration &+= 1
                self.gmailConnectionStatus?.stringValue = "Gmail connected. Loading important unread metadata…"
                self.gmailConnectionStatus?.textColor = .systemGreen
                self.gmailConnectButton?.isEnabled = true
                self.gmailAttentionItems.removeAll()
                self.hasLoadedGmailAttentionThisSession = false
                self.gmailAttentionIsPartial = false
                self.pendingGmailTasks.removeAll()
                self.isRefreshingGmailAttention = false
                self.priorityBriefingAttentionSources.remove("Gmail")
                self.updateSourceSummary()
                self.show(page: .overview)
                self.refreshOverviewSources()
            } catch {
                self.gmailConnectionStatus?.stringValue = error.localizedDescription
                self.gmailConnectionStatus?.textColor = .systemOrange
                self.gmailConnectButton?.isEnabled = true
                self.gmailConnectButton?.title = "Connect Gmail"
            }
        }
    }

    @objc private func disconnectGmail() {
        do {
            try GmailConnector.disconnect()
            gmailConnectionGeneration &+= 1
            gmailAttentionItems.removeAll()
            hasLoadedGmailAttentionThisSession = false
            gmailAttentionIsPartial = false
            pendingGmailTasks.removeAll()
            isRefreshingGmailAttention = false
            priorityBriefingAttentionSources.remove("Gmail")
            renderPriorityBriefing()
            updateGmailRefreshButton()
            show(page: .connections)
        } catch {
            gmailConnectionStatus?.stringValue = error.localizedDescription
            gmailConnectionStatus?.textColor = .systemRed
        }
    }

    private func makeGoogleCalendarConnectionCard() -> NSView {
        let card = vertical([], spacing: 10)
        card.addArrangedSubview(horizontal([
            label("Google Calendar", size: 17, weight: .semibold, color: .labelColor), NSView(),
            label("READ ONLY", size: 9, weight: .bold, color: .systemGreen)
        ], spacing: 10))
        card.addArrangedSubview(bodyLabel("Connect your primary Google calendar directly. No macOS Calendar account or Calendar permission is needed. Reads event titles, times, and video meeting links for the next 24 hours, including in-progress meetings; other calendars, descriptions, and attendees are excluded.", size: 12, color: .secondaryLabelColor, lines: 4))
        if GoogleCalendarConnector.isConnected {
            card.addArrangedSubview(bodyLabel("Google Calendar takes priority over the macOS reader to avoid duplicates. Use Disconnect Google to switch accounts.", size: 11, color: .secondaryLabelColor, lines: 3))
            card.addArrangedSubview(button("Refresh meetings", action: #selector(refreshCalendarMeetings)))
            if !GoogleAccountConnector.isConnected { card.addArrangedSubview(button("Disconnect Google Calendar", action: #selector(disconnectGoogleCalendar))) }
        } else {
            let field = NSTextField(string: "")
            field.placeholderString = "Google OAuth Desktop client ID"
            field.setAccessibilityLabel("Google Calendar Desktop OAuth client ID")
            field.isEnabled = !NetworkAccessPolicy.isOfflineOnly && !googleCalendarConnecting
            googleCalendarClientIDField = field
            card.addArrangedSubview(label("Desktop OAuth client ID", size: 11, weight: .semibold, color: .secondaryLabelColor))
            card.addArrangedSubview(field)
            card.addArrangedSubview(bodyLabel("1. Enable Google Calendar API in your Google Cloud project. 2. Configure the OAuth consent audience; add your account as a test user if required. 3. Create an OAuth client of type Desktop app. 4. Paste its client ID here, then sign in. This is an OAuth client ID, not an API key. Gmail and Calendar require separate consent, even if you explicitly paste the same client ID into both forms.", size: 11, color: .secondaryLabelColor, lines: 5))
            let connect = button(googleCalendarConnecting ? "Waiting for Google…" : "Connect Google Calendar…", action: #selector(connectGoogleCalendar))
            connect.isEnabled = !googleCalendarConnecting && !NetworkAccessPolicy.isOfflineOnly
            card.addArrangedSubview(connect)
        }
        let help = button("Google Calendar setup documentation", action: #selector(openSetupGuideLink(_:)))
        help.toolTip = "https://developers.google.com/workspace/calendar/api/quickstart/python#authorize_credentials_for_a_desktop_application"
        card.addArrangedSubview(help)
        let status = bodyLabel(NetworkAccessPolicy.isOfflineOnly ? "Offline mode · Google sign-in and refresh paused." : (GoogleCalendarConnector.isConnected ? MeetingCalendar.status : "Not connected · requests only calendar.events.readonly. Your browser handles sign-in; the separate refresh token stays in Keychain."), size: 11, color: .secondaryLabelColor, lines: 4)
        googleCalendarStatus = status
        card.addArrangedSubview(status)
        stylePanel(card)
        fillArrangedViewsToWidth(of: card)
        return card
    }

    @objc private func connectGoogleCalendar() {
        guard !googleCalendarConnecting, !NetworkAccessPolicy.isOfflineOnly,
              let clientID = googleCalendarClientIDField?.stringValue else { return }
        googleCalendarConnecting = true
        selectedConnectionsTab = 0
        hasChosenConnectionsTab = true
        show(page: .connections, refreshOnEntry: false)
        Task {
            do {
                try await GoogleCalendarConnector.connect(clientID: clientID)
                _ = try? await GoogleCalendarConnector.refresh()
                self.googleCalendarConnecting = false
                self.configureMeetingAttentionTimer()
                self.configureOverviewAutoRefreshTimer()
                self.show(page: .connections, refreshOnEntry: false)
            } catch {
                self.googleCalendarConnecting = false
                self.show(page: .connections, refreshOnEntry: false)
                self.googleCalendarStatus?.stringValue = error.localizedDescription
                self.googleCalendarStatus?.textColor = .systemOrange
            }
        }
    }

    @objc private func disconnectGoogleCalendar() {
        do {
            try GoogleCalendarConnector.disconnect()
            configureMeetingAttentionTimer()
            refreshLocalAssistantSourceControlStates()
            show(page: .connections, refreshOnEntry: false)
        } catch { presentTaskError(error) }
    }

    private func makeCalendarConnectionCard() -> NSView {
        let card = vertical([], spacing: 10)
        card.addArrangedSubview(horizontal([
            label("macOS Calendar (optional fallback)", size: 17, weight: .semibold, color: .labelColor), NSView(),
            label(CalendarConnector.isEnabled && CalendarConnector.hasFullAccess ? "READ ONLY IN WORK HUB" : "OPTIONAL", size: 9, weight: .bold, color: .systemGreen)
        ], spacing: 10))
        card.addArrangedSubview(bodyLabel("Optional when Google Calendar is disconnected. Google Calendar takes priority to avoid duplicate meetings. This local reader uses upcoming event titles, times, and meeting URLs. macOS requires full Calendar permission, which technically permits apps to write events; Work Hub uses EventKit only to read and open meeting links. It never creates or changes Calendar events.", size: 12, color: .secondaryLabelColor, lines: 4))

        let status: String
        if WorkHubRuntimeMode.isSourceRun {
            status = WorkHubRuntimeMode.unavailableMacOSServicesMessage
        } else if CalendarConnector.hasFullAccess {
            status = CalendarConnector.isEnabled ? "Calendar access is enabled. Data is read when Overview opens or you refresh." : "macOS permission exists, but Work Hub has paused Calendar reads."
        } else {
            switch CalendarConnector.authorizationStatus {
            case .denied: status = "Calendar access was denied. Change Work Hub access in System Settings → Privacy & Security → Calendars."
            case .restricted: status = "Calendar access is restricted by macOS or device management."
            case .writeOnly: status = "macOS granted write-only access; Work Hub needs full event access to read schedules."
            default: status = "Not connected. Work Hub will ask macOS for Calendar permission only when you choose Connect."
            }
        }
        let statusLabel = bodyLabel(status, size: 11, color: .secondaryLabelColor, lines: 3)
        calendarConnectionStatus = statusLabel
        card.addArrangedSubview(statusLabel)
        let attentionPreferences = MeetingAttentionPreferences.load()
        let overlay = NSButton(checkboxWithTitle: "Show a Work Hub overlay when a meeting is late", target: self, action: #selector(updateMeetingOverlayPreference(_:)))
        overlay.state = MeetingOverlayPreferences.isEnabled() ? .on : .off
        overlay.isEnabled = MeetingCalendar.isConnected
        overlay.setAccessibilityLabel("Enable a local meeting overlay after the selected lateness threshold")
        card.addArrangedSubview(overlay)
        card.addArrangedSubview(bodyLabel("Meeting overlays use your active meeting source. Google Calendar needs no macOS Calendar permission. Stale, failed, or partial Google snapshots never trigger a late prompt.", size: 10, color: .tertiaryLabelColor, lines: 2))
        let lateThreshold = meetingMinutePicker(
            title: "Prompt after",
            values: [1, 3, 5, 10, 15, 30],
            selected: attentionPreferences.lateAfterMinutes,
            identifier: MeetingAttentionPreferences.lateAfterMinutesKey
        )
        let snoozeDuration = meetingMinutePicker(
            title: "Snooze for",
            values: [1, 5, 10, 15, 30],
            selected: attentionPreferences.snoozeMinutes,
            identifier: MeetingAttentionPreferences.snoozeMinutesKey
        )
        card.addArrangedSubview(lateThreshold)
        card.addArrangedSubview(snoozeDuration)
        let quietHours = NSButton(checkboxWithTitle: "Pause meeting overlays during quiet hours", target: self, action: #selector(updateMeetingQuietHoursPreference(_:)))
        quietHours.state = attentionPreferences.quietHoursEnabled ? .on : .off
        quietHours.setAccessibilityLabel("Pause late-meeting overlays during local quiet hours")
        card.addArrangedSubview(quietHours)
        card.addArrangedSubview(meetingTimePicker(title: "Quiet hours start", selected: attentionPreferences.quietHoursStartMinute, identifier: MeetingAttentionPreferences.quietHoursStartMinuteKey))
        card.addArrangedSubview(meetingTimePicker(title: "Quiet hours end", selected: attentionPreferences.quietHoursEndMinute, identifier: MeetingAttentionPreferences.quietHoursEndMinuteKey))
        card.addArrangedSubview(bodyLabel("Timing and quiet-hour preferences stay on this Mac. Meeting actions never update Calendar attendance.", size: 10, color: .tertiaryLabelColor, lines: 2))
        card.addArrangedSubview(horizontal([
            button("Preview meeting overlay", action: #selector(previewLateMeetingOverlay)),
            NSView()
        ], spacing: 8))
        if WorkHubRuntimeMode.isSourceRun {
            card.addArrangedSubview(bodyLabel("Calendar permission and late-meeting overlays need a stable signed app identity. This reduced source run keeps Calendar reads off.", size: 10, color: .systemOrange, lines: 3))
        } else if CalendarConnector.isEnabled && CalendarConnector.hasFullAccess {
            card.addArrangedSubview(button("Pause Calendar reads", action: #selector(pauseCalendarReads)))
        } else {
            let connectButton = button(CalendarConnector.hasFullAccess ? "Enable Calendar reads" : "Connect Calendar", action: #selector(connectCalendar))
            connectButton.isEnabled = !isRequestingCalendarConnection && !WorkHubRuntimeMode.isSourceRun
            calendarConnectionButton = connectButton
            card.addArrangedSubview(horizontal([
                connectButton,
                button("Open System Settings", action: #selector(openCalendarPrivacySettings)),
                NSView()
            ], spacing: 8))
            card.addArrangedSubview(bodyLabel("Calendar access follows this bundle identifier and signing certificate. Rebuild with this launcher to reuse the same identity; a differently signed or renamed copy may need a separate macOS permission grant.", size: 10, color: .tertiaryLabelColor, lines: 3))
        }
        stylePanel(card)
        fillArrangedViewsToWidth(of: card)
        return card
    }

    private func meetingMinutePicker(title: String, values: [Int], selected: Int, identifier: String) -> NSView {
        let picker = NSPopUpButton(frame: .zero, pullsDown: false)
        picker.identifier = NSUserInterfaceItemIdentifier(identifier)
        picker.target = self
        picker.action = #selector(updateMeetingAttentionTiming(_:))
        for value in values {
            picker.addItem(withTitle: meetingDurationLabel(value))
            picker.lastItem?.representedObject = value
        }
        if let index = values.firstIndex(of: selected) { picker.selectItem(at: index) }
        picker.setAccessibilityLabel(title)
        return horizontal([label(title, size: 11, weight: .medium, color: .secondaryLabelColor), NSView(), picker], spacing: 10)
    }

    private func meetingTimePicker(title: String, selected: Int, identifier: String) -> NSView {
        let picker = NSPopUpButton(frame: .zero, pullsDown: false)
        picker.identifier = NSUserInterfaceItemIdentifier(identifier)
        picker.target = self
        picker.action = #selector(updateMeetingAttentionTiming(_:))
        for minute in stride(from: 0, to: 1440, by: 30) {
            let title = String(format: "%02d:%02d", minute / 60, minute % 60)
            picker.addItem(withTitle: title)
            picker.lastItem?.representedObject = minute
        }
        let snappedMinute = (min(max(selected, 0), 1439) / 30) * 30
        picker.selectItem(withTitle: String(format: "%02d:%02d", snappedMinute / 60, snappedMinute % 60))
        picker.setAccessibilityLabel(title)
        return horizontal([label(title, size: 11, weight: .medium, color: .secondaryLabelColor), NSView(), picker], spacing: 10)
    }

    private func meetingDurationLabel(_ minutes: Int) -> String {
        "\(minutes) \(minutes == 1 ? "minute" : "minutes")"
    }

    @objc private func updateMeetingAttentionTiming(_ sender: NSPopUpButton) {
        guard let key = sender.identifier?.rawValue,
              let value = sender.selectedItem?.representedObject as? Int else { return }
        let current = MeetingAttentionPreferences.load()
        let updated: MeetingAttentionPreferences
        if key == MeetingAttentionPreferences.lateAfterMinutesKey {
            updated = MeetingAttentionPreferences(lateAfterMinutes: value, snoozeMinutes: current.snoozeMinutes, quietHoursEnabled: current.quietHoursEnabled, quietHoursStartMinute: current.quietHoursStartMinute, quietHoursEndMinute: current.quietHoursEndMinute)
        } else if key == MeetingAttentionPreferences.snoozeMinutesKey {
            updated = MeetingAttentionPreferences(lateAfterMinutes: current.lateAfterMinutes, snoozeMinutes: value, quietHoursEnabled: current.quietHoursEnabled, quietHoursStartMinute: current.quietHoursStartMinute, quietHoursEndMinute: current.quietHoursEndMinute)
        } else if key == MeetingAttentionPreferences.quietHoursStartMinuteKey {
            updated = MeetingAttentionPreferences(lateAfterMinutes: current.lateAfterMinutes, snoozeMinutes: current.snoozeMinutes, quietHoursEnabled: current.quietHoursEnabled, quietHoursStartMinute: value, quietHoursEndMinute: current.quietHoursEndMinute)
        } else if key == MeetingAttentionPreferences.quietHoursEndMinuteKey {
            updated = MeetingAttentionPreferences(lateAfterMinutes: current.lateAfterMinutes, snoozeMinutes: current.snoozeMinutes, quietHoursEnabled: current.quietHoursEnabled, quietHoursStartMinute: current.quietHoursStartMinute, quietHoursEndMinute: value)
        } else {
            return
        }
        updated.save()
        configureMeetingAttentionTimer()
    }

    @objc private func connectCalendar() {
        guard !WorkHubRuntimeMode.isSourceRun else {
            calendarConnectionStatus?.stringValue = WorkHubRuntimeMode.unavailableMacOSServicesMessage
            calendarConnectionStatus?.textColor = .systemOrange
            return
        }
        guard !isRequestingCalendarConnection else { return }
        isRequestingCalendarConnection = true
        calendarConnectionButton?.isEnabled = false
        calendarConnectionStatus?.stringValue = CalendarConnector.hasFullAccess
            ? "Enabling Calendar reads with the existing macOS grant…"
            : "Requesting Calendar permission from macOS…"
        Task {
            let result = await CalendarConnector.connect()
            await MainActor.run {
                self.isRequestingCalendarConnection = false
                self.calendarConnectionButton?.isEnabled = true
                switch result {
                case .connected:
                    self.calendarConnectionStatus?.stringValue = "Calendar connected. Work Hub reads event metadata only."
                    self.calendarConnectionStatus?.textColor = .systemGreen
                case .unavailable(let detail):
                    self.calendarConnectionStatus?.stringValue = "Calendar did not connect. \(detail) If Full Access is already enabled, this app build may not match the saved macOS permission. Restart Work Hub after signing it consistently."
                    self.calendarConnectionStatus?.textColor = .systemOrange
                }
                self.updateSourceSummary()
                if result == .connected {
                    self.show(page: .onCall)
                    self.configureMeetingAttentionTimer()
                    self.show(page: .overview)
                }
            }
        }
    }

    @objc private func pauseCalendarReads() {
        CalendarConnector.stopReading()
        configureMeetingAttentionTimer()
        show(page: .connections)
    }

    @objc private func openCalendarPrivacySettings() {
        let settingsURL = URL(fileURLWithPath: "/System/Applications/System Settings.app")
        guard FileManager.default.fileExists(atPath: settingsURL.path) else {
            calendarConnectionStatus?.stringValue = "System Settings could not be opened. Go to System Settings → Privacy & Security → Calendars."
            calendarConnectionStatus?.textColor = .systemOrange
            return
        }
        isReturningFromCalendarPrivacySettings = true
        guard NSWorkspace.shared.open(settingsURL) else {
            isReturningFromCalendarPrivacySettings = false
            calendarConnectionStatus?.stringValue = "System Settings could not be opened. Go to System Settings → Privacy & Security → Calendars."
            calendarConnectionStatus?.textColor = .systemOrange
            return
        }
    }

    @objc private func applicationDidBecomeActiveAfterCalendarSettings(_ notification: Notification) {
        if currentPage == .connections || nativeWorkflow.legacySettingsPresented { refreshLaunchAtLoginStatus() }
        guard isReturningFromCalendarPrivacySettings else { return }
        isReturningFromCalendarPrivacySettings = false
        // The user explicitly opened Calendar privacy settings. Reuse a grant
        // they made there without issuing another permission request or
        // enabling Calendar reads when access remains unavailable.
        guard CalendarConnector.hasFullAccess else { return }
        connectCalendar()
    }

    @objc private func updateMeetingOverlayPreference(_ sender: NSButton) {
        MeetingOverlayPreferences.save(sender.state == .on)
        configureMeetingAttentionTimer()
    }

    @objc private func updateMeetingQuietHoursPreference(_ sender: NSButton) {
        let current = MeetingAttentionPreferences.load()
        MeetingAttentionPreferences(
            lateAfterMinutes: current.lateAfterMinutes,
            snoozeMinutes: current.snoozeMinutes,
            quietHoursEnabled: sender.state == .on,
            quietHoursStartMinute: current.quietHoursStartMinute,
            quietHoursEndMinute: current.quietHoursEndMinute
        ).save()
        configureMeetingAttentionTimer()
    }

    private func configureMeetingAttentionTimer() {
        meetingAttentionTimer?.invalidate()
        meetingAttentionTimer = nil
        guard !ProcessInfo.processInfo.arguments.contains("--ui-qa"), MeetingCalendar.isConnected,
              MeetingOverlayPreferences.isEnabled() else { return }
        meetingAttentionTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkForLateMeetings() }
        }
        checkForLateMeetings()
    }

    private func observeMacSessionActivation() {
        guard !observesMacSessionActivation else { return }
        observesMacSessionActivation = true
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(macSessionBecameActive(_:)),
            name: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil
        )
    }

    @objc private func macSessionBecameActive(_ notification: Notification) {
        // Bring the visible work briefing current after wake or unlock. The
        // existing policy still enforces the user's auto-refresh preference,
        // offline mode, window visibility, and connected-source requirement.
        refreshOverviewIfVisible()
        // The normal meeting check verifies Calendar permission and the user’s
        // overlay preference before reading events or presenting anything.
        checkForLateMeetings()
        checkForDailyWorkdayPrompt()
    }

    private func checkForLateMeetings(now: Date = .now) {
        guard MeetingCalendar.isConnected, MeetingCalendar.permitsAttention,
              MeetingOverlayPreferences.isEnabled(),
              !isShowingLateMeetingPrompt else { return }
        try? meetingActionStore.prune(olderThan: now.addingTimeInterval(-30 * 24 * 60 * 60))
        let meetings = MeetingCalendar.upcomingEvents(from: MeetingEventQueryWindow.start(now: now), through: now.addingTimeInterval(12 * 60 * 60))
        let preferences = MeetingAttentionPreferences.load()
        for meeting in meetings {
            let action: MeetingActionRecord?
            do {
                action = try meetingActionStore.action(for: meeting.id, now: now)
                hasPresentedMeetingActionStoreError = false
            } catch {
                // An unreadable local action store is unknown state, not proof
                // that the user has not already dismissed or skipped this event.
                if !hasPresentedMeetingActionStoreError {
                    hasPresentedMeetingActionStoreError = true
                    presentTaskError(error)
                }
                return
            }
            guard MeetingAttentionRules.needsLatePrompt(
                meeting,
                now: now,
                action: action,
                lateAfterMinutes: preferences.lateAfterMinutes,
                quietHoursEnabled: preferences.quietHoursEnabled,
                quietHoursStartMinute: preferences.quietHoursStartMinute,
                quietHoursEndMinute: preferences.quietHoursEndMinute
            ) else { continue }
            presentLateMeetingOverlay(for: meeting, now: now)
            break
        }
    }

    @objc private func previewLateMeetingOverlay() {
        let now = Date.now
        let meeting = MeetingSummary(
            id: "preview-only",
            title: "Work Hub meeting alert preview",
            startsAt: now.addingTimeInterval(-5 * 60),
            endsAt: now.addingTimeInterval(25 * 60),
            // This reserved invalid domain exercises the Join-button layout
            // without creating a real destination. Preview mode never opens it.
            joinURL: URL(string: "https://meeting-preview.invalid")
        )
        presentLateMeetingOverlay(for: meeting, now: now, isPreview: true)
    }

    private func openCalendarMeeting(_ meeting: MeetingSummary) {
        let model = nativeWorkflow
        guard model.joiningMeetingID == nil, (model.calendarMeetings+model.meetings).contains(meeting), let url = meeting.joinURL, url.scheme?.lowercased() == "https", url.host != nil, url.user == nil, url.password == nil else { model.meetingActionError = "The current meeting has no supported HTTPS join link. Refresh or open the invitation yourself."; return }
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else { model.meetingActionError = "Chrome is unavailable. Install/open Chrome or use the invitation's join link yourself."; return }
        let expectedGoogleGeneration = GoogleAccountConnector.generation
        model.joiningMeetingID = MeetingAgenda.key(meeting)
        NSWorkspace.shared.open([url], withApplicationAt: chrome, configuration: NSWorkspace.OpenConfiguration()) { [weak self] application, error in
            Task { @MainActor in
                guard let self else { return }
                self.nativeWorkflow.joiningMeetingID = nil
                guard error == nil, application != nil else { self.nativeWorkflow.meetingActionError = "Chrome could not open the join link. No joined choice was saved."; return }
                guard expectedGoogleGeneration == GoogleAccountConnector.generation, (self.nativeWorkflow.calendarMeetings+self.nativeWorkflow.meetings).contains(meeting) else { self.nativeWorkflow.notice = "Join link opened, but the source changed before its local choice was saved."; return }
                do {
                    try self.meetingActionStore.set(.joined, for: meeting.id)
                    self.nativeWorkflow.reloadMeetingChoices()
                    self.nativeWorkflow.notice = "Join link opened in Chrome. Attendance is not verified."
                } catch { self.nativeWorkflow.meetingActionError = "Join link opened, but the local choice could not be saved. "+error.localizedDescription }
            }
        }
    }

    private func presentLateMeetingOverlay(for meeting: MeetingSummary, now: Date, isPreview: Bool = false) {
        // NSAlert.runModal() runs a nested event loop. The 30-second meeting
        // timer can fire inside it, so suppress re-entry until the user has
        // chosen a local action and the alert has closed.
        guard !isShowingLateMeetingPrompt else { return }
        isShowingLateMeetingPrompt = true
        defer { isShowingLateMeetingPrompt = false }
        let alert = makeWorkHubAlert()
        if let appIconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let appIcon = NSImage(contentsOf: appIconURL) { alert.icon = appIcon }
        alert.messageText = isPreview ? "Preview · late meeting" : "Are you joining this meeting?"
        let lateness = MeetingAttentionRules.minutesLate(meeting, now: now).map { "Started \($0) minutes ago · " } ?? ""
        let previewDetail = isPreview ? "Preview only · choices won’t be saved, links won’t open, and Calendar won’t be changed.\n" : ""
        alert.informativeText = "\(previewDetail)\(meeting.title) · \(lateness)scheduled for \(meeting.startsAt.formatted(date: .omitted, time: .shortened)). Choose a local action."
        alert.alertStyle = .warning
        if meeting.joinURL != nil { alert.addButton(withTitle: "Join") }
        let snoozeMinutes = MeetingAttentionPreferences.load().snoozeMinutes
        alert.addButton(withTitle: "Not now · \(meetingDurationLabel(snoozeMinutes))")
        alert.addButton(withTitle: "Dismiss")
        alert.addButton(withTitle: "Mark skipped")
        alert.addButton(withTitle: "Close").keyEquivalent = "\u{1b}"
        _ = NSRunningApplication.current.activate(options: [.activateAllWindows])
        let response = alert.runModal().rawValue
        let first = NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        let choice = MeetingAttentionRules.promptChoice(buttonIndex: Int(response - first), hasJoinLink: meeting.joinURL != nil)
        guard !isPreview else { return }
        do {
            if choice == .join {
                openCalendarMeeting(meeting)
            } else if choice == .snooze {
                try meetingActionStore.set(.snoozed, for: meeting.id, at: now, snoozedUntil: now.addingTimeInterval(TimeInterval(snoozeMinutes * 60)))
            } else if choice == .dismiss {
                try meetingActionStore.set(.dismissed, for: meeting.id, at: now)
            } else if choice == .skipped {
                try meetingActionStore.set(.skipped, for: meeting.id, at: now)
            }
            nativeWorkflow.reloadMeetingChoices()
        } catch {
            presentTaskError(error)
        }
    }

    private func makeSlackConnectionCard() -> NSView {
        let card = vertical([], spacing: 11)
        slackMembershipRefreshDisclosureStatus = nil
        card.addArrangedSubview(horizontal([label("Slack", size: 17, weight: .semibold, color: .labelColor), NSView(), label("READ + OPTIONAL WRITE", size: 9, weight: .bold, color: .systemGreen)], spacing: 10))
        card.addArrangedSubview(bodyLabel("Reads your identity and selected on-call group membership. Selected public-channel history and optional Setu triage are separate, user-configured reads below.", size: 12, color: .secondaryLabelColor, lines: 2))
        if let identity = SlackConnector.identity {
            card.addArrangedSubview(label("Connected to \(identity.teamName) as @\(identity.userName)", size: 12, weight: .medium, color: .labelColor))
            slackGroupPopup = NSPopUpButton(frame: .zero, pullsDown: false)
            populateSlackGroups()
            slackGroupPopup.target = self
            slackGroupPopup.action = #selector(changeSlackGroup(_:))
            slackConnectionStatus = label("Choose the on-call group to check membership.", size: 11, weight: .regular, color: .secondaryLabelColor)
            card.addArrangedSubview(label("On-call user group", size: 11, weight: .semibold, color: .secondaryLabelColor))
            card.addArrangedSubview(slackGroupPopup)
            let membershipButton = button("Check membership", action: #selector(checkSlackGroupMembership))
            slackMembershipCheckButton = membershipButton
            updateSlackMembershipCheckButton()
            card.addArrangedSubview(horizontal([membershipButton, NSView(), button("Disconnect", action: #selector(disconnectSlack))], spacing: 8))
            card.addArrangedSubview(slackConnectionStatus)
            let disclosure = connectedReadOnlySourceDisclosure(
                sourceName: "Slack membership",
                dataDescription: "selected on-call group membership",
                lastSuccess: SlackConnector.lastMembershipSuccess
            )
            let refreshDisclosure = bodyLabel(disclosure.text, size: 10, color: disclosure.color, lines: 4)
            slackMembershipRefreshDisclosureStatus = refreshDisclosure
            card.addArrangedSubview(refreshDisclosure)
            card.addArrangedSubview(label("Selected public-channel mentions", size: 13, weight: .semibold, color: .labelColor))
            card.addArrangedSubview(bodyLabel("Requires Slack scopes channels:read and channels:history in addition to usergroups:read. This public connector lists joined public channels only. Choose any loaded channels or All joined public channels. DMs use separate optional private-read setup; private channels are not read.", size: 11, color: .secondaryLabelColor, lines: 3))
            card.addArrangedSubview(makeSlackChannelSelection())
            card.addArrangedSubview(makeSlackSetuIdentityCard())
            card.addArrangedSubview(label("Optional private Slack context", size: 13, weight: .semibold, color: .labelColor))
            card.addArrangedSubview(bodyLabel("For Assistant questions only: a separately entered user token with im:read, im:history and users:read, plus your DM selection. Today's bounded messages are previewed before local inference. No background DM polling, group DMs, private channels or writes. Configure explicit name aliases here for public-channel chat too.", size: 11, color: .secondaryLabelColor, lines: 4))
            card.addArrangedSubview(button("Private Slack settings…", action: #selector(showPrivateSlackSettings)))
            card.addArrangedSubview(label("Optional Slack status actions", size: 13, weight: .semibold, color: .labelColor))
            card.addArrangedSubview(bodyLabel("Status changes use a separate user token with users.profile:write. Work Hub never reuses the read token for writes. Each status change still needs its own approval.", size: 11, color: .secondaryLabelColor, lines: 3))
            slackStatusWriteStatus = label(SlackConnector.hasStatusWriteToken ? "Separate status token saved in Keychain." : "No Slack status write token configured.", size: 10, weight: .regular, color: .secondaryLabelColor)
            card.addArrangedSubview(slackStatusWriteStatus!)
            let setupStatus = button(SlackConnector.hasStatusWriteToken ? "Replace status token" : "Set up status token", action: #selector(setupSlackStatusToken))
            let removeStatus = button("Remove status token", action: #selector(removeSlackStatusToken))
            removeStatus.isEnabled = SlackConnector.hasStatusWriteToken
            card.addArrangedSubview(horizontal([setupStatus, removeStatus, NSView()], spacing: 8))
        } else {
            slackTokenField = NSSecureTextField()
            slackTokenField.placeholderString = "Slack user token (stored only in Keychain)"
            slackTokenField.isEnabled = !NetworkAccessPolicy.isOfflineOnly
            let connect = button("Connect Slack", action: #selector(connectSlack))
            connect.isEnabled = !NetworkAccessPolicy.isOfflineOnly
            connect.toolTip = NetworkAccessPolicy.isOfflineOnly ? "Turn off offline mode before connecting Slack." : nil
            slackConnectionStatus = bodyLabel(NetworkAccessPolicy.isOfflineOnly
                ? "Offline mode is on. Slack connection and token verification are paused."
                : "Use a Slack user token with usergroups:read for membership. To enable selected public-channel mentions, also grant channels:read and channels:history. This public connector never requests private-channel or DM scopes. Optional DM context has a separate setup after connecting.",
                size: 11, color: NetworkAccessPolicy.isOfflineOnly ? .systemOrange : .secondaryLabelColor, lines: 3)
            card.addArrangedSubview(label("User token", size: 11, weight: .semibold, color: .secondaryLabelColor))
            card.addArrangedSubview(slackTokenField)
            card.addArrangedSubview(horizontal([connect, NSView()], spacing: 8))
            card.addArrangedSubview(slackConnectionStatus)
        }
        stylePanel(card)
        fillArrangedViewsToWidth(of: card)
        return card
    }

    private func makeSlackChannelSelection() -> NSView {
        let group = vertical([], spacing: 7)
        let all = NSButton(checkboxWithTitle: "All joined public channels", target: self, action: #selector(toggleAllSlackChannels(_:)))
        all.state = SlackConnector.allJoinedPublicChannels ? .on : .off
        group.addArrangedSubview(all)
        group.addArrangedSubview(bodyLabel("Covers every joined public channel in the loaded directory, including new joined channels after a directory refresh. Select any loaded channels or All joined public channels. History remains bounded and rate limits or incomplete directory pages are disclosed. Switch this off to return to your manual choices.", size: 11, color: .secondaryLabelColor, lines: 4))
        slackMentionsRefreshDisclosureStatus = nil
        let search = NSSearchField()
        search.placeholderString = "Find a joined public channel"
        search.setAccessibilityLabel("Filter joined public Slack channels")
        search.target = self
        search.action = #selector(filterSlackChannels)
        search.sendsSearchStringImmediately = true
        search.sendsWholeSearchString = false
        slackChannelSearchField = search
        slackChannelPicker = NSPopUpButton(frame: .zero, pullsDown: false)
        slackChannelPicker?.setAccessibilityLabel("Filtered public Slack channels, up to 30 results")
        populateSlackChannelPicker()
        selectedSlackChannelRows = vertical([], spacing: 5)
        renderSelectedSlackChannelRows()
        slackChannelStatus = bodyLabel(
            NetworkAccessPolicy.isOfflineOnly
                ? "Offline mode is on. Slack channel discovery is paused."
                : (SlackConnector.channels.isEmpty ? "Load joined public channels, or use Auto-pick. Requires channels:read and channels:history." : "\(SlackConnector.channels.count) joined public channels loaded\(SlackConnector.channelListIncomplete ? " · directory incomplete after at most 1,000 entries" : ""). Search to narrow the list; up to 30 matches are shown. Select any loaded channels or All joined public channels."),
            size: 10, color: .secondaryLabelColor, lines: 4
        )
        let refreshChannels = button("Load public channels", action: #selector(refreshSlackPublicChannels))
        slackPublicChannelRefreshButton = refreshChannels
        updateSlackChannelRefreshButton()
        let autoPick = button(isAutoPickingSlackChannels ? "Finding relevant channels…" : "Auto-pick relevant channels", action: #selector(autoPickSlackChannels))
        autoPick.isEnabled = !isAutoPickingSlackChannels && !NetworkAccessPolicy.isOfflineOnly
        slackAutoPickButton = autoPick
        group.addArrangedSubview(horizontal([autoPick, refreshChannels, NSView()], spacing: 7))
        group.addArrangedSubview(bodyLabel("Auto-pick replaces your selections using current MR projects, on-call context, and loaded Gmail subjects. It checks up to 15 recent messages in each of eight candidate public channels over seven days. Local rules only; message text is discarded. You can remove any choice.", size: 10, color: .secondaryLabelColor, lines: 5))
        group.addArrangedSubview(search)
        group.addArrangedSubview(horizontal([slackChannelPicker!, button("Add", action: #selector(addSelectedSlackChannel)), NSView()], spacing: 7))
        group.addArrangedSubview(slackChannelStatus!)
        if !SlackConnector.selectedChannelIDs.isEmpty {
            let disclosure = connectedReadOnlySourceDisclosure(
                sourceName: "Slack mentions",
                dataDescription: "selected public-channel mentions and security signals",
                lastSuccess: SlackConnector.lastMentionSuccess
            )
            let refreshDisclosure = bodyLabel(disclosure.text, size: 10, color: disclosure.color, lines: 4)
            slackMentionsRefreshDisclosureStatus = refreshDisclosure
            group.addArrangedSubview(refreshDisclosure)
        }
        group.addArrangedSubview(selectedSlackChannelRows!)
        fillArrangedViewsToWidth(of: group)
        return group
    }

    @objc private func showSavedAccess() { nativeWorkflow.showSavedAccess() }
    func handleFollowUp(version: String, action: String) {
        nativeWorkflow.reloadLocal()
        FollowUpNotifications.shared.reconcile(nativeWorkflow.followUpCommitments)
        if action == FollowUpNotifications.snoozeAction {
            Task { await FollowUpNotifications.shared.respond(version: version, action: action) }
        } else { nativeWorkflow.revealFollowUp(version: version) }
    }
    func showNotificationTest() { nativeWorkflow.showFollowUpSettings() }
    @objc private func retrySavedCredentials() {
        ConnectorCredentialStore.shared.retryFailedReads()
        show(page: .overview)
        refreshOverviewSources()
    }

    @objc private func filterSlackChannels() { populateSlackChannelPicker() }

    @objc private func autoPickSlackChannels() {
        guard !isAutoPickingSlackChannels, !NetworkAccessPolicy.isOfflineOnly else { return }
        isAutoPickingSlackChannels = true
        slackAutoPickButton?.isEnabled = false
        slackAutoPickButton?.title = "Finding relevant channels…"
        slackChannelStatus?.stringValue = "Ranking joined channels and sampling bounded recent activity…"
        let projects = (latestReviewQueue.map { ($0.mergeRequests + $0.authoredQueue.mergeRequests).compactMap { $0.references?.full?.components(separatedBy: "!").first } } ?? [])
            + (latestGitHubQueue?.items.compactMap(\.repository) ?? [])
        let roles = [SlackConnector.selectedGroup?.handle, SlackConnector.selectedGroup?.name, RootlyConnector.selectedSchedule?.name].compactMap { $0 }
        let context = SlackRelevanceContext(projects: projects, roles: roles, emailSubjects: gmailAttentionItems.map(\.subject))
        Task {
            do {
                let result = try await SlackConnector.autoSelectChannels(context: context)
                self.isAutoPickingSlackChannels = false
                self.clearSlackSignalSnapshot()
                self.show(page: .connections)
                self.slackChannelStatus?.stringValue = "Selected \(result.selected.count) channels · sampled \(result.inspected) · \(result.partial) had more history. \(result.warning ?? "Refresh Overview to load mentions and security signals from these choices.")"
                self.slackChannelStatus?.textColor = result.warning == nil ? .secondaryLabelColor : .systemOrange
                self.fitPageToViewport()
            } catch {
                self.isAutoPickingSlackChannels = false
                self.slackAutoPickButton?.isEnabled = true
                self.slackAutoPickButton?.title = "Auto-pick relevant channels"
                self.slackChannelStatus?.stringValue = error.localizedDescription
                self.slackChannelStatus?.textColor = .systemOrange
                self.fitPageToViewport()
            }
        }
    }

    private func makeSlackSetuIdentityCard() -> NSView {
        let group = vertical([], spacing: 7)
        group.addArrangedSubview(label("Optional Setu triage", size: 13, weight: .semibold, color: .labelColor))
        group.addArrangedSubview(bodyLabel("Enter the exact Slack user or bot ID. Triage uses only the selected public channels and their existing channels:history permission. Message text is classified locally in memory, then discarded; Work Hub displays only a category, confidence, and rule evidence. No additional Slack scope is requested.", size: 10, color: .secondaryLabelColor, lines: 4))
        let field = NSTextField(frame: .zero)
        field.placeholderString = "Exact Slack sender ID, such as U… or B…"
        field.stringValue = SlackConnector.setuSenderID ?? ""
        field.setAccessibilityLabel("Exact Slack user or bot ID for optional Setu triage")
        slackSetuSenderIDField = field
        group.addArrangedSubview(field)
        let status = bodyLabel(SlackConnector.setuSenderID == nil ? "Not configured. Display-name matching is never used." : "Saved on this Mac. Refresh selected channels to run local triage.", size: 10, color: .secondaryLabelColor, lines: 2)
        slackSetuIdentityStatus = status
        group.addArrangedSubview(status)
        group.addArrangedSubview(horizontal([
            button("Save Setu ID", action: #selector(saveSlackSetuSenderID)),
            button("Clear", action: #selector(clearSlackSetuSenderID)),
            NSView()
        ], spacing: 8))
        return group
    }

    @objc private func saveSlackSetuSenderID() {
        let rawValue = slackSetuSenderIDField?.stringValue ?? ""
        guard SlackConnector.selectSetuSenderID(rawValue) else {
            slackSetuIdentityStatus?.stringValue = "Enter an exact uppercase Slack ID (letters and digits only), not a display name."
            slackSetuIdentityStatus?.textColor = .systemRed
            return
        }
        clearSlackSignalSnapshot()
        slackSetuIdentityStatus?.stringValue = "Saved locally. Refresh selected channels to classify this sender's messages."
        slackSetuIdentityStatus?.textColor = .secondaryLabelColor
    }

    @objc private func clearSlackSetuSenderID() {
        _ = SlackConnector.selectSetuSenderID(nil)
        slackSetuSenderIDField?.stringValue = ""
        clearSlackSignalSnapshot()
        slackSetuIdentityStatus?.stringValue = "Setu sender ID cleared from this Mac."
        slackSetuIdentityStatus?.textColor = .secondaryLabelColor
    }

    private func populateSlackChannelPicker() {
        guard let picker = slackChannelPicker else { return }
        picker.removeAllItems()
        let selected = Set(SlackConnector.selectedChannelIDs)
        let search = slackChannelSearchField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let candidates = SlackConnector.channels.filter { !selected.contains($0.id) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
        if candidates.isEmpty {
            picker.addItem(withTitle: SlackConnector.channels.isEmpty ? "Load channels first" : "No matching channels")
            picker.itemArray.first?.isEnabled = false
        } else {
            for channel in candidates.prefix(30) {
                picker.addItem(withTitle: "#\(channel.name)")
                picker.lastItem?.representedObject = channel.id
            }
        }
        picker.isEnabled = !candidates.isEmpty && !SlackConnector.allJoinedPublicChannels
    }

    private func renderSelectedSlackChannelRows() {
        guard let rows = selectedSlackChannelRows else { return }
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        if SlackConnector.selectedChannels.isEmpty {
            rows.addArrangedSubview(bodyLabel("No channels selected.", size: 10, color: .tertiaryLabelColor, lines: 1))
            return
        }
        if SlackConnector.allJoinedPublicChannels {
            rows.addArrangedSubview(bodyLabel("All \(SlackConnector.selectedChannels.count) loaded joined public channels are in scope. Refresh sources to load updates.\(SlackConnector.channelListIncomplete ? " Directory is incomplete; unseen channels are not covered." : "")", size: 11, color: .secondaryLabelColor, lines: 3))
            return
        }
        for channel in SlackConnector.selectedChannels {
            let remove = button("Remove", action: #selector(removeSlackChannel(_:)))
            remove.identifier = NSUserInterfaceItemIdentifier(channel.id)
            let reason = SlackConnector.channelRecommendations.first { $0.channel.id == channel.id }?.reasons.joined(separator: " · ") ?? "Selected by you"
            let detail = vertical([
                label("#\(channel.name)", size: 11, weight: .medium, color: .labelColor),
                bodyLabel(reason, size: 10, color: .secondaryLabelColor, lines: 3)
            ], spacing: 3)
            let row = vertical([detail, horizontal([NSView(), remove], spacing: 8)], spacing: 4)
            fillArrangedViewsToWidth(of: detail)
            fillArrangedViewsToWidth(of: row)
            rows.addArrangedSubview(row)
            fillWidth(row, to: rows)
        }
    }

    @objc private func refreshSlackPublicChannels() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            slackChannelStatus?.stringValue = "Offline mode is on. Slack channel discovery is paused."
            slackChannelStatus?.textColor = .systemOrange
            updateSlackChannelRefreshButton()
            return
        }
        guard !isRefreshingSlackChannels else { return }
        isRefreshingSlackChannels = true
        updateSlackChannelRefreshButton()
        slackChannelStatus?.stringValue = "Loading joined public channels…"
        Task {
            do {
                let channels = try await SlackConnector.refreshPublicChannels()
                await MainActor.run {
                    self.isRefreshingSlackChannels = false
                    self.updateSlackChannelRefreshButton()
                    self.show(page: .connections)
                    self.slackChannelStatus?.stringValue = "Loaded \(channels.count) joined public channels\(SlackConnector.channelListIncomplete ? " · directory incomplete after at most 1,000 entries" : ""). Use Auto-pick or search; choose any loaded channels or All joined public channels."
                }
            } catch {
                await MainActor.run {
                    self.isRefreshingSlackChannels = false
                    self.updateSlackChannelRefreshButton()
                    self.slackChannelStatus?.stringValue = error.localizedDescription
                    self.slackChannelStatus?.textColor = .systemRed
                }
            }
        }
    }

    private func updateSlackChannelRefreshButton() {
        slackPublicChannelRefreshButton?.title = isRefreshingSlackChannels ? "Loading…" : "Load public channels"
        slackPublicChannelRefreshButton?.isEnabled = !isRefreshingSlackChannels && SlackConnector.identity != nil && !NetworkAccessPolicy.isOfflineOnly
    }

    @objc private func toggleAllSlackChannels(_ sender: NSButton) {
        SlackConnector.setAllJoinedPublicChannels(sender.state == .on)
        clearSlackSignalSnapshot()
        show(page: .connections, refreshOnEntry: false)
    }

    @objc private func addSelectedSlackChannel() {
        guard let id = slackChannelPicker?.selectedItem?.representedObject as? String else { return }
        SlackConnector.selectChannels(ids: SlackConnector.selectedChannelIDs + [id])
        clearSlackSignalSnapshot()
        show(page: .connections)
    }

    @objc private func removeSlackChannel(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        SlackConnector.selectChannels(ids: SlackConnector.selectedChannelIDs.filter { $0 != id })
        clearSlackSignalSnapshot()
        show(page: .connections)
    }

    private func makeRootlyConnectionCard() -> NSView {
        let card = vertical([], spacing: 11)
        rootlyRefreshDisclosureStatus = nil
        card.addArrangedSubview(horizontal([label("Rootly", size: 17, weight: .semibold, color: .labelColor), NSView(), label("READ ONLY", size: 9, weight: .bold, color: .systemGreen)], spacing: 10))
        card.addArrangedSubview(bodyLabel("Reads your Rootly identity, schedules, and shifts. Active incident metadata is a separate opt-in; Work Hub never edits incidents.", size: 12, color: .secondaryLabelColor, lines: 2))
        if let identity = RootlyConnector.identity {
            card.addArrangedSubview(label("Connected as \(identity.name)", size: 12, weight: .medium, color: .labelColor))
            rootlySchedulePopup = NSPopUpButton(frame: .zero, pullsDown: false)
            populateRootlySchedules()
            rootlySchedulePopup.target = self
            rootlySchedulePopup.action = #selector(changeRootlySchedule(_:))
            rootlyConnectionStatus = label("Select the schedule to show in On-call.", size: 11, weight: .regular, color: .secondaryLabelColor)
            card.addArrangedSubview(label("Schedule", size: 11, weight: .semibold, color: .secondaryLabelColor))
            card.addArrangedSubview(rootlySchedulePopup)
            let refreshSchedules = button("Refresh schedules", action: #selector(refreshRootlySchedules))
            rootlyScheduleRefreshButton = refreshSchedules
            updateRootlyScheduleRefreshButton()
            card.addArrangedSubview(horizontal([refreshSchedules, NSView(), button("Disconnect", action: #selector(disconnectRootly))], spacing: 8))
            card.addArrangedSubview(rootlyConnectionStatus)
            let disclosure = connectedReadOnlySourceDisclosure(
                sourceName: "Rootly",
                dataDescription: "selected schedule and shifts",
                lastSuccess: RootlyConnector.lastShiftSuccess
            )
            let refreshDisclosure = bodyLabel(disclosure.text, size: 10, color: disclosure.color, lines: 4)
            rootlyRefreshDisclosureStatus = refreshDisclosure
            card.addArrangedSubview(refreshDisclosure)
            let incidentOptIn = NSButton(checkboxWithTitle: "Show active incident context in On-call", target: self, action: #selector(toggleRootlyIncidentContext(_:)))
            incidentOptIn.state = RootlyConnector.isActiveIncidentOptIn ? .on : .off
            rootlyIncidentOptInButton = incidentOptIn
            card.addArrangedSubview(incidentOptIn)
            card.addArrangedSubview(bodyLabel("When enabled, reads active incident title, status, severity, update time, and Rootly/Slack links. Slack messages and incident descriptions are not read.", size: 11, color: .secondaryLabelColor, lines: 3))
        } else {
            rootlyTokenField = NSSecureTextField()
            rootlyTokenField.placeholderString = "Rootly API token (stored only in Keychain)"
            rootlyTokenField.isEnabled = !NetworkAccessPolicy.isOfflineOnly
            let connect = button("Connect Rootly", action: #selector(connectRootly))
            connect.isEnabled = !NetworkAccessPolicy.isOfflineOnly
            connect.toolTip = NetworkAccessPolicy.isOfflineOnly ? "Turn off offline mode before connecting Rootly." : nil
            rootlyConnectionStatus = bodyLabel(NetworkAccessPolicy.isOfflineOnly
                ? "Offline mode is on. Rootly connection and token verification are paused."
                : "Create a user-level or team-scoped read-only API key with access to your user, schedules, and shifts.",
                size: 11, color: NetworkAccessPolicy.isOfflineOnly ? .systemOrange : .secondaryLabelColor, lines: 3)
            card.addArrangedSubview(label("API key", size: 11, weight: .semibold, color: .secondaryLabelColor))
            card.addArrangedSubview(rootlyTokenField)
            card.addArrangedSubview(horizontal([connect, NSView()], spacing: 8))
            card.addArrangedSubview(rootlyConnectionStatus)
        }
        stylePanel(card)
        fillArrangedViewsToWidth(of: card)
        return card
    }

    @objc private func toggleRootlyIncidentContext(_ sender: NSButton) {
        RootlyConnector.setActiveIncidentOptIn(sender.state == .on)
        if sender.state == .on { refreshRootlyIncidents() }
        else {
            hasLoadedRootlyIncidentsThisSession = false
            renderRootlyIncidents([])
            rootlyIncidentStatus?.stringValue = "Incident context is off. No incident data is fetched."
            rootlyIncidentStatus?.textColor = .secondaryLabelColor
        }
        refreshLocalAssistantSourceControlStates()
    }

    private func refreshRootlyIncidents() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            rootlyIncidentStatus?.stringValue = "Offline mode is on. Rootly incident requests are paused."
            rootlyIncidentStatus?.textColor = .systemOrange
            updateOnCallRefreshButton()
            return
        }
        guard RootlyConnector.isActiveIncidentOptIn, RootlyConnector.identity != nil, !isRefreshingRootlyIncidents else { return }
        isRefreshingRootlyIncidents = true
        updateOnCallRefreshButton()
        rootlyIncidentStatus?.stringValue = "Loading active incidents from Rootly…"
        rootlyIncidentStatus?.textColor = .secondaryLabelColor
        Task {
            do {
                let snapshot = try await RootlyConnector.loadActiveIncidents()
                await MainActor.run {
                    self.isRefreshingRootlyIncidents = false
                    self.updateOnCallRefreshButton()
                    self.rootlyIncidentStatus?.stringValue = RootlyConnector.isActiveIncidentOptIn
                        ? "Updated \(Date().formatted(date: .abbreviated, time: .shortened)) · \(snapshot.items.count) active incidents\(snapshot.isPartial ? " · partial; first 300 only" : "")"
                        : "Incident context is off. No incident data is fetched."
                    self.rootlyIncidentStatus?.textColor = .secondaryLabelColor
                    self.hasLoadedRootlyIncidentsThisSession = true
                    self.renderRootlyIncidents(snapshot.items)
                }
            } catch {
                await MainActor.run {
                    self.isRefreshingRootlyIncidents = false
                    self.updateOnCallRefreshButton()
                    let stale = RootlyConnector.lastIncidentSuccess.map { " · showing \(RootlyConnector.activeIncidentPartial ? "partial " : "")results from \($0.formatted(date: .abbreviated, time: .shortened)) (stale)" }
                        ?? (RootlyConnector.currentActiveIncidents.isEmpty ? " · no prior successful result" : " · showing stale in-memory results")
                    self.rootlyIncidentStatus?.stringValue = RootlyConnector.isActiveIncidentOptIn
                        ? "Unavailable · \(error.localizedDescription)\(stale)"
                        : "Incident context is off. No incident data is fetched."
                    self.rootlyIncidentStatus?.textColor = RootlyConnector.isActiveIncidentOptIn ? .systemRed : .secondaryLabelColor
                }
            }
        }
    }

    private func renderRootlyIncidents(_ incidents: [RootlyIncident]) {
        guard let rows = rootlyIncidentRows else { return }
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        if incidents.isEmpty {
            return
        }
        for incident in incidents {
            let heading = "\(incident.number.map { "#\($0) · " } ?? "")\(incident.title)"
            let recency = RootlyIncidentRecency(updatedAt: incident.updatedAt)
            let detail = ["Provider status: \(incident.status.replacingOccurrences(of: "_", with: " "))", incident.severity, recency.disclosure].compactMap { $0 }.joined(separator: " · ")
            let item = vertical([bodyLabel(heading, size: 13, color: .labelColor, lines: 2), bodyLabel(detail, size: 11, color: .secondaryLabelColor, lines: 4)], spacing: 4)
            var actions: [NSView] = []
            if let url = incident.url { actions.append(button("Open incident", action: #selector(openRootlyIncident(_:)))); actions.last?.identifier = NSUserInterfaceItemIdentifier(url.absoluteString) }
            if let url = incident.slackChannelURL {
                let open = button("Open Slack", action: #selector(openRootlyIncident(_:)))
                open.identifier = NSUserInterfaceItemIdentifier(url.absoluteString)
                open.toolTip = incident.slackChannelName.map { "Open #\($0)" }
                actions.append(open)
            }
            let suggestion = RootlyIncidentTaskSuggester.suggestion(for: incident)
            let existing = try? dailyTaskStore.task(sourceKey: suggestion.sourceKey)
            let stateTitle = existing.map { task -> String in
                switch task.state {
                case .open: "In Today"
                case .completed: "Done"
                case .dismissed: "Dismissed"
                }
            }
            let add = button(stateTitle ?? "Add Today", action: #selector(addRootlyIncidentTask(_:)))
            add.isEnabled = existing == nil
            add.identifier = NSUserInterfaceItemIdentifier(incident.id)
            pendingRootlyTaskSuggestions[incident.id] = suggestion
            actions.append(add)
            if !actions.isEmpty { item.addArrangedSubview(horizontal(actions + [NSView()], spacing: 8)) }
            fillArrangedViewsToWidth(of: item)
            rows.addArrangedSubview(item)
            fillWidth(item, to: rows)
        }
    }

    @objc private func addRootlyIncidentTask(_ sender: NSButton) {
        guard let incidentID = sender.identifier?.rawValue,
              let suggestion = pendingRootlyTaskSuggestions[incidentID] else { return }
        do {
            let result = try dailyTaskStore.addSuggestion(suggestion)
            presentTaskNotice(result.inserted ? "Added the Rootly incident to Today." : "This Rootly incident is already in Today.")
            renderRootlyIncidents(RootlyConnector.currentActiveIncidents)
        } catch { presentTaskError(error) }
    }

    @objc private func openRootlyIncident(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let url = URL(string: raw), url.scheme == "https" else { return }
        NSWorkspace.shared.open(url)
    }

    private func populateSlackGroups() {
        guard let popup = slackGroupPopup else { return }
        popup.removeAllItems()
        for group in SlackConnector.groups {
            popup.addItem(withTitle: group.name)
            popup.lastItem?.representedObject = group.id
        }
        if let selectedID = SlackConnector.selectedGroupID,
           let index = SlackConnector.groups.firstIndex(where: { $0.id == selectedID }) {
            popup.selectItem(at: index)
        }
    }

    private func populateRootlySchedules() {
        guard let popup = rootlySchedulePopup else { return }
        popup.removeAllItems()
        for schedule in RootlyConnector.schedules {
            popup.addItem(withTitle: schedule.name)
            popup.lastItem?.representedObject = schedule.id
        }
        if let selectedID = RootlyConnector.selectedScheduleID,
           let index = RootlyConnector.schedules.firstIndex(where: { $0.id == selectedID }) {
            popup.selectItem(at: index)
        }
    }

    @objc private func connectSlack() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            slackConnectionStatus?.stringValue = "Offline mode is on. Slack connection is paused."
            slackConnectionStatus?.textColor = .systemOrange
            return
        }
        let token = slackTokenField.stringValue
        guard !token.isEmpty else { slackConnectionStatus.stringValue = "Enter a Slack user token with usergroups:read."; slackConnectionStatus.textColor = .systemRed; return }
        slackConnectionStatus.stringValue = "Verifying Slack identity and reading user-group names…"
        Task {
            do {
                let (identity, groups) = try await SlackConnector.connect(token: token)
                await MainActor.run {
                    self.slackTokenField.stringValue = ""
                    self.clearSlackSignalSnapshot()
                    self.slackConnectionStatus.stringValue = "Connected to \(identity.teamName); found \(groups.count) user groups."
                    self.slackConnectionStatus.textColor = .systemGreen
                    self.show(page: .onCall)
                }
            } catch {
                await MainActor.run { self.slackConnectionStatus.stringValue = error.localizedDescription; self.slackConnectionStatus.textColor = .systemRed }
            }
        }
    }

    @objc private func setupSlackStatusToken() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            slackStatusWriteStatus?.stringValue = "Offline mode is on. Status-token verification is paused."
            slackStatusWriteStatus?.textColor = .systemOrange
            return
        }
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 26))
        field.placeholderString = "Separate Slack user token with users.profile:write"
        field.setAccessibilityLabel("Slack status write token")
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 34))
        accessory.addSubview(field)
        let alert = makeWorkHubAlert()
        alert.messageText = "Set up Slack status actions"
        alert.informativeText = "Paste a separate Slack user token for the same user and workspace, granted users.profile:write. It is stored only in Keychain and is never reused for Slack reads."
        alert.accessoryView = accessory
        alert.addButton(withTitle: "Verify and save")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let token = field.stringValue
        field.stringValue = ""
        guard !token.isEmpty else {
            slackStatusWriteStatus?.stringValue = "Enter the separate status token in the secure field."
            slackStatusWriteStatus?.textColor = .systemRed
            return
        }
        slackStatusWriteStatus?.stringValue = "Verifying token identity…"
        Task {
            do {
                try await SlackConnector.connectStatusWriteToken(token)
                await MainActor.run {
                    self.slackStatusWriteStatus?.stringValue = "Separate status token saved in Keychain. Slack will check users.profile:write on an approved status change."
                    self.slackStatusWriteStatus?.textColor = .systemGreen
                    self.show(page: .connections)
                }
            } catch {
                await MainActor.run {
                    self.slackStatusWriteStatus?.stringValue = error.localizedDescription
                    self.slackStatusWriteStatus?.textColor = .systemRed
                }
            }
        }
    }

    @objc private func removeSlackStatusToken() {
        do {
            try SlackConnector.disconnectStatusWriteToken()
            slackStatusWriteStatus?.stringValue = "Separate Slack status token removed from Keychain."
            slackStatusWriteStatus?.textColor = .secondaryLabelColor
            show(page: .connections)
        } catch {
            slackStatusWriteStatus?.stringValue = error.localizedDescription
            slackStatusWriteStatus?.textColor = .systemRed
        }
    }

    @objc private func connectRootly() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            rootlyConnectionStatus?.stringValue = "Offline mode is on. Rootly connection is paused."
            rootlyConnectionStatus?.textColor = .systemOrange
            return
        }
        let token = rootlyTokenField.stringValue
        guard !token.isEmpty else { rootlyConnectionStatus.stringValue = "Enter a Rootly read-only API key."; rootlyConnectionStatus.textColor = .systemRed; return }
        rootlyConnectionStatus.stringValue = "Verifying Rootly access and loading schedule names…"
        Task {
            do {
                let (identity, schedules) = try await RootlyConnector.connect(token: token)
                await MainActor.run {
                    self.rootlyTokenField.stringValue = ""
                    self.rootlyConnectionStatus.stringValue = "Connected as \(identity.name); loaded \(schedules.count) schedules."
                    self.rootlyConnectionStatus.textColor = .systemGreen
                    self.show(page: .onCall)
                }
            } catch {
                await MainActor.run { self.rootlyConnectionStatus.stringValue = error.localizedDescription; self.rootlyConnectionStatus.textColor = .systemRed }
            }
        }
    }

    @objc private func changeSlackGroup(_ sender: NSPopUpButton) {
        guard let groupID = sender.selectedItem?.representedObject as? String else { return }
        SlackConnector.selectGroup(id: groupID)
        // Membership belongs to the previously selected group; require a fresh check.
        slackGroupMembership = nil
        slackConnectionStatus.stringValue = "Selected \(sender.titleOfSelectedItem ?? "group"). On-call page will compare this membership with Rootly."
    }

    @objc private func changeRootlySchedule(_ sender: NSPopUpButton) {
        guard let scheduleID = sender.selectedItem?.representedObject as? String else { return }
        RootlyConnector.selectSchedule(id: scheduleID)
        loadedOnCallShifts = []
        rootlyConnectionStatus.stringValue = "Selected \(sender.titleOfSelectedItem ?? "schedule") for on-call display."
    }

    @objc private func checkSlackGroupMembership() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            slackConnectionStatus?.stringValue = "Offline mode is on. Slack membership checks are paused."
            slackConnectionStatus?.textColor = .systemOrange
            updateSlackMembershipCheckButton()
            return
        }
        guard slackConnectionStatus != nil, !isRefreshingSlackMembership,
              SlackConnector.identity != nil, SlackConnector.selectedGroup != nil else { return }
        isRefreshingSlackMembership = true
        updateOnCallRefreshButton()
        updateSlackMembershipCheckButton()
        slackConnectionStatus.stringValue = "Checking your membership in the selected group…"
        let expectedScope = SlackConnector.membershipScope
        Task {
            do {
                let member = try await SlackConnector.isCurrentUserInSelectedGroup()
                await MainActor.run {
                    guard expectedScope == SlackConnector.membershipScope else { self.isRefreshingSlackMembership = false; self.updateSlackMembershipCheckButton(); return }
                    self.slackConnectionStatus.stringValue = member ? "You are a member of the selected Slack group." : "You are not listed in the selected Slack group."
                    self.slackConnectionStatus.textColor = member ? .systemGreen : .secondaryLabelColor
                    self.isRefreshingSlackMembership = false
                    self.updateOnCallRefreshButton()
                    self.updateSlackMembershipCheckButton()
                    self.updateConnectionRefreshDisclosureLabels()
                    self.updateSourceSummary()
                }
            } catch {
                await MainActor.run {
                    self.slackConnectionStatus.stringValue = error.localizedDescription
                    self.slackConnectionStatus.textColor = .systemRed
                    self.isRefreshingSlackMembership = false
                    self.updateOnCallRefreshButton()
                    self.updateSlackMembershipCheckButton()
                    self.updateConnectionRefreshDisclosureLabels()
                    self.updateSourceSummary()
                }
            }
        }
    }

    @objc private func refreshRootlySchedules() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            rootlyConnectionStatus?.stringValue = "Offline mode is on. Rootly schedule requests are paused."
            rootlyConnectionStatus?.textColor = .systemOrange
            updateRootlyScheduleRefreshButton()
            return
        }
        guard let field = rootlyConnectionStatus else { return }
        guard !isRefreshingRootlySchedules else { return }
        isRefreshingRootlySchedules = true
        updateRootlyScheduleRefreshButton()
        field.stringValue = "Refreshing schedule list…"
        Task {
            do {
                let (identity, schedules) = try await RootlyConnector.refreshSchedules()
                await MainActor.run {
                    self.isRefreshingRootlySchedules = false
                    self.updateRootlyScheduleRefreshButton()
                    self.rootlyConnectionStatus.stringValue = "Loaded \(schedules.count) schedules for \(identity.name)."
                    self.populateRootlySchedules()
                    self.updateConnectionRefreshDisclosureLabels()
                }
            } catch {
                await MainActor.run {
                    self.isRefreshingRootlySchedules = false
                    self.updateRootlyScheduleRefreshButton()
                    self.rootlyConnectionStatus.stringValue = error.localizedDescription
                    self.rootlyConnectionStatus.textColor = .systemRed
                    self.updateConnectionRefreshDisclosureLabels()
                }
            }
        }
    }

    private func updateRootlyScheduleRefreshButton() {
        rootlyScheduleRefreshButton?.title = isRefreshingRootlySchedules ? "Refreshing…" : "Refresh schedules"
        rootlyScheduleRefreshButton?.isEnabled = !isRefreshingRootlySchedules && RootlyConnector.identity != nil && !NetworkAccessPolicy.isOfflineOnly
    }

    @objc private func disconnectSlack() {
        do {
            try SlackConnector.disconnect()
            clearSlackSignalSnapshot()
            show(page: .connections)
        } catch { slackConnectionStatus?.stringValue = error.localizedDescription }
    }
    @objc private func disconnectRootly() { do { try RootlyConnector.disconnect(); hasLoadedRootlyIncidentsThisSession = false; refreshLocalAssistantSourceControlStates(); show(page: .connections) } catch { rootlyConnectionStatus?.stringValue = error.localizedDescription } }

    private func makeReviews() -> NSView {
        reviewColumnsStack = nil
        reviewColumnWidthConstraints = []
        reviewColumnsAreWide = nil
        let intro = label("Reviewer queue", size: 13, weight: .medium, color: .secondaryLabelColor)
        let refresh = button("Refresh", action: #selector(refreshGitLabReviews))
        gitLabReviewRefreshButton = refresh
        refresh.isEnabled = GitLabConnection.account != nil && !isRefreshingGitLabReviews && !NetworkAccessPolicy.isOfflineOnly
        let top = horizontal([intro, NSView(), refresh], spacing: 10)
        if GitLabConnection.account == nil, let refreshButton = top.arrangedSubviews.last as? NSButton { refreshButton.isEnabled = false }
        reviewStatus = bodyLabel("", size: 12, color: .secondaryLabelColor, lines: 3)
        reviewRows = vertical([], spacing: 10)
        securityRows = vertical([], spacing: 8)
        securityStatus = bodyLabel("Check pipeline security reports for up to eight MR head pipelines. GitLab plan and project permissions may limit results.", size: 11, color: .secondaryLabelColor, lines: 3)
        authoredMRStatus = bodyLabel("Load recent comments on your open merge requests. Comment text is never displayed or retained.", size: 11, color: .secondaryLabelColor, lines: 3)
        authoredMRRows = vertical([], spacing: 8)
        let authoredHeader = horizontal([label("Your open MRs", size: 15, weight: .semibold, color: .labelColor), NSView()], spacing: 8)
        let authoredPanel = vertical([authoredHeader, authoredMRStatus, authoredMRRows], spacing: 9)
        stylePanel(authoredPanel)
        fillArrangedViewsToWidth(of: authoredPanel)
        if GitLabConnection.account == nil {
            reviewStatus.stringValue = "Connect a GitLab read_api token to load open MRs assigned to you and check recent discussion threads."
            let connect = button("Set up GitLab", action: #selector(openConnections))
            let empty = vertical([label("GitLab isn’t connected", size: 17, weight: .semibold, color: .labelColor), reviewStatus, connect], spacing: 10)
            stylePanel(empty)
            fillArrangedViewsToWidth(of: empty)
            authoredMRStatus.stringValue = "Connect GitLab with read_api to check comments on your own open MRs."
            let securityPanel = vertical([
                label("Pipeline security", size: 15, weight: .semibold, color: .labelColor),
                bodyLabel("Connect GitLab with read_api to check security reports on recent merge-request pipelines.", size: 11, color: .secondaryLabelColor, lines: 3)
            ], spacing: 9)
            stylePanel(securityPanel)
            fillArrangedViewsToWidth(of: securityPanel)
            let gitLabColumn = vertical([empty, authoredPanel, securityPanel], spacing: 14)
            return makeReviewColumns(top: top, gitLab: gitLabColumn, gitHub: makeGitHubReviewPanel())
        }
        reviewStatus.stringValue = NetworkAccessPolicy.isOfflineOnly
            ? "Offline mode is on. GitLab requests are paused; queue rows are not cached for offline display.\(offlineSourceDetail(GitLabConnection.lastReviewQueueSuccess))"
            : GitLabConnection.lastReviewQueueSuccess.map {
                "Refreshing from GitLab · last successful sync \($0.formatted(date: .abbreviated, time: .shortened)) · review content isn’t cached locally"
            } ?? "Fetching review requests from GitLab for the first time…"
        let securityCheck = button("Check reports", action: #selector(checkGitLabSecurity))
        gitLabSecurityCheckButton = securityCheck
        securityCheck.isEnabled = GitLabConnection.account != nil && !isRefreshingGitLabSecurity && !NetworkAccessPolicy.isOfflineOnly
        let securityHeader = horizontal([label("Pipeline security", size: 15, weight: .semibold, color: .labelColor), NSView(), securityCheck], spacing: 8)
        if NetworkAccessPolicy.isOfflineOnly {
            securityStatus.stringValue = "Offline mode is on. GitLab security-report requests are paused."
            securityStatus.textColor = .systemOrange
        }
        let securityPanel = vertical([securityHeader, securityStatus, securityRows], spacing: 9)
        stylePanel(securityPanel)
        fillArrangedViewsToWidth(of: securityPanel)
        authoredMRStatus.stringValue = NetworkAccessPolicy.isOfflineOnly
            ? "Offline mode is on. Authored-MR checks are paused; rows are not cached for offline display.\(offlineSourceDetail(GitLabConnection.lastReviewQueueSuccess))"
            : "Loading the latest comments on your open MRs…"
        if NetworkAccessPolicy.isOfflineOnly {
            reviewStatus.textColor = .systemOrange
            authoredMRStatus.textColor = .systemOrange
        }
        let reviewQueuePanel = vertical([reviewStatus, reviewRows], spacing: 9)
        stylePanel(reviewQueuePanel)
        fillArrangedViewsToWidth(of: reviewQueuePanel)
        let gitLabColumn = vertical([reviewQueuePanel, authoredPanel, securityPanel], spacing: 14)
        if !NetworkAccessPolicy.isOfflineOnly { refreshGitLabReviews() }
        return makeReviewColumns(top: top, gitLab: gitLabColumn, gitHub: makeGitHubReviewPanel())
    }

    private func makeReviewColumns(top: NSView, gitLab: NSView, gitHub: NSView) -> NSView {
        for view in [gitLab, gitHub] {
            if let stack = view as? NSStackView { fillArrangedViewsToWidth(of: stack) }
        }
        let columns = horizontal([gitLab, gitHub], spacing: 14)
        columns.alignment = .top
        columns.distribution = .fillEqually
        reviewColumnsStack = columns
        reviewColumnWidthConstraints = columns.arrangedSubviews.map { $0.widthAnchor.constraint(equalTo: columns.widthAnchor) }
        updateReviewColumnLayout(for: scrollView.contentView.bounds.width)
        let page = vertical([top, columns], spacing: 15)
        fillArrangedViewsToWidth(of: page)
        return page
    }

    private func makeGitHubReviewPanel() -> NSView {
        githubReviewStatus = bodyLabel("", size: 11, color: .secondaryLabelColor, lines: 3)
        githubReviewRows = vertical([], spacing: 8)
        let refresh = button("Refresh", action: #selector(refreshGitHubReviews))
        githubReviewRefreshButton = refresh
        refresh.isEnabled = GitHubConnection.isConnected && !NetworkAccessPolicy.isOfflineOnly
        let header = horizontal([label("GitHub · review requests", size: 15, weight: .semibold, color: .labelColor), NSView(), refresh], spacing: 8)
        if NetworkAccessPolicy.isOfflineOnly {
            githubReviewStatus?.stringValue = "Offline mode is on. GitHub requests are paused; queue rows are not cached for offline display.\(offlineSourceDetail(GitHubConnection.lastSuccess))"
            githubReviewStatus?.textColor = .systemOrange
        } else if GitHubConnection.isConnected {
            githubReviewStatus?.stringValue = GitHubConnection.lastSuccess.map {
                "Loading review requests · last successful sync \($0.formatted(date: .abbreviated, time: .shortened))."
            } ?? "Loading review requests for you and your teams from GitHub."
        } else {
            githubReviewStatus?.stringValue = "GitHub is disconnected. Connect a fine-grained token in Connections to load requests for you or a team you belong to."
        }
        var requestedPanelViews: [NSView] = [header, githubReviewStatus!, githubReviewRows!]
        if !GitHubConnection.isConnected && !NetworkAccessPolicy.isOfflineOnly {
            requestedPanelViews.append(button("Set up GitHub", action: #selector(openConnections)))
        }
        let requestedPanel = vertical(requestedPanelViews, spacing: 9)
        stylePanel(requestedPanel)
        fillArrangedViewsToWidth(of: requestedPanel)
        let authoredInitialStatus: String
        if NetworkAccessPolicy.isOfflineOnly {
            authoredInitialStatus = "Offline mode is on. GitHub authored-PR checks are paused; rows are not cached for offline display.\(offlineSourceDetail(GitHubConnection.lastSuccess))"
        } else if GitHubConnection.isConnected {
            authoredInitialStatus = GitHubConnection.lastSuccess.map {
                "Loading your open-PR review and comment metadata · last successful check \($0.formatted(date: .abbreviated, time: .shortened))."
            } ?? "Loading review and comment metadata for your open pull requests."
        } else {
            authoredInitialStatus = "Connect GitHub in Connections to check your open PRs. Comment and review text is never displayed or retained."
        }
        githubAuthoredActivityStatus = bodyLabel(authoredInitialStatus, size: 11, color: NetworkAccessPolicy.isOfflineOnly ? .systemOrange : .secondaryLabelColor, lines: 3)
        githubAuthoredActivityRows = vertical([], spacing: 8)
        let authoredPanel = makePanel(title: "Your open PRs · reviews and comments", symbol: "text.bubble")
        authoredPanel.addArrangedSubview(githubAuthoredActivityStatus!)
        authoredPanel.addArrangedSubview(githubAuthoredActivityRows!)
        fillWidth(githubAuthoredActivityStatus!, to: authoredPanel)
        fillWidth(githubAuthoredActivityRows!, to: authoredPanel)
        if GitHubConnection.isConnected && !NetworkAccessPolicy.isOfflineOnly { refreshGitHubReviews() }
        let stack = vertical([requestedPanel, authoredPanel], spacing: 14)
        fillArrangedViewsToWidth(of: stack)
        return stack
    }

    @objc private func connectGitHub() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            githubConnectionStatus?.stringValue = "Offline mode is on. GitHub connection is paused."
            githubConnectionStatus?.textColor = .systemOrange
            return
        }
        guard let field = githubTokenField else { return }
        let token = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { githubConnectionStatus?.stringValue = "Enter a GitHub token."; githubConnectionStatus?.textColor = .systemRed; return }
        githubConnectionStatus?.stringValue = "Verifying token and loading review requests…"
        githubConnectionStatus?.textColor = .secondaryLabelColor
        Task {
            do {
                let queue = try await GitHubConnection.connect(token: token)
                await MainActor.run {
                    self.githubTokenField?.stringValue = ""
                    self.pendingGitHubQueue = queue
                    self.updateSourceSummary()
                    self.show(page: .reviews)
                }
            } catch {
                await MainActor.run {
                    self.githubConnectionStatus?.stringValue = error.localizedDescription
                    self.githubConnectionStatus?.textColor = .systemRed
                }
            }
        }
    }

    private func updateGitHubReviewRefreshButton() {
        githubReviewRefreshButton?.title = isRefreshingGitHubReviews ? "Refreshing…" : "Refresh"
        githubReviewRefreshButton?.isEnabled = GitHubConnection.isConnected && !isRefreshingGitHubReviews && !NetworkAccessPolicy.isOfflineOnly
    }

    @objc private func refreshGitHubReviews() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            githubReviewStatus?.stringValue = "Offline mode is on. GitHub requests are paused."
            githubReviewStatus?.textColor = .systemOrange
            updateGitHubReviewRefreshButton()
            return
        }
        guard !isRefreshingGitHubReviews,
              let status = githubReviewStatus,
              let rows = githubReviewRows,
              GitHubConnection.isConnected else { return }
        isRefreshingGitHubReviews = true
        githubReviewRefreshButton?.isEnabled = false
        status.stringValue = "Refreshing review requests for you and your teams from GitHub…"
        status.textColor = .secondaryLabelColor
        githubAuthoredActivityStatus?.stringValue = "Refreshing your open-PR comment metadata… Existing rows remain from the previous check until this finishes."
        githubAuthoredActivityStatus?.textColor = .secondaryLabelColor
        Task {
            do {
                let queue: GitHubReviewQueue
                if let pending = self.pendingGitHubQueue {
                    queue = pending
                    self.pendingGitHubQueue = nil
                } else {
                    queue = try await GitHubConnection.refresh()
                }
                await MainActor.run {
                    self.isRefreshingGitHubReviews = false
                    guard queue.connectionRevision == GitHubConnection.currentRevision else { self.githubReviewRefreshButton?.isEnabled = GitHubConnection.isConnected; return }
                    self.latestGitHubQueue = queue
                    self.githubReviewRefreshButton?.isEnabled = GitHubConnection.isConnected
                    rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
                    switch queue.pagination {
                    case .complete(let pages):
                        status.stringValue = "Updated just now · \(queue.items.count) review request for you or your teams\(queue.items.count == 1 ? "" : "s") · \(pages) page(s)\(queue.hasIncompleteSearch ? " · GitHub search marked results incomplete" : "")."
                        status.textColor = queue.hasIncompleteSearch ? .systemOrange : .secondaryLabelColor
                    case .partial(let reason):
                        status.stringValue = "Updated just now · \(queue.items.count) review requests for you or your teams · \(reason)"
                        status.textColor = .systemOrange
                    }
                    self.renderGitHubAuthoredActivity(queue.authoredPRActivity)
                    if queue.items.isEmpty {
                        rows.addArrangedSubview(self.bodyLabel("No open pull requests currently request your review directly or through a team you belong to.", size: 12, color: .secondaryLabelColor, lines: 2))
                    }
                    for item in queue.items {
                        let repository = item.repository ?? "Repository unavailable"
                        let title = self.label(item.title, size: 12, weight: .semibold, color: .labelColor)
                        title.maximumNumberOfLines = 2
                        let meta = self.label("\(repository) #\(item.number) · @\(item.author.login) · Updated \(self.formattedGitLabDate(item.updatedAt))", size: 10, weight: .regular, color: .secondaryLabelColor)
                        meta.maximumNumberOfLines = 2
                        let open = self.button("Open", action: #selector(self.openGitHubPR(_:)))
                        open.identifier = NSUserInterfaceItemIdentifier(item.trustedHTMLURL?.absoluteString ?? "")
                        var rowItems: [NSView] = [self.vertical([title, meta], spacing: 4), NSView()]
                        if let suggestion = GitHubTaskSuggester.suggestion(for: GitHubReviewTaskSignal(
                            repository: repository,
                            number: item.number,
                            title: item.title,
                            author: item.author.login,
                            updatedAt: item.updatedAt,
                            evidenceURL: item.trustedHTMLURL
                        )) {
                            if let existing = try? self.dailyTaskStore.task(sourceKey: suggestion.sourceKey) {
                                let stateTitle: String
                                switch existing.state {
                                case .open: stateTitle = "In Today"
                                case .completed: stateTitle = "Done"
                                case .dismissed: stateTitle = "Dismissed"
                                }
                                let stateButton = self.button(stateTitle, action: #selector(self.addGitHubTaskSuggestion(_:)))
                                stateButton.isEnabled = false
                                rowItems.append(stateButton)
                            } else {
                                let suggestionID = UUID()
                                let add = self.button("Add Today", action: #selector(self.addGitHubTaskSuggestion(_:)))
                                add.identifier = NSUserInterfaceItemIdentifier(suggestionID.uuidString)
                                self.pendingGitHubTaskSuggestions[suggestionID] = suggestion
                                rowItems.append(add)
                            }
                        }
                        rowItems.append(open)
                        let row = self.horizontal(rowItems, spacing: 8)
                        self.stylePanel(row)
                        rows.addArrangedSubview(row)
                    }
                    self.updateSourceSummary()
                }
            } catch {
                await MainActor.run {
                    self.isRefreshingGitHubReviews = false
                    self.githubReviewRefreshButton?.isEnabled = GitHubConnection.isConnected
                    status.stringValue = "Refresh unavailable: \(error.localizedDescription) · last success \(GitHubConnection.lastSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "none")."
                    status.textColor = .systemRed
                    self.githubAuthoredActivityStatus?.stringValue = "Refresh unavailable · showing previous comment metadata from \(GitHubConnection.lastSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "no successful check") (stale)."
                    self.githubAuthoredActivityStatus?.textColor = .systemOrange
                }
            }
        }
    }

    private func renderGitHubAuthoredActivity(_ result: GitHubAuthoredPRActivityResult) {
        guard let status = githubAuthoredActivityStatus, let rows = githubAuthoredActivityRows else { return }
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        pendingGitHubAuthoredTaskSuggestions.removeAll()
        if let reason = result.unavailableReason {
            status.stringValue = "Unavailable · \(reason)"
            status.textColor = .systemOrange
            return
        }
        let activityIsPartial = result.isPartial || result.entries.contains(where: \.isPartial)
        status.stringValue = activityIsPartial
            ? "Showing latest review/comment metadata for up to 10 of your open PRs · partial; an activity list reached its safety cap."
            : "Checked up to 10 of your open PRs · review and comment text is not displayed or retained."
        status.textColor = activityIsPartial ? .systemOrange : .secondaryLabelColor
        if result.entries.isEmpty {
            rows.addArrangedSubview(bodyLabel("No open pull requests were found for this account.", size: 12, color: .secondaryLabelColor, lines: 2))
            return
        }
        for entry in result.entries {
            let repository = entry.request.repository ?? "Repository unavailable"
            let title = label(entry.request.title, size: 12, weight: .semibold, color: .labelColor)
            title.maximumNumberOfLines = 2
            var activityParts: [String] = []
            if let review = entry.latestReview {
                let reviewLabel = entry.reviewListIsPartial ? "Latest returned review" : "Latest review"
                activityParts.append("\(reviewLabel) · \(review.displayText) · @\(review.author)\(review.isBot ? " · bot" : "") · \(review.submittedAt.formatted(date: .abbreviated, time: .shortened))")
            }
            if let comment = entry.latestComment {
                activityParts.append("Latest comment · @\(comment.author)\(comment.isBot ? " · bot" : "") · \(comment.updatedAt.formatted(date: .abbreviated, time: .shortened))")
            }
            if let checkRuns = entry.checkRuns {
                activityParts.append("Checks · \(checkRuns.statusLine())")
            } else if let reason = entry.checksUnavailableReason {
                activityParts.append("Checks unavailable · \(reason)")
            } else if GitHubConnection.checksEnabled {
                activityParts.append("Checks · not loaded in this result")
            }
            if activityParts.isEmpty {
                activityParts.append(entry.unavailableReason.map { "Activity unavailable · \($0)" } ?? "No review or comment activity found in the checked range")
            } else if let reason = entry.unavailableReason {
                activityParts.append("Some activity unavailable · \(reason)")
            }
            if entry.isPartial { activityParts.append("Activity list partial") }
            let meta = bodyLabel("\(repository) #\(entry.request.number) · @\(entry.request.author.login) · Updated \(formattedGitLabDate(entry.request.updatedAt))\n\(activityParts.joined(separator: "\n"))", size: 10, color: entry.unavailableReason == nil && entry.checksUnavailableReason == nil && !entry.isPartial ? .secondaryLabelColor : .systemOrange, lines: 6)
            var sourceActions: [NSView] = [NSView()]
            if let url = entry.request.trustedHTMLURL, let sensei = senseiReviewButton(for: url) { sourceActions.append(sensei) }
            let open = button("Open", action: #selector(openGitHubPR(_:)))
            open.identifier = NSUserInterfaceItemIdentifier(entry.request.trustedHTMLURL?.absoluteString ?? "")
            sourceActions.append(open)
            let taskActions = horizontal([NSView()], spacing: 6)
            for suggestion in GitHubAuthoredPRTaskSuggester.suggestions(for: entry) {
                let add: NSButton
                if let existing = try? dailyTaskStore.task(sourceKey: suggestion.sourceKey) {
                    let stateTitle = switch existing.state {
                    case .open: "In Today"
                    case .completed: "Done"
                    case .dismissed: "Dismissed"
                    }
                    add = button(stateTitle, action: #selector(addGitHubAuthoredTaskSuggestion(_:)))
                    add.isEnabled = false
                } else {
                    add = button("Add Today", action: #selector(addGitHubAuthoredTaskSuggestion(_:)))
                }
                let id = UUID()
                add.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
                pendingGitHubAuthoredTaskSuggestions[id] = suggestion
                taskActions.addArrangedSubview(add)
            }
            let row = vertical([horizontal([vertical([title, meta], spacing: 4), horizontal(sourceActions, spacing: 6)], spacing: 8), taskActions], spacing: 5)
            stylePanel(row)
            rows.addArrangedSubview(row)
        }
    }

    @objc private func openGitHubPR(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let url = URL(string: raw), url.scheme == "https", url.host == "github.com" else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func addGitHubTaskSuggestion(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let id = UUID(uuidString: raw),
              let suggestion = pendingGitHubTaskSuggestions[id] else { return }
        do {
            _ = try dailyTaskStore.addSuggestion(suggestion)
            pendingGitHubTaskSuggestions.removeValue(forKey: id)
            show(page: .overview)
        } catch { presentTaskError(error) }
    }

    @objc private func addGitHubAuthoredTaskSuggestion(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let id = UUID(uuidString: raw),
              let suggestion = pendingGitHubAuthoredTaskSuggestions[id] else { return }
        do {
            let result = try dailyTaskStore.addSuggestion(suggestion)
            sender.title = result.inserted ? "In Today" : "Already added"
            sender.isEnabled = false
            presentTaskNotice(result.inserted ? "Added the GitHub comment follow-up to Today." : "This GitHub comment is already in Today.")
        } catch { presentTaskError(error) }
    }

    @objc private func disconnectGitHub() {
        do { try GitHubConnection.disconnect(); updateSourceSummary(); show(page: .connections) }
        catch { githubConnectionStatus?.stringValue = error.localizedDescription }
    }

    private func makeOnCall() -> NSView {
        rootlyOnCallStatus = bodyLabel(RootlyConnector.identity == nil ? "Not connected. Connect Rootly to load your current and upcoming shifts." : "Choose a schedule in Connections to load your shifts.", size: 12, color: .secondaryLabelColor, lines: 2)
        slackOnCallStatus = bodyLabel(SlackConnector.identity == nil ? "Not connected. Connect Slack to check your selected on-call group." : "Choose an on-call user group in Connections.", size: 12, color: .secondaryLabelColor, lines: 2)
        onCallComparison = bodyLabel("No cross-check available yet.", size: 12, color: .secondaryLabelColor, lines: 3)
        let rootlyCard = makePanel(title: "Rootly schedule", symbol: "calendar.badge.clock")
        addText("Your identity: \(RootlyConnector.identity?.name ?? "not connected")", to: rootlyCard, size: 12, color: .secondaryLabelColor)
        rootlyCard.addArrangedSubview(rootlyOnCallStatus)
        fillWidth(rootlyOnCallStatus, to: rootlyCard)
        if RootlyConnector.identity == nil { rootlyCard.addArrangedSubview(button("Connect Rootly", action: #selector(openConnections))) }
        let slackCard = makePanel(title: "Slack user group", symbol: "person.3")
        addText("\(SlackConnector.identity.map { "@\($0.userName) · \($0.teamName)" } ?? "Not connected") · \(SlackConnector.selectedGroup?.name ?? "No group selected")", to: slackCard, size: 12, color: .secondaryLabelColor)
        slackCard.addArrangedSubview(slackOnCallStatus)
        fillWidth(slackOnCallStatus, to: slackCard)
        if SlackConnector.identity == nil { slackCard.addArrangedSubview(button("Connect Slack", action: #selector(openConnections))) }
        let sourceCards = horizontal([rootlyCard, slackCard], spacing: 14)
        sourceCards.distribution = .fillEqually
        let comparisonCard = makePanel(title: "Source comparison", symbol: "arrow.left.arrow.right")
        addText("Rootly is the schedule source. Slack membership is checked against its linked user group; mismatches stay visible.", to: comparisonCard, size: 12, color: .secondaryLabelColor)
        comparisonCard.addArrangedSubview(onCallComparison)
        fillWidth(onCallComparison, to: comparisonCard)
        onCallShiftRows = vertical([], spacing: 9)
        let shiftsPanel = makePanel(title: "Your shifts · next 30 days", symbol: "clock")
        if RootlyConnector.identity == nil {
            onCallShiftRows.addArrangedSubview(bodyLabel("Connect Rootly to see upcoming shifts.", size: 12, color: .secondaryLabelColor, lines: 2))
        }
        shiftsPanel.addArrangedSubview(onCallShiftRows)
        fillWidth(onCallShiftRows, to: shiftsPanel)
        let incidentsPanel = makePanel(title: "Active incidents", symbol: "exclamationmark.triangle")
        rootlyIncidentStatus = bodyLabel(
            NetworkAccessPolicy.isOfflineOnly ? "Offline mode is on. Rootly incident requests are paused." : (RootlyConnector.isActiveIncidentOptIn ? "Waiting for refresh…" : "Incident context is off. Enable it in Connections to fetch active incident metadata."),
            size: 11, color: NetworkAccessPolicy.isOfflineOnly ? .systemOrange : .secondaryLabelColor, lines: 2
        )
        incidentsPanel.addArrangedSubview(rootlyIncidentStatus!)
        rootlyIncidentRows = vertical([], spacing: 11)
        incidentsPanel.addArrangedSubview(rootlyIncidentRows!)
        fillWidth(rootlyIncidentRows!, to: incidentsPanel)
        renderRootlyIncidents(RootlyConnector.currentActiveIncidents)
        let refresh = button("Refresh on-call data", action: #selector(refreshOnCallData))
        onCallRefreshButton = refresh
        refresh.isEnabled = (RootlyConnector.identity != nil || SlackConnector.identity != nil) && !NetworkAccessPolicy.isOfflineOnly
        let stack = vertical([sourceCards, comparisonCard, horizontal([label("Upcoming shifts", size: 16, weight: .semibold, color: .labelColor), NSView(), refresh], spacing: 8), shiftsPanel, incidentsPanel], spacing: 16)
        if NetworkAccessPolicy.isOfflineOnly {
            rootlyOnCallStatus.stringValue = "Offline mode is on. Rootly shift requests are paused."
            slackOnCallStatus.stringValue = "Offline mode is on. Slack membership requests are paused."
            onCallComparison.stringValue = "Source comparison is paused while offline."
        } else {
            refreshOnCallData()
        }
        return stack
    }

    @objc private func refreshOnCallData() {
        guard rootlyOnCallStatus != nil else { return }
        guard !NetworkAccessPolicy.isOfflineOnly else {
            rootlyOnCallStatus.stringValue = "Offline mode is on. Rootly shift requests are paused."
            slackOnCallStatus.stringValue = "Offline mode is on. Slack membership requests are paused."
            onCallComparison.stringValue = "Source comparison is paused while offline."
            updateOnCallRefreshButton()
            return
        }
        refreshRootlyIncidents()
        if RootlyConnector.identity != nil, RootlyConnector.selectedSchedule != nil, !isRefreshingRootlyShifts {
            isRefreshingRootlyShifts = true
            updateOnCallRefreshButton()
            rootlyOnCallStatus.stringValue = "Refreshing your Rootly shifts…"
            let expectedScope = RootlyConnector.shiftScope
            Task {
                do {
                    let shifts = try await RootlyConnector.loadMyShifts()
                    await MainActor.run {
                        guard expectedScope == RootlyConnector.shiftScope else { self.isRefreshingRootlyShifts = false; self.updateOnCallRefreshButton(); return }
                        self.loadedOnCallShifts = shifts
                        let checkedAt = RootlyConnector.lastShiftSuccess?.formatted(date: .abbreviated, time: .shortened) ?? Date().formatted(date: .abbreviated, time: .shortened)
                        self.rootlyOnCallStatus.stringValue = "\(self.rootlyStatusText(for: shifts)) · refreshed \(checkedAt)"
                        self.rootlyOnCallStatus.textColor = .labelColor
                        self.renderOnCallShifts(shifts)
                        self.updateOnCallComparison()
                        self.isRefreshingRootlyShifts = false
                        self.updateOnCallRefreshButton()
                        self.updateSourceSummary()
                    }
                } catch {
                    await MainActor.run {
                        self.rootlyOnCallStatus.stringValue = "\(error.localizedDescription)\(self.lastSourceSuccessDetail(RootlyConnector.lastShiftSuccess))"
                        self.rootlyOnCallStatus.textColor = .systemRed
                        self.isRefreshingRootlyShifts = false
                        self.updateOnCallRefreshButton()
                        self.updateSourceSummary()
                    }
                }
            }
        } else if RootlyConnector.identity != nil {
            rootlyOnCallStatus.stringValue = "Choose a Rootly schedule in Connections to load your shifts."
        }

        if SlackConnector.identity != nil, SlackConnector.selectedGroup != nil, !isRefreshingSlackMembership {
            isRefreshingSlackMembership = true
            updateOnCallRefreshButton()
            updateSlackMembershipCheckButton()
            slackOnCallStatus.stringValue = "Checking your membership in the selected Slack group…"
            let expectedScope = SlackConnector.membershipScope
            Task {
                do {
                    let isMember = try await SlackConnector.isCurrentUserInSelectedGroup()
                    await MainActor.run {
                        guard expectedScope == SlackConnector.membershipScope else { self.isRefreshingSlackMembership = false; self.updateSlackMembershipCheckButton(); return }
                        self.slackGroupMembership = isMember
                        let outcome = isMember ? "Your Slack account is listed in this group." : "Your Slack account is not listed in this group."
                        let checkedAt = SlackConnector.lastMembershipSuccess?.formatted(date: .abbreviated, time: .shortened) ?? Date().formatted(date: .abbreviated, time: .shortened)
                        self.slackOnCallStatus.stringValue = "\(outcome) · refreshed \(checkedAt)"
                        self.slackOnCallStatus.textColor = isMember ? .systemGreen : .secondaryLabelColor
                        self.updateOnCallComparison()
                        self.isRefreshingSlackMembership = false
                        self.updateOnCallRefreshButton()
                        self.updateSlackMembershipCheckButton()
                        self.updateSourceSummary()
                    }
                } catch {
                    await MainActor.run {
                        self.slackOnCallStatus.stringValue = "\(error.localizedDescription)\(self.lastSourceSuccessDetail(SlackConnector.lastMembershipSuccess))"
                        self.slackOnCallStatus.textColor = .systemRed
                        self.isRefreshingSlackMembership = false
                        self.updateOnCallRefreshButton()
                        self.updateSlackMembershipCheckButton()
                        self.updateSourceSummary()
                    }
                }
            }
        } else if SlackConnector.identity != nil {
            slackOnCallStatus.stringValue = "Choose an on-call group in Connections to check membership."
        }
    }

    private func updateOnCallRefreshButton() {
        let isRefreshing = isRefreshingRootlyShifts || isRefreshingRootlyIncidents || isRefreshingSlackMembership
        onCallRefreshButton?.title = isRefreshing ? "Refreshing…" : "Refresh on-call data"
        onCallRefreshButton?.isEnabled = !isRefreshing && !NetworkAccessPolicy.isOfflineOnly && (RootlyConnector.identity != nil || SlackConnector.identity != nil)
        publishNativeSnapshot()
    }

    private func updateSlackMembershipCheckButton() {
        slackMembershipCheckButton?.title = isRefreshingSlackMembership ? "Checking…" : "Check membership"
        slackMembershipCheckButton?.isEnabled = !isRefreshingSlackMembership && SlackConnector.identity != nil && SlackConnector.selectedGroup != nil && !NetworkAccessPolicy.isOfflineOnly
    }

    private func lastSourceSuccessDetail(_ date: Date?) -> String {
        guard let date else { return " No successful check is recorded; no prior result is available." }
        let time = date.formatted(date: .abbreviated, time: .shortened)
        let stale = SourceFreshness.isStale(lastSuccess: date, staleAfter: 15 * 60)
        return stale
            ? " Last successful check: \(time); this source may be stale. Any rows still shown are from the current session."
            : " Last successful check: \(time). Any rows still shown are from the current session."
    }

    private func offlineSourceDetail(_ date: Date?) -> String {
        guard let date else { return " No successful check is recorded." }
        let time = date.formatted(date: .abbreviated, time: .shortened)
        return SourceFreshness.isStale(lastSuccess: date, staleAfter: 15 * 60)
            ? " Last successful check: \(time); that result is stale."
            : " Last successful check: \(time)."
    }

    private func slackMentionSuccessDetail() -> String {
        guard let date = SlackConnector.lastMentionSuccess else { return " No successful mention check is recorded." }
        let time = date.formatted(date: .abbreviated, time: .shortened)
        let stale = SlackSignalFreshness.isStale(lastSuccess: date)
        return " Last successful mention check: \(time)\(stale ? "; this source is stale." : ".") Mention results are held in memory only and are not restored after relaunch."
    }

    private func rootlyStatusText(for shifts: [RootlyShift]) -> String {
        let now = Date()
        let active = shifts.first { (parseTimestamp($0.startsAt) ?? .distantPast) <= now && (parseTimestamp($0.endsAt) ?? .distantPast) > now }
        if active != nil { return "Rootly says you are on call now. Verify the Slack group cross-check below." }
        if let next = shifts.first(where: { (parseTimestamp($0.startsAt) ?? .distantPast) > now }) {
            return "Not on call now in the selected schedule. Next shift starts \(formatTimestamp(next.startsAt))."
        }
        return shifts.isEmpty ? "No shifts for you in this schedule in the next 30 days." : "Loaded \(shifts.count) shifts from Rootly."
    }

    private func renderOnCallShifts(_ shifts: [RootlyShift]) {
        onCallShiftRows.arrangedSubviews.forEach { onCallShiftRows.removeArrangedSubview($0); $0.removeFromSuperview() }
        if shifts.isEmpty {
            onCallShiftRows.addArrangedSubview(label("No shifts found for your Rootly identity in the selected schedule.", size: 12, weight: .regular, color: .secondaryLabelColor))
            return
        }
        for shift in shifts {
            let current = (parseTimestamp(shift.startsAt) ?? .distantPast) <= Date() && (parseTimestamp(shift.endsAt) ?? .distantPast) > Date()
            let row = horizontal([
                label(current ? "ON NOW" : (shift.isOverride ? "OVERRIDE" : "SHIFT"), size: 9, weight: .bold, color: current ? .systemGreen : .secondaryLabelColor),
                vertical([label(formatTimestamp(shift.startsAt), size: 12, weight: .medium, color: .labelColor), label("Until \(formatTimestamp(shift.endsAt))", size: 10, weight: .regular, color: .secondaryLabelColor)], spacing: 3),
                NSView()
            ], spacing: 12)
            stylePanel(row)
            onCallShiftRows.addArrangedSubview(row)
        }
    }

    private func updateOnCallComparison() {
        onCallComparison.textColor = .secondaryLabelColor
        guard let schedule = RootlyConnector.selectedSchedule else { onCallComparison.stringValue = "Choose a Rootly schedule and a Slack group to compare."; return }
        guard let slack = SlackConnector.selectedGroup else { onCallComparison.stringValue = "No Slack group selected; membership comparison is unavailable."; return }
        guard let mappedGroupID = schedule.slackGroupID else { onCallComparison.stringValue = "Rootly schedule has no Slack user group mapping. Membership is shown separately."; return }
        guard mappedGroupID == slack.id else { onCallComparison.stringValue = "Mismatch: Rootly maps this schedule to \(schedule.slackGroupName ?? mappedGroupID), but Work Hub is checking \(slack.name)."; onCallComparison.textColor = .systemOrange; return }
        guard let slackGroupMembership else { onCallComparison.stringValue = "Rootly and Slack group IDs match. Refresh to check membership."; return }
        guard !needsSourceRefresh(RootlyConnector.lastShiftSuccess), !needsSourceRefresh(SlackConnector.lastMembershipSuccess) else {
            onCallComparison.stringValue = "The schedule and Slack group are linked. Refresh both sources before comparing current duty and membership."
            return
        }
        let now = Date()
        let active = loadedOnCallShifts.contains { shift in
            guard shift.scheduleID == schedule.id, let start = parseTimestamp(shift.startsAt), let end = parseTimestamp(shift.endsAt) else { return false }
            return start <= now && now < end
        }
        let assessment = OnCallMembershipComparison.assess(activeShiftConfirmed: active, isSlackMember: slackGroupMembership)
        onCallComparison.stringValue = assessment.message
        onCallComparison.textColor = assessment == .currentShiftMissingMembership ? .systemOrange : (assessment == .currentShiftMatches ? .systemGreen : .secondaryLabelColor)
    }

    private func parseTimestamp(_ value: String) -> Date? {
        if let date = ISO8601DateFormatter().date(from: value) { return date }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value)
    }

    private func formatTimestamp(_ value: String) -> String {
        guard let date = parseTimestamp(value) else { return value }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    @objc private func connectGitLab() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            integrationStatus?.stringValue = "Offline mode is on. GitLab connection is paused."
            integrationStatus?.textColor = .systemOrange
            return
        }
        let host = gitLabHostField.stringValue
        let token = gitLabTokenField.stringValue
        guard !token.isEmpty else { integrationStatus.stringValue = "Enter a token with read_api access."; integrationStatus.textColor = .systemRed; return }
        integrationStatus.stringValue = "Verifying access with GitLab…"
        integrationStatus.textColor = .secondaryLabelColor
        Task {
            do {
                let account = try await GitLabConnection.connect(baseURL: host, token: token)
                await MainActor.run {
                    self.gitLabTokenField.stringValue = ""
                    self.integrationStatus.stringValue = "Connected as @\(account.username). Token stored in Keychain."
                    self.integrationStatus.textColor = .systemGreen
                    self.show(page: .reviews)
                }
            } catch {
                await MainActor.run {
                    self.integrationStatus.stringValue = error.localizedDescription
                    self.integrationStatus.textColor = .systemRed
                }
            }
        }
    }

    @objc private func disconnectGitLab() {
        do {
            try GitLabConnection.disconnect()
            latestReviewQueue = nil
            latestGitLabSecurityResults = nil
            latestGitLabSecurityDetail = nil
            show(page: .connections)
        }
        catch { integrationStatus?.stringValue = error.localizedDescription }
    }

    @objc private func openConnections() { show(page: .connections) }

    @objc private func refreshGitLabReviews() {
        guard GitLabConnection.account != nil else { return }
        guard !isRefreshingGitLabReviews else {
            reviewStatus.stringValue = "A GitLab review queue refresh is already running."
            return
        }
        isRefreshingGitLabReviews = true
        updateGitLabReviewRefreshButton()
        reviewStatus.stringValue = "Refreshing from GitLab…"
        reviewStatus.textColor = .secondaryLabelColor
        Task {
            do {
                let queue: GitLabReviewQueue
                if let pending = self.pendingGitLabQueue {
                    queue = pending
                    self.pendingGitLabQueue = nil
                } else {
                    queue = try await GitLabConnection.loadReviewQueue()
                }
                let items = queue.mergeRequests
                await MainActor.run {
                    guard queue.connectionRevision == GitLabConnection.currentRevision else { self.isRefreshingGitLabReviews = false; self.updateGitLabReviewRefreshButton(); return }
                    self.latestReviewQueue = queue
                    self.reviewRows.arrangedSubviews.forEach { self.reviewRows.removeArrangedSubview($0); $0.removeFromSuperview() }
                    self.renderAuthoredMRQueue(queue.authoredQueue)
                    let paginationIsComplete: Bool
                    if case .complete = queue.paginationStatus { paginationIsComplete = true }
                    else { paginationIsComplete = false }
                    self.reviewStatus.stringValue = "Updated just now · \(items.count) review requests for you or your teams · thread check for latest \(queue.inspectedCount). \(queue.paginationStatus.summary)"
                    self.reviewStatus.textColor = paginationIsComplete ? .secondaryLabelColor : .systemOrange
                    self.isRefreshingGitLabReviews = false
                    self.updateGitLabReviewRefreshButton()
                    self.updateSourceSummary()
                    self.pendingGitLabTaskSuggestions.removeAll()
                    if items.isEmpty {
                        self.reviewRows.addArrangedSubview(self.label("No open merge requests currently list you as a reviewer.", size: 13, weight: .regular, color: .secondaryLabelColor))
                    }
                    for item in items {
                        let title = self.label(item.title, size: 13, weight: .semibold, color: .labelColor)
                        title.maximumNumberOfLines = 2
                        var detail = "\(item.references?.full ?? "!\(item.iid)") · @\(item.author.username) · Updated \(self.formattedGitLabDate(item.updated_at))\(item.draft == true ? " · Draft" : "")"
                        var detailColor: NSColor = .secondaryLabelColor
                        switch queue.activityByMergeRequestID[item.id] {
                        case .authorReplied(let needsYourReply):
                            detail += needsYourReply ? " · Author replied — thread open" : " · Author replied"
                            detailColor = needsYourReply ? .systemOrange : .systemBlue
                        case .newComment(let username, let isBot):
                            let author = username.map { "@\($0)" } ?? (isBot ? "bot" : "another reviewer")
                            detail += isBot ? " · New bot comment from \(author)" : " · New comment from \(author)"
                            detailColor = isBot ? .systemPurple : .systemBlue
                        case .unavailable(let reason):
                            detail += " · Thread check unavailable (\(reason))"
                        case .quiet:
                            break
                        case nil where queue.inspectedCount < items.count:
                            detail += " · Thread status not checked"
                        case nil:
                            break
                        }
                        let meta = self.label(detail, size: 10, weight: .regular, color: detailColor)
                        meta.maximumNumberOfLines = 2
                        meta.lineBreakMode = .byWordWrapping
                        let pipeline = item.head_pipeline
                        let pipelineMeta = self.label(pipeline?.statusLine() ?? "Pipeline status unavailable", size: 10, weight: .medium, color: self.pipelineColor(pipeline?.tone))
                        pipelineMeta.maximumNumberOfLines = 1
                        pipelineMeta.lineBreakMode = .byTruncatingTail
                        let open = self.button("Open", action: #selector(self.openGitLabMR(_:)))
                        open.identifier = NSUserInterfaceItemIdentifier(item.web_url)
                        var actions: [NSView] = [NSView()]
                        if let url = URL(string: item.web_url), let sensei = self.senseiReviewButton(for: url) { actions.append(sensei) }
                        if let pipelineURL = pipeline?.web_url.flatMap(URL.init(string:)), GitLabConnection.isTrustedProviderURL(pipelineURL) {
                            let pipelineButton = self.button("Pipeline", action: #selector(self.openGitLabMR(_:)))
                            pipelineButton.identifier = NSUserInterfaceItemIdentifier(pipelineURL.absoluteString)
                            actions.append(pipelineButton)
                        }
                        actions.append(open)
                        let taskActions = horizontal([NSView()], spacing: 6)
                        let needsYourReply: Bool
                        if case .authorReplied(let needsReply) = queue.activityByMergeRequestID[item.id] {
                            needsYourReply = needsReply
                        } else {
                            needsYourReply = false
                        }
                        let pipelineAttention = GitLabPipelineAttentionPreferences.load()
                        if let baseURL = GitLabConnection.account.flatMap({ URL(string: $0.baseURL) }) {
                            let suggestions = GitLabTaskSuggester.suggestions(for: GitLabReviewSignal(
                            baseURL: baseURL,
                            mergeRequestID: item.id,
                            reference: item.references?.full ?? "!\(item.iid)",
                            title: item.title,
                            updatedAt: item.updated_at,
                            mergeRequestURL: URL(string: item.web_url),
                            needsYourReply: needsYourReply,
                            pipeline: pipeline
                            ), queuedAttentionAfter: pipelineAttention.queuedDelaySeconds, runningAttentionAfter: pipelineAttention.runningDurationSeconds)
                            for suggestion in suggestions {
                                if let existing = try? self.dailyTaskStore.task(sourceKey: suggestion.sourceKey) {
                                    let stateTitle: String
                                    switch existing.state {
                                    case .open: stateTitle = "In Today"
                                    case .completed: stateTitle = "Done"
                                    case .dismissed: stateTitle = "Dismissed"
                                    }
                                    let suggestionButton = self.button(stateTitle, action: #selector(self.addGitLabTaskSuggestion(_:)))
                                    suggestionButton.isEnabled = false
                                    taskActions.addArrangedSubview(suggestionButton)
                                } else {
                                    let suggestionID = UUID()
                                    let suggestionButton = self.button("Add Today", action: #selector(self.addGitLabTaskSuggestion(_:)))
                                    suggestionButton.identifier = NSUserInterfaceItemIdentifier(suggestionID.uuidString)
                                    self.pendingGitLabTaskSuggestions[suggestionID] = suggestion
                                    taskActions.addArrangedSubview(suggestionButton)
                                }
                            }
                        }
                        let details = self.vertical([title, meta, pipelineMeta], spacing: 5)
                        let row = self.vertical([details, self.horizontal(actions, spacing: 6), taskActions], spacing: 7)
                        taskActions.alignment = .centerY
                        self.stylePanel(row)
                        self.fillArrangedViewsToWidth(of: details)
                        self.fillArrangedViewsToWidth(of: row)
                        self.reviewRows.addArrangedSubview(row)
                        self.fillWidth(row, to: self.reviewRows)
                    }
                    self.fitPageToViewport()
                }
            } catch {
                await MainActor.run {
                    let lastSuccess = GitLabConnection.lastReviewQueueSuccess.map {
                        " Last successful sync: \($0.formatted(date: .abbreviated, time: .shortened)); review content isn’t cached locally."
                    } ?? " No successful queue sync is recorded on this Mac."
                    self.reviewStatus.stringValue = "Refresh failed: \(error.localizedDescription).\(lastSuccess)"
                    self.reviewStatus.textColor = .systemRed
                    self.isRefreshingGitLabReviews = false
                    self.updateGitLabReviewRefreshButton()
                    self.updateSourceSummary()
                }
            }
        }
    }

    private func updateGitLabReviewRefreshButton() {
        gitLabReviewRefreshButton?.title = isRefreshingGitLabReviews ? "Refreshing…" : "Refresh"
        gitLabReviewRefreshButton?.isEnabled = GitLabConnection.account != nil && !isRefreshingGitLabReviews
    }

    private func updateGitLabSecurityCheckButton() {
        gitLabSecurityCheckButton?.title = isRefreshingGitLabSecurity ? "Checking…" : "Check reports"
        gitLabSecurityCheckButton?.isEnabled = GitLabConnection.account != nil && latestReviewQueue != nil && !isRefreshingGitLabSecurity
    }

    @objc private func checkGitLabSecurity() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            securityStatus.stringValue = "Offline mode is on. GitLab security-report requests are paused."
            securityStatus.textColor = .systemOrange
            updateGitLabSecurityCheckButton()
            return
        }
        guard let queue = latestReviewQueue else {
            securityStatus.stringValue = "Refresh the review queue before checking pipeline reports."
            return
        }
        guard !isRefreshingGitLabSecurity else { return }
        isRefreshingGitLabSecurity = true
        updateGitLabSecurityCheckButton()
        securityRows.arrangedSubviews.forEach { securityRows.removeArrangedSubview($0); $0.removeFromSuperview() }
        securityStatus.stringValue = "Loading security findings from up to eight MR head pipelines…"
        securityStatus.textColor = .secondaryLabelColor
        Task {
            let pipelineSelection = GitLabConnection.pipelineSecurityCandidates(queue: queue)
            let candidates = pipelineSelection.items
            do {
                let results = try await GitLabConnection.loadPipelineSecurity(queue: queue)
                await MainActor.run {
                    self.isRefreshingGitLabSecurity = false
                    self.updateGitLabSecurityCheckButton()
                    guard !candidates.isEmpty else {
                        let authoredState = queue.authoredQueue.unavailableReason.map { " Authored MRs are unavailable: \($0)." }
                            ?? (queue.authoredQueue.hasMore ? " The authored MR list is partial." : "")
                        self.securityStatus.stringValue = "No MR head pipeline IDs are available in the returned assigned or authored MRs; security scan coverage cannot be checked.\(authoredState)"
                        self.securityStatus.textColor = .systemOrange
                        self.latestGitLabSecurityResults = []
                        self.latestGitLabSecurityDetail = self.securityStatus.stringValue
                        return
                    }
                    guard !results.isEmpty else {
                        self.securityStatus.stringValue = "Security report data is unavailable for these pipelines. Check GitLab plan, project role, and whether security scans ran. This is not a zero-findings result."
                        self.securityStatus.textColor = .systemOrange
                        self.latestGitLabSecurityResults = results
                        self.latestGitLabSecurityDetail = self.securityStatus.stringValue
                        return
                    }
                    let available = results.filter { $0.findings != nil }
                    let total = available.reduce(0) { $0 + ($1.findings?.count ?? 0) }
                    let unavailable = results.count - available.count
                    let partial = results.count < candidates.count || pipelineSelection.hasMore || results.contains(where: \.hasMore) || unavailable > 0
                    let authoredLimit = queue.authoredQueue.unavailableReason.map { " Authored MR reports may be missing: \($0)." }
                        ?? (queue.authoredQueue.hasMore ? " The authored MR list was partial." : "")
                    self.securityStatus.stringValue = "Reports: \(available.count) available, \(unavailable) unavailable · \(total) findings in returned pages\(partial ? " · candidate or report coverage is partial" : ""). Empty reports do not confirm scan coverage.\(authoredLimit)"
                    self.securityStatus.textColor = partial ? .systemOrange : .secondaryLabelColor
                    self.latestGitLabSecurityResults = results
                    self.latestGitLabSecurityDetail = self.securityStatus.stringValue
                    for result in results {
                        if let reason = result.unavailableReason {
                            let line = self.label("\(result.mergeRequest.references?.full ?? "!\(result.mergeRequest.iid)") · report unavailable: \(reason)", size: 11, weight: .regular, color: .systemOrange)
                            line.maximumNumberOfLines = 3
                            let row = self.horizontal([line, NSView()].compactMap { $0 } + (self.securityEvidenceButton(for: result.mergeRequest).map { [$0] } ?? []), spacing: 8)
                            self.securityRows.addArrangedSubview(row)
                            continue
                        }
                        guard let findings = result.findings else { continue }
                        if findings.isEmpty {
                            let line = self.label("\(result.mergeRequest.references?.full ?? "!\(result.mergeRequest.iid)") · no findings returned; scan coverage is unverified", size: 11, weight: .regular, color: .secondaryLabelColor)
                            let row = self.horizontal([line, NSView()] + (self.securityEvidenceButton(for: result.mergeRequest).map { [$0] } ?? []), spacing: 8)
                            self.securityRows.addArrangedSubview(row)
                            continue
                        }
                        for finding in findings {
                            let severity = finding.severity?.uppercased() ?? "SEVERITY UNAVAILABLE"
                            let scanner = finding.scanner?.name.map { " · \($0)" } ?? ""
                            let line = self.label("\(result.mergeRequest.references?.full ?? "!\(result.mergeRequest.iid)") · \(severity) · \(finding.title)\(scanner)", size: 11, weight: .medium, color: severity == "CRITICAL" || severity == "HIGH" ? .systemRed : .labelColor)
                            line.maximumNumberOfLines = 3
                            line.lineBreakMode = .byWordWrapping
                            let row = self.horizontal([line, NSView()] + (self.securityEvidenceButton(for: result.mergeRequest).map { [$0] } ?? []), spacing: 8)
                            self.securityRows.addArrangedSubview(row)
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    self.isRefreshingGitLabSecurity = false
                    self.updateGitLabSecurityCheckButton()
                    self.securityStatus.stringValue = "Security report unavailable: \(error.localizedDescription) This is not a zero-findings result."
                    self.securityStatus.textColor = .systemOrange
                    self.latestGitLabSecurityResults = nil
                    self.latestGitLabSecurityDetail = self.securityStatus.stringValue
                }
            }
        }
    }

    @objc private func openGitLabMR(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let url = URL(string: raw), GitLabConnection.isTrustedProviderURL(url) else { return }
        NSWorkspace.shared.open(url)
    }

    private func senseiReviewButton(for url: URL) -> NSButton? {
        guard SenseiReviewCommand.arguments(for: url) != nil,
              (url.host?.lowercased() == "github.com" || GitLabConnection.isTrustedProviderURL(url)) else { return nil }
        let review = button("Import Sensei findings…", action: #selector(runSenseiReview(_:)))
        review.identifier = NSUserInterfaceItemIdentifier(url.absoluteString)
        return review
    }

    @objc private func runSenseiReview(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let url = URL(string: raw),
              let item = nativeWorkflow.reviews.first(where: { $0.url == url }), item.sourceFresh else {
            nativeWorkflow.error = "Refresh the review before importing findings."; return
        }
        guard SenseiSnapshot.isCommit(item.version) else {
            nativeWorkflow.error = "A checked commit SHA is required for structured findings. This source currently exposes only an update timestamp; it cannot verify a Sensei snapshot."; return
        }
        let notice = makeWorkHubAlert()
        notice.messageText = "Import a Sensei review snapshot"
        notice.informativeText = "The audited Sensei CLI uses Codex/Claude and may automatically switch between them. A dry run prevents posting, not cloud processing. Work Hub will not launch that backend. Choose a schema-1 JSON snapshot you already created and explicitly want to review here. Only findings matching this exact URL and commit will be saved. Raw terminal output is not parsed as findings."
        notice.addButton(withTitle: "Choose snapshot…"); notice.addButton(withTitle: "Cancel")
        guard notice.runModal() == .alertFirstButtonReturn else { return }
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]; panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
            guard size <= 60_000 else { throw SenseiSnapshotError.invalid }
            let snapshot = try SenseiSnapshot.parse(Data(contentsOf: file), expectedURL: item.url, expectedHead: item.version)
            let review = makeWorkHubAlert(); review.messageText = "Save these findings for review?"
            review.informativeText = item.reference+"\nCommit: "+snapshot.diff_refs.head_sha+"\n"+String(snapshot.comments.count)+" findings"+(snapshot.test_summary == nil ? "" : " and a test coverage summary")+". These are tool suggestions, not verified defects. Each task or draft requires your review; nothing will be posted."
            review.addButton(withTitle: "Save local findings"); review.addButton(withTitle: "Cancel")
            guard review.runModal() == .alertFirstButtonReturn,
                  nativeWorkflow.reviews.contains(where: { $0.id == item.id && $0.version == item.version && $0.sourceFresh }) else { return }
            let output = String(decoding: try snapshot.encoded(), as: UTF8.self)
            nativeWorkflow.changeReview(item, action: "Imported exact-commit Sensei snapshot; findings unverified; nothing posted") { $0.reviewOutput = output; $0.reviewedVersion = item.version }
        } catch { nativeWorkflow.error = error.localizedDescription }
    }

    private func securityEvidenceButton(for item: GitLabMergeRequest) -> NSButton? {
        guard let pipelineURL = item.head_pipeline?.web_url.flatMap(URL.init(string:)),
              GitLabConnection.isTrustedProviderURL(pipelineURL) else { return nil }
        let open = button("Pipeline", action: #selector(openGitLabMR(_:)))
        open.identifier = NSUserInterfaceItemIdentifier(pipelineURL.absoluteString)
        return open
    }

    private func renderAuthoredMRQueue(_ queue: GitLabAuthoredMRQueue) {
        authoredMRRows.arrangedSubviews.forEach { authoredMRRows.removeArrangedSubview($0); $0.removeFromSuperview() }
        if let reason = queue.unavailableReason {
            authoredMRStatus.stringValue = "Your open MRs are unavailable: \(reason)"
            authoredMRStatus.textColor = .systemOrange
            return
        }
        let coverage = queue.hasMore ? " · showing the latest 25; more are available" : ""
        authoredMRStatus.stringValue = "\(queue.mergeRequests.count) open MRs · latest comments checked for \(queue.inspectedCount)\(coverage). Comment text is never shown."
        authoredMRStatus.textColor = queue.hasMore ? .systemOrange : .secondaryLabelColor
        pendingGitLabAuthoredTaskSuggestions.removeAll()
        if queue.mergeRequests.isEmpty {
            authoredMRRows.addArrangedSubview(label("No open merge requests authored by you.", size: 12, weight: .regular, color: .secondaryLabelColor))
            return
        }
        for item in queue.mergeRequests {
            let reference = item.references?.full ?? "!\(item.iid)"
            let title = label("\(reference) · \(item.title)", size: 12, weight: .semibold, color: .labelColor)
            title.maximumNumberOfLines = 2
            title.lineBreakMode = .byWordWrapping
            let activityLine: String
            var latestComment: GitLabRecentComment?
            switch queue.activityByMergeRequestID[item.id] {
            case .latestComment(let comment):
                latestComment = comment
                let who = comment.isFromSignedInUser ? "you" : (comment.username.map { "@\($0)" } ?? (comment.isBot ? "a bot" : "a user"))
                let kind = comment.isBot ? "bot" : (comment.isFromSignedInUser ? "your" : "human")
                activityLine = "Latest comment by \(who) · \(kind) · \(comment.createdAt.formatted(date: .abbreviated, time: .shortened))"
            case .noComments:
                activityLine = "No non-system comments found."
            case .unavailable(let reason):
                activityLine = "Comment check unavailable · \(reason)"
            case nil:
                activityLine = "Comment check not run · latest \(queue.inspectedCount) MRs only"
            }
            let detail = label(activityLine, size: 10, weight: .regular, color: activityLine.localizedCaseInsensitiveContains("unavailable") ? .systemOrange : .secondaryLabelColor)
            detail.maximumNumberOfLines = 2
            detail.lineBreakMode = .byWordWrapping
            let pipeline = item.head_pipeline
            let pipelineDetail = label(pipeline?.statusLine() ?? "Pipeline details not available in this list response", size: 10, weight: .medium, color: pipelineColor(pipeline?.tone))
            pipelineDetail.maximumNumberOfLines = 1
            pipelineDetail.lineBreakMode = .byTruncatingTail
            let actions = horizontal([NSView()], spacing: 6)
            if let comment = latestComment, !comment.isFromSignedInUser,
               let baseURL = GitLabConnection.account.flatMap({ URL(string: $0.baseURL) }),
               let suggestion = GitLabAuthoredMRTaskSuggester.commentSuggestion(
                baseURL: baseURL,
                mergeRequestID: item.id,
                reference: reference,
                comment: comment,
                mergeRequestURL: URL(string: item.web_url)
               ) {
                if let existing = try? dailyTaskStore.task(sourceKey: suggestion.sourceKey) {
                    let state = switch existing.state {
                    case .open: "In Today"
                    case .completed: "Done"
                    case .dismissed: "Dismissed"
                    }
                    let add = button(state, action: #selector(addGitLabAuthoredTaskSuggestion(_:)))
                    add.isEnabled = false
                    actions.addArrangedSubview(add)
                } else {
                    let suggestionID = UUID()
                    let add = button("Add Today", action: #selector(addGitLabAuthoredTaskSuggestion(_:)))
                    add.identifier = NSUserInterfaceItemIdentifier(suggestionID.uuidString)
                    pendingGitLabAuthoredTaskSuggestions[suggestionID] = suggestion
                    actions.addArrangedSubview(add)
                }
            }
            if let baseURL = GitLabConnection.account.flatMap({ URL(string: $0.baseURL) }) {
                let preferences = GitLabPipelineAttentionPreferences.load()
                let pipelineSuggestions = GitLabTaskSuggester.pipelineSuggestions(for: GitLabReviewSignal(
                    baseURL: baseURL,
                    mergeRequestID: item.id,
                    reference: reference,
                    title: item.title,
                    updatedAt: item.updated_at,
                    mergeRequestURL: URL(string: item.web_url),
                    needsYourReply: false,
                    pipeline: pipeline
                ), queuedAttentionAfter: preferences.queuedDelaySeconds, runningAttentionAfter: preferences.runningDurationSeconds)
                for suggestion in pipelineSuggestions {
                    if let existing = try? dailyTaskStore.task(sourceKey: suggestion.sourceKey) {
                        let state = switch existing.state {
                        case .open: "In Today"
                        case .completed: "Done"
                        case .dismissed: "Dismissed"
                        }
                        let add = button(state, action: #selector(addGitLabAuthoredTaskSuggestion(_:)))
                        add.isEnabled = false
                        actions.addArrangedSubview(add)
                    } else {
                        let suggestionID = UUID()
                        let add = button("Add pipeline to Today", action: #selector(addGitLabAuthoredTaskSuggestion(_:)))
                        add.identifier = NSUserInterfaceItemIdentifier(suggestionID.uuidString)
                        pendingGitLabAuthoredTaskSuggestions[suggestionID] = suggestion
                        actions.addArrangedSubview(add)
                    }
                }
            }
            if let pipelineURL = pipeline?.web_url.flatMap(URL.init(string:)), GitLabConnection.isTrustedProviderURL(pipelineURL) {
                let openPipeline = button("Pipeline", action: #selector(openGitLabMR(_:)))
                openPipeline.identifier = NSUserInterfaceItemIdentifier(pipelineURL.absoluteString)
                actions.addArrangedSubview(openPipeline)
            }
            let open = button("Open", action: #selector(openGitLabMR(_:)))
            open.identifier = NSUserInterfaceItemIdentifier(item.web_url)
            actions.addArrangedSubview(open)
            let details = vertical([title, detail, pipelineDetail], spacing: 4)
            fillArrangedViewsToWidth(of: details)
            let row = vertical([details, actions], spacing: 7)
            row.alignment = .leading
            stylePanel(row)
            fillArrangedViewsToWidth(of: row)
            authoredMRRows.addArrangedSubview(row)
            fillWidth(row, to: authoredMRRows)
        }
    }

    @objc private func addGitLabAuthoredTaskSuggestion(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let id = UUID(uuidString: raw),
              let suggestion = pendingGitLabAuthoredTaskSuggestions[id] else { return }
        do {
            _ = try dailyTaskStore.addSuggestion(suggestion)
            show(page: .overview)
        } catch {
            presentTaskError(error)
        }
    }

    @objc private func addGitLabTaskSuggestion(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let id = UUID(uuidString: raw),
              let suggestion = pendingGitLabTaskSuggestions[id] else { return }
        do {
            _ = try dailyTaskStore.addSuggestion(suggestion)
            show(page: .overview)
        } catch {
            presentTaskError(error)
        }
    }

    @objc private func openDailyTaskEvidence(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let id = UUID(uuidString: raw),
              let task = try? dailyTaskStore.load().first(where: { $0.id == id }),
              let url = task.evidenceURL,
              isTrustedTaskEvidence(url, sourceLabel: task.sourceLabel) else { return }
        NSWorkspace.shared.open(url)
    }

    private func isTrustedTaskEvidence(_ url: URL, sourceLabel: String?) -> Bool {
        switch sourceLabel {
        case "GitLab": GitLabConnection.isTrustedProviderURL(url)
        case "GitHub": url.scheme == "https" && url.host == "github.com" && url.user == nil && url.password == nil
        case "Gmail": url.scheme == "https" && url.host == "mail.google.com" && url.user == nil && url.password == nil
        case "Slack": url.scheme == "https" && (url.host == "app.slack.com" || (url.host?.hasSuffix(".slack.com") == true && url.path.hasPrefix("/archives/"))) && url.user == nil && url.password == nil && url.port == nil
        case "Rootly": url.scheme == "https" && url.host.map { $0 == "rootly.com" || $0.hasSuffix(".rootly.com") } == true && url.user == nil && url.password == nil
        default: false
        }
    }

    private func pipelineColor(_ tone: GitLabPipelineSnapshot.Tone?) -> NSColor {
        switch tone {
        case .positive: .systemGreen
        case .warning: .systemOrange
        case .negative: .systemRed
        case .neutral, nil: .secondaryLabelColor
        }
    }

    private func formattedGitLabDate(_ value: String) -> String {
        guard let date = parseTimestamp(value) else { return value }
        return date.formatted(.relative(presentation: .named))
    }

    private func button(_ title: String, action: Selector) -> NSButton {
        let result = NSButton(title: title, target: self, action: action)
        result.bezelStyle = .rounded
        return result
    }

    @objc private func openWorkstation() {
        show(page: .workstation)
    }

    @objc private func openReviews() {
        let hasReviewSource = GitLabConnection.account != nil || GitHubConnection.isConnected
        show(page: hasReviewSource ? .reviews : .connections)
    }

    @objc private func openAIUsage() { nativeWorkflow.usageSource = .openRouter; show(page: .aiUsage) }

    @objc private func openOnCall() { show(page: .onCall) }

    private func makeWorkstation() -> NSView {
        let intro = bodyLabel("Repository files, remotes, and credentials aren’t read. Pi usage is read separately from local session metadata.", size: 12, color: .secondaryLabelColor, lines: 2)

        let processorAndMemory = horizontal([
            metric(value: snapshot.architecture, title: "processor family"),
            metric(value: snapshot.memory, title: "physical memory")
        ], spacing: 10)
        processorAndMemory.distribution = .fillEqually
        equalizeWidths(of: processorAndMemory)
        let systemAndRepositories = horizontal([
            metric(value: snapshot.operatingSystem.replacingOccurrences(of: "Version ", with: "").components(separatedBy: " (").first ?? snapshot.operatingSystem, title: "macOS version"),
            repositoryMetric()
        ], spacing: 10)
        systemAndRepositories.distribution = .fillEqually
        equalizeWidths(of: systemAndRepositories)
        let metrics = vertical([processorAndMemory, systemAndRepositories], spacing: 10)
        fillArrangedViewsToWidth(of: metrics)

        let rootTitle = label("Repository folder", size: 14, weight: .semibold, color: .labelColor)
        let rootPath = label(displayPath(snapshot.repositoryRoot), size: 11, weight: .regular, color: .secondaryLabelColor)
        rootPath.lineBreakMode = .byTruncatingMiddle
        let pathInfo = vertical([rootTitle, rootPath], spacing: 4)
        let spacer = NSView()
        let choose = NSButton(title: "Choose folder…", target: self, action: #selector(chooseRepositoryFolder))
        let refreshButton = NSButton(title: "Refresh", target: self, action: #selector(refreshInventory))
        let pathRow = horizontal([pathInfo, spacer, choose, refreshButton], spacing: 12)
        pathRow.alignment = .centerY
        stylePanel(pathRow)

        let appsTitle = label("Installed applications", size: 17, weight: .semibold, color: .labelColor)
        let cliTitle = label("AI command-line tools", size: 17, weight: .semibold, color: .labelColor)
        let cliRows = vertical([], spacing: 8)
        if snapshot.aiCommandLineTools.isEmpty {
            cliRows.addArrangedSubview(bodyLabel("No supported AI command-line tools were found in common install locations or PATH.", size: 12, color: .secondaryLabelColor, lines: 2))
        } else {
            for tool in snapshot.aiCommandLineTools {
                let command = label(tool.command, size: 11, weight: .regular, color: .secondaryLabelColor)
                command.lineBreakMode = .byTruncatingMiddle
                let row = horizontal([
                    label(tool.name, size: 13, weight: .medium, color: .labelColor),
                    NSView(),
                    command
                ], spacing: 10)
                cliRows.addArrangedSubview(row)
            }
        }
        stylePanel(cliRows)
        fillArrangedViewsToWidth(of: cliRows)
        let appRows = vertical([], spacing: 10)
        for category in InstalledApplication.ApplicationCategory.allCases {
            let apps = snapshot.applications.filter { $0.category == category }
            guard !apps.isEmpty else { continue }
            appRows.addArrangedSubview(label(category.rawValue.uppercased(), size: 10, weight: .bold, color: .secondaryLabelColor))
            let categoryStack = vertical([], spacing: 0)
            for app in apps {
                let appMark = NSImageView(image: NSImage(systemSymbolName: symbol(for: category), accessibilityDescription: category.rawValue) ?? NSImage())
                appMark.contentTintColor = .controlAccentColor
                appMark.setContentHuggingPriority(.required, for: .horizontal)
                appMark.widthAnchor.constraint(equalToConstant: 18).isActive = true
                let row = horizontal([
                    appMark,
                    label(app.name, size: 13, weight: .medium, color: .labelColor),
                    NSView(),
                    label(app.version ?? "Version unavailable", size: 11, weight: .regular, color: .secondaryLabelColor)
                ], spacing: 10)
                row.alignment = .centerY
                row.setContentHuggingPriority(.defaultLow, for: .horizontal)
                categoryStack.addArrangedSubview(row)
                categoryStack.addArrangedSubview(separator())
            }
            stylePanel(categoryStack)
            fillArrangedViewsToWidth(of: categoryStack)
            appRows.addArrangedSubview(categoryStack)
        }
        fillArrangedViewsToWidth(of: appRows)
        let refreshed = label("Last refreshed \(snapshot.refreshedAt.formatted(date: .abbreviated, time: .shortened))", size: 10, weight: .regular, color: .tertiaryLabelColor)
        let stack = vertical([intro, metrics, pathRow, cliTitle, cliRows, appsTitle, appRows, refreshed], spacing: 17)
        return stack
    }

    @objc private func chooseRepositoryFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder containing your repositories"
        panel.message = "Work Hub counts first-level folders containing a .git marker. It does not read repository files."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = snapshot.repositoryRoot
        guard panel.runModal() == .OK, let url = panel.url else { return }
        repositoryRoot = url
        UserDefaults.standard.set(url.path, forKey: "repositoryRoot")
        nativeWorkflow.rescanInventory()
        show(page: .workstation)
    }

    @objc private func refreshInventory() {
        snapshot = WorkstationSnapshot.load(repositoryRoot: snapshot.repositoryRoot)
        show(page: currentPage)
    }

    @objc private func refreshAIUsage() {
        snapshot = WorkstationSnapshot.load(repositoryRoot: repositoryRoot)
        show(page: .aiUsage)
    }

    private func makeOpenRouterConnectionPanel() -> NSView {
        let router = makePanel(title: "OpenRouter · live account", symbol: "point.3.connected.trianglepath.dotted")
        addText("Provider-reported key limits, account credits, and activity. Account totals require a management key; connect one only if you want those account-level figures. Requests go directly to OpenRouter; the key is stored in Keychain.", to: router, size: 12, color: .secondaryLabelColor)
        openRouterStatusLabel = bodyLabel("", size: 11, color: .secondaryLabelColor, lines: 2)
        router.addArrangedSubview(openRouterStatusLabel)
        fillWidth(openRouterStatusLabel, to: router)
        if OpenRouterConnector.isConnected {
            openRouterKeyUsageLabel = bodyLabel("Key limits have not been refreshed in this session.", size: 12, color: .labelColor, lines: 2)
            openRouterAccountUsageLabel = bodyLabel("Account credits are unavailable until refreshed.", size: 12, color: .labelColor, lines: 2)
            openRouterActivityLabel = bodyLabel("Activity is unavailable until refreshed.", size: 12, color: .labelColor, lines: 5)
            for field in [openRouterKeyUsageLabel!, openRouterAccountUsageLabel!, openRouterActivityLabel!] {
                router.addArrangedSubview(field)
                fillWidth(field, to: router)
            }
            let refresh = button("Refresh OpenRouter", action: #selector(refreshOpenRouter))
            openRouterRefreshButton = refresh
            refresh.isEnabled = !isRefreshingOpenRouterUsage && !NetworkAccessPolicy.isOfflineOnly
            router.addArrangedSubview(horizontal([
                refresh,
                NSView(),
                button("Disconnect", action: #selector(disconnectOpenRouter))
            ], spacing: 8))
            let profile = OpenRouterConnector.profile
            let lastCheck = profile?.lastRefreshed.formatted(date: .abbreviated, time: .shortened)
            if NetworkAccessPolicy.isOfflineOnly {
                openRouterStatusLabel?.stringValue = "Offline mode is on. OpenRouter requests are paused.\(lastCheck.map { " Last check: \($0)." } ?? " No successful check yet.")"
                openRouterStatusLabel?.textColor = .systemOrange
            } else {
                let stale = profile.map { SourceFreshness.isStale(lastSuccess: $0.lastRefreshed, staleAfter: 15 * 60) } ?? true
                openRouterStatusLabel?.stringValue = lastCheck.map { "Connected · key profile last checked \($0)\(stale ? " · stale" : "") · refresh to load current account totals." }
                    ?? "Connected · no successful profile check yet. Refresh to load account totals."
                openRouterStatusLabel?.textColor = stale ? .systemOrange : .secondaryLabelColor
            }
            if let pending = pendingOpenRouterUsage ?? latestOpenRouterUsage {
                pendingOpenRouterUsage = nil
                setOpenRouterUsage(pending, clearsRefreshError: false)
            } else {
                updateOpenRouterFreshnessStatus()
            }
        } else {
            openRouterStatusLabel?.stringValue = NetworkAccessPolicy.isOfflineOnly
                ? "Offline mode is on. OpenRouter connection and key verification are paused."
                : "Not connected. A management key is required for account credits and 30-day activity; a regular key may show key-level limits only."
            openRouterStatusLabel?.textColor = NetworkAccessPolicy.isOfflineOnly ? .systemOrange : .secondaryLabelColor
            openRouterKeyField = NSSecureTextField()
            openRouterKeyField.placeholderString = "OpenRouter management or API key (stored in Keychain)"
            openRouterKeyField.setAccessibilityLabel("OpenRouter API or management key")
            openRouterKeyField.isEnabled = !NetworkAccessPolicy.isOfflineOnly
            router.addArrangedSubview(label("API key", size: 11, weight: .semibold, color: .secondaryLabelColor))
            router.addArrangedSubview(openRouterKeyField)
            fillWidth(openRouterKeyField, to: router)
            let connect = button("Connect OpenRouter", action: #selector(connectOpenRouter))
            connect.isEnabled = !NetworkAccessPolicy.isOfflineOnly
            connect.toolTip = NetworkAccessPolicy.isOfflineOnly ? "Turn off offline mode before connecting OpenRouter." : nil
            let paste = button("Paste key", action: #selector(pasteOpenRouterKey))
            paste.isEnabled = !NetworkAccessPolicy.isOfflineOnly
            paste.toolTip = "Paste a copied OpenRouter key into the secure field. It is not sent until you choose Connect OpenRouter."
            paste.setAccessibilityLabel("Paste OpenRouter key from clipboard into the secure field")
            router.addArrangedSubview(horizontal([paste, NSView(), connect], spacing: 8))
        }

        return router
    }

    private func makeAIUsage() -> NSView {
        let router = makeOpenRouterConnectionPanel()
        let pi = makePanel(title: "Pi · local sessions", symbol: "terminal")
        let usage = snapshot.piUsage
        addText("Last 30 days · read from Pi session usage metadata on this Mac only. Prompt text and tool arguments are ignored.", to: pi, size: 12, color: .secondaryLabelColor)
        let costDetail = usage.reportedCostAvailable ? " · \(usage.costUSD.formatted(.currency(code: "USD"))) reported cost" : " · reported cost unavailable"
        let metricsDetail = "\(WorkHubDisplayFormatting.count(usage.totalTokens)) tokens · \(WorkHubDisplayFormatting.count(usage.assistantResponses)) responses\(costDetail) · \(usage.modelCount) models\n\(WorkHubDisplayFormatting.count(usage.inputTokens)) input · \(WorkHubDisplayFormatting.count(usage.outputTokens)) output · \(WorkHubDisplayFormatting.count(usage.cacheReadTokens)) cache read · \(WorkHubDisplayFormatting.count(usage.cacheWriteTokens)) cache write"
        let piStatus = switch usage.availability {
        case .unavailable: "Pi session folder unavailable. No usage total can be calculated."
        case .noSessionFiles: "No Pi session files found. Usage is unavailable, not zero."
        case .noUsageInPeriod: "Inspected \(usage.sessionFilesRead) session file(s); no supported usage entries were found in this period."
        case .available: metricsDetail
        case .partial(let count):
            usage.modelCount > 0
                ? "Partial local read · \(count) session file(s) unreadable or containing malformed records. Totals may be incomplete.\n\(metricsDetail)"
                : "Partial local read · \(count) session file(s) unreadable or containing malformed records. No complete usage records could be measured; totals are unavailable."
        }
        let piReadIsPartial: Bool
        if case .partial = usage.availability { piReadIsPartial = true } else { piReadIsPartial = false }
        piUsageLabel = bodyLabel(piStatus, size: 13, color: usage.availability == .unavailable || piReadIsPartial ? .systemOrange : .labelColor, lines: 4)
        pi.addArrangedSubview(piUsageLabel)
        fillWidth(piUsageLabel, to: pi)
        if usage.availability == .available || (piReadIsPartial && usage.modelCount > 0) {
            for model in usage.models.prefix(5) {
                let cost = model.reportedCostAvailable ? " · \(model.costUSD.formatted(.currency(code: "USD"))) reported" : " · cost unavailable"
                let details = label("\(WorkHubDisplayFormatting.count(model.totalTokens)) tokens\(cost)", size: 10, weight: .regular, color: .secondaryLabelColor)
                details.lineBreakMode = .byTruncatingTail
                pi.addArrangedSubview(horizontal([
                    label(model.id, size: 11, weight: .medium, color: .labelColor), NSView(), details
                ], spacing: 8))
            }
        }
        pi.addArrangedSubview(bodyLabel("Counts only usage recorded by Pi. Other clients using OpenRouter appear in the provider activity view when a management key is connected.", size: 11, color: .secondaryLabelColor, lines: 2))
        pi.addArrangedSubview(button("Refresh local usage", action: #selector(refreshAIUsage)))
        fillArrangedViewsToWidth(of: pi)

        let localModels = makePanel(title: "Local chat models", symbol: "cpu")
        let appleAvailability: String
        if #available(macOS 26.0, *) {
            appleAvailability = OnDeviceFoundationModelAssistant.availabilityDescription()
        } else {
            appleAvailability = "Apple’s on-device model requires macOS 26 or later."
        }
        localModels.addArrangedSubview(bodyLabel("Apple Intelligence · \(appleAvailability)", size: 12, color: .secondaryLabelColor, lines: 2))
        localModels.addArrangedSubview(bodyLabel("Work Hub excludes Ollama models tagged :cloud. Prompts go only to Apple’s on-device model or an installed local Ollama model.", size: 11, color: .secondaryLabelColor, lines: 2))
        localModelAvailabilityStatus = bodyLabel("Ollama · not checked. Check runs a loopback-only request for installed model names; it sends no prompt or account data.", size: 11, color: .secondaryLabelColor, lines: 3)
        localModels.addArrangedSubview(localModelAvailabilityStatus!)
        fillWidth(localModelAvailabilityStatus!, to: localModels)
        let checkLocalModels = button("Check local Ollama models", action: #selector(checkLocalOllamaModels))
        checkLocalModels.toolTip = "Queries only http://127.0.0.1:11434/api/tags; no prompt or credentials are sent."
        checkLocalModels.setAccessibilityLabel("Check installed local Ollama models")
        localModelCheckButton = checkLocalModels
        localModels.addArrangedSubview(horizontal([checkLocalModels, NSView()], spacing: 8))
        fillArrangedViewsToWidth(of: localModels)

        let coverage = makePanel(title: "Usage source coverage", symbol: "list.bullet.rectangle")
        let piCoverage = switch usage.availability {
        case .unavailable: "Unavailable · local Pi session folder could not be read · scanned \(snapshot.refreshedAt.formatted(date: .omitted, time: .shortened))"
        case .noSessionFiles: "No session files found · scanned \(snapshot.refreshedAt.formatted(date: .omitted, time: .shortened))"
        case .noUsageInPeriod: "No supported usage entries in inspected files · last 30 days · scanned \(snapshot.refreshedAt.formatted(date: .omitted, time: .shortened))"
        case .available: "Available · local 30-day tokens by model; reported cost only when present · scanned \(snapshot.refreshedAt.formatted(date: .omitted, time: .shortened))"
        case .partial(let count): "Partial · \(count) session file(s) unreadable or malformed; local totals may be incomplete · scanned \(snapshot.refreshedAt.formatted(date: .omitted, time: .shortened))"
        }
        addInfoRow(to: coverage, title: "Pi sessions", detail: piCoverage, symbol: "terminal")
        let openRouterCoverage: String
        if !OpenRouterConnector.isConnected {
            openRouterCoverage = "Not connected · key limits, account credits, and activity unavailable; connect in the panel above."
        } else if NetworkAccessPolicy.isOfflineOnly {
            openRouterCoverage = "Connected · paused in offline mode · last check \(OpenRouterConnector.profile?.lastRefreshed.formatted(date: .omitted, time: .shortened) ?? "not checked")."
        } else if OpenRouterConnector.profile?.isManagementKey == false {
            openRouterCoverage = "Connected · key limits supported; account credits and 30-day activity require a management key · last check \(OpenRouterConnector.profile?.lastRefreshed.formatted(date: .omitted, time: .shortened) ?? "not checked")."
        } else {
            openRouterCoverage = "Connected · key limits plus management-key account data when permitted · last check \(OpenRouterConnector.profile?.lastRefreshed.formatted(date: .omitted, time: .shortened) ?? "not checked")."
        }
        addInfoRow(to: coverage, title: "OpenRouter", detail: openRouterCoverage, symbol: "point.3.connected.trianglepath.dotted")

        for (command, name) in [("codex", "Codex CLI"), ("claude", "Claude Code")] {
            let tool = snapshot.aiCommandLineTools.first { $0.command == command }
            let detail = tool.map { _ in "Detected · optional usage feeds are shown above; installation alone does not establish account, plan, or usage." }
                ?? "Not detected · provider usage source is not connected."
            addInfoRow(to: coverage, title: name, detail: detail, symbol: "terminal")
        }
        let otherCLIs = snapshot.aiCommandLineTools.filter { !["pi", "codex", "claude"].contains($0.command) }
        if !otherCLIs.isEmpty {
            addInfoRow(to: coverage, title: "Other AI CLIs", detail: "Detected: \(otherCLIs.map(\.name).joined(separator: ", ")). Usage metrics are not connected.", symbol: "terminal.fill")
        }
        let desktopApps = snapshot.applications.filter { $0.category == .ai }.map(\.name)
        addInfoRow(
            to: coverage,
            title: "AI desktop apps",
            detail: desktopApps.isEmpty ? "No supported AI desktop app detected · app usage metrics are not integrated." : "Detected: \(desktopApps.joined(separator: ", ")) · usage metrics are not integrated.",
            symbol: "macwindow"
        )

        let limits = makePanel(title: "Plans and source boundaries", symbol: "info.circle")
        addInfoRow(to: limits, title: "OpenRouter key tier", detail: "Shows the API key’s free-tier status and spend limit; it does not identify ChatGPT or Claude subscription plans.", symbol: "key.horizontal")
        addInfoRow(to: limits, title: "Usage units", detail: "Provider activity reports prompt, completion, cached, and reasoning tokens with reported spend. Pi totals remain local and separate.", symbol: "number")
        fillArrangedViewsToWidth(of: coverage)
        let feeds = NSHostingView(rootView: AIUsageFeedsView())
        feeds.sizingOptions = [.intrinsicContentSize]
        let stack = vertical([feeds, router, pi, localModels, coverage, limits], spacing: 16)
        return stack
    }

    @objc private func checkLocalOllamaModels() {
        guard !isCheckingLocalModels else { return }
        isCheckingLocalModels = true
        localModelCheckButton?.isEnabled = false
        localModelCheckButton?.title = "Checking local Ollama…"
        localModelAvailabilityStatus?.stringValue = "Checking 127.0.0.1 only. No task or conversation data is sent."
        localModelAvailabilityStatus?.textColor = .secondaryLabelColor
        Task {
            do {
                let models = try await LocalOllamaModelCatalog.load()
                await MainActor.run {
                    self.localModelAvailabilityStatus?.stringValue = "Ollama is ready · \(models.count) local model\(models.count == 1 ? "" : "s") installed: \(models.joined(separator: ", "))."
                    self.localModelAvailabilityStatus?.textColor = .systemGreen
                    self.isCheckingLocalModels = false
                    self.localModelCheckButton?.isEnabled = true
                    self.localModelCheckButton?.title = "Check local Ollama models"
                }
            } catch {
                await MainActor.run {
                    self.localModelAvailabilityStatus?.stringValue = "Ollama unavailable · \(error.localizedDescription)"
                    self.localModelAvailabilityStatus?.textColor = .systemOrange
                    self.isCheckingLocalModels = false
                    self.localModelCheckButton?.isEnabled = true
                    self.localModelCheckButton?.title = "Check local Ollama models"
                }
            }
        }
    }

    @objc private func connectOpenRouter() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            openRouterStatusLabel?.stringValue = "Offline mode is on. OpenRouter connection is paused."
            openRouterStatusLabel?.textColor = .systemOrange
            return
        }
        let key = openRouterKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { openRouterStatusLabel?.stringValue = "Enter an OpenRouter key."; openRouterStatusLabel?.textColor = .systemRed; return }
        openRouterStatusLabel?.stringValue = "Verifying key and loading account usage…"
        Task {
            do {
                let usage = try await OpenRouterConnector.connect(key: key)
                await MainActor.run {
                    guard OpenRouterConnector.profile?.lastRefreshed == usage.profile.lastRefreshed else { return }
                    self.openRouterKeyField?.stringValue = ""
                    self.latestOpenRouterUsage = usage; self.pendingOpenRouterUsage = nil
                    self.show(page: .connections, refreshOnEntry: false)
                }
            } catch {
                await MainActor.run { self.openRouterStatusLabel?.stringValue = error.localizedDescription; self.openRouterStatusLabel?.textColor = .systemRed }
            }
        }
    }

    @objc private func pasteOpenRouterKey() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            openRouterStatusLabel?.stringValue = "Offline mode is on. OpenRouter connection is paused."
            openRouterStatusLabel?.textColor = .systemOrange
            return
        }
        guard let value = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            openRouterStatusLabel?.stringValue = "The clipboard has no text to paste. Copy your OpenRouter key, then try again."
            openRouterStatusLabel?.textColor = .systemOrange
            return
        }
        openRouterKeyField?.stringValue = value
        if let field = openRouterKeyField {
            field.window?.makeFirstResponder(field)
        }
        openRouterStatusLabel?.stringValue = "Key pasted into the secure field. Choose Connect OpenRouter to verify it and store it in Keychain."
        openRouterStatusLabel?.textColor = .secondaryLabelColor
    }

    @objc private func refreshOpenRouter() {
        guard !NetworkAccessPolicy.isOfflineOnly else {
            openRouterStatusLabel?.stringValue = "Offline mode is on. OpenRouter requests are paused."
            openRouterStatusLabel?.textColor = .systemOrange
            updateOpenRouterRefreshButton()
            return
        }
        guard OpenRouterConnector.isConnected, !isRefreshingOpenRouterUsage, !isRefreshingOverviewSources else { return }
        isRefreshingOpenRouterUsage = true
        updateOpenRouterRefreshButton()
        openRouterStatusLabel?.stringValue = "Refreshing from OpenRouter…"
        publishNativeSnapshot()
        let expectedRevision = OpenRouterConnector.currentRevision
        Task {
            do {
                let usage = try await OpenRouterConnector.refresh()
                await MainActor.run {
                    guard expectedRevision == OpenRouterConnector.currentRevision else { self.isRefreshingOpenRouterUsage = false; self.updateOpenRouterRefreshButton(); return }
                    self.setOpenRouterUsage(usage)
                    self.isRefreshingOpenRouterUsage = false
                    self.updateOpenRouterRefreshButton()
                }
            } catch {
                await MainActor.run {
                    self.openRouterRefreshError = error.localizedDescription
                    self.openRouterStatusLabel?.stringValue = error.localizedDescription
                    self.openRouterStatusLabel?.textColor = .systemRed
                    self.isRefreshingOpenRouterUsage = false
                    self.updateOpenRouterRefreshButton()
                    self.updateSourceSummary()
                }
            }
        }
    }

    private func updateOpenRouterRefreshButton() {
        openRouterRefreshButton?.title = isRefreshingOpenRouterUsage ? "Refreshing…" : "Refresh OpenRouter"
        openRouterRefreshButton?.isEnabled = OpenRouterConnector.isConnected && !isRefreshingOpenRouterUsage && !NetworkAccessPolicy.isOfflineOnly
        publishNativeSnapshot()
    }

    @objc private func disconnectOpenRouter() {
        do {
            try OpenRouterConnector.disconnect()
            latestOpenRouterUsage = nil; pendingOpenRouterUsage = nil; openRouterRefreshError = nil
            show(page: nativeWorkflow.legacySettingsPresented ? .connections : .aiUsage, refreshOnEntry: false)
        } catch {
            openRouterStatusLabel?.stringValue = error.localizedDescription
            openRouterStatusLabel?.textColor = .systemRed
        }
    }

    private func setOpenRouterUsage(_ usage: OpenRouterLiveUsage, clearsRefreshError: Bool = true) {
        guard OpenRouterConnector.profile?.lastRefreshed == usage.profile.lastRefreshed else { return }
        if clearsRefreshError { openRouterRefreshError = nil }
        latestOpenRouterUsage = usage
        updateSourceSummary()
        updateOpenRouterFreshnessStatus()

        var keyParts: [String] = []
        if let remaining = usage.keyRemaining { keyParts.append("\(remaining.formatted(.currency(code: "USD"))) remaining on this key") }
        if let limit = usage.keyLimit { keyParts.append("of \(limit.formatted(.currency(code: "USD"))) key limit") }
        if let used = usage.keyUsage { keyParts.append("\(used.formatted(.currency(code: "USD"))) used") }
        if let reset = usage.keyReset { keyParts.append("resets \(reset)") }
        openRouterKeyUsageLabel?.stringValue = keyParts.isEmpty ? "Key has no reported spend limit." : keyParts.joined(separator: " · ")

        if let credits = usage.accountCreditsRemaining {
            openRouterAccountUsageLabel?.stringValue = "Account credits remaining · \(credits.formatted(.currency(code: "USD")))"
            openRouterAccountUsageLabel?.textColor = .labelColor
        } else if usage.accountCreditsRequiresManagementKey {
            openRouterAccountUsageLabel?.stringValue = "Account credits require an OpenRouter management key."
            openRouterAccountUsageLabel?.textColor = .secondaryLabelColor
        } else {
            openRouterAccountUsageLabel?.stringValue = usage.accountCreditsError.map { "Account credits unavailable · \($0)" }
                ?? "Account credits are unavailable right now; refresh to try again."
            openRouterAccountUsageLabel?.textColor = .systemOrange
        }

        if let activity = usage.activity {
            let models = activity.models.prefix(5).joined(separator: ", ")
            openRouterActivityLabel?.stringValue = "Last 30 completed days · \(WorkHubDisplayFormatting.count(activity.requests)) requests · \(WorkHubDisplayFormatting.count(activity.totalTokens)) tokens (\(WorkHubDisplayFormatting.count(activity.inputTokens)) input / \(WorkHubDisplayFormatting.count(activity.outputTokens)) output) · \(WorkHubDisplayFormatting.count(activity.cachedTokens)) cached · \(WorkHubDisplayFormatting.count(activity.reasoningTokens)) reasoning · \(activity.costUSD.formatted(.currency(code: "USD"))) · Models: \(models)"
            openRouterActivityLabel?.textColor = .labelColor
        } else if usage.activityRequiresManagementKey {
            openRouterActivityLabel?.stringValue = "Token activity requires an OpenRouter management key."
            openRouterActivityLabel?.textColor = .secondaryLabelColor
        } else {
            openRouterActivityLabel?.stringValue = usage.activityError.map { "Token activity unavailable · \($0)" }
                ?? "Token activity could not be loaded; use Refresh to try again."
            openRouterActivityLabel?.textColor = .systemOrange
        }
    }

    private func updateOpenRouterFreshnessStatus() {
        guard OpenRouterConnector.isConnected, let openRouterStatusLabel else { return }
        if let error = openRouterRefreshError {
            let lastCheck = OpenRouterConnector.profile?.lastRefreshed
            let freshness = lastCheck.map { "Last successful profile check \($0.formatted(date: .abbreviated, time: .shortened))\(SourceFreshness.isStale(lastSuccess: $0, staleAfter: 15 * 60) ? " · stale" : "")" } ?? "No successful profile check yet"
            openRouterStatusLabel.stringValue = "Refresh failed: \(error) · \(freshness)."
            openRouterStatusLabel.textColor = .systemRed
            return
        }
        guard let usage = latestOpenRouterUsage else {
            let lastCheck = OpenRouterConnector.profile?.lastRefreshed
            let isStale = lastCheck.map { SourceFreshness.isStale(lastSuccess: $0, staleAfter: 15 * 60) } ?? true
            let freshness = lastCheck.map { "key profile last checked \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "no successful key profile check yet"
            openRouterStatusLabel.stringValue = "Connected · \(freshness)\(isStale ? " · stale" : "") · refresh to load current account totals."
            openRouterStatusLabel.textColor = isStale ? .systemOrange : .secondaryLabelColor
            return
        }
        let isStale = SourceFreshness.isStale(lastSuccess: usage.profile.lastRefreshed, staleAfter: 15 * 60)
        let partial =
            (usage.accountCreditsRemaining == nil && !usage.accountCreditsRequiresManagementKey) ||
            (usage.activity == nil && !usage.activityRequiresManagementKey)
        let profile = usage.profile
        let tier = profile.isFreeTier.map { $0 ? "Free API tier" : "Paid API tier" } ?? "API key tier unavailable"
        let keyKind = profile.isManagementKey.map { $0 ? "Management key" : "Standard API key" } ?? "Key type unavailable"
        let state = [isStale ? "stale" : nil, partial ? "some account data unavailable" : nil].compactMap { $0 }.joined(separator: " · ")
        openRouterStatusLabel.stringValue = "Connected · \(profile.label ?? "OpenRouter key") · \(keyKind) · \(tier) · key profile checked \(profile.lastRefreshed.formatted(date: .omitted, time: .shortened))\(state.isEmpty ? "" : " · \(state)")"
        openRouterStatusLabel.textColor = isStale || partial ? .systemOrange : .systemGreen
    }

    private func statusCard(title: String, detail: String, symbol: String, color: NSColor, actionTitle: String, action: Selector) -> NSView {
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: title) ?? NSImage())
        icon.contentTintColor = color
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let heading = label(title, size: 14, weight: .semibold, color: .labelColor)
        let caption = bodyLabel(detail, size: 11, color: .secondaryLabelColor, lines: 2)
        let cta = button(actionTitle, action: action)
        cta.controlSize = .small
        let stack = vertical([icon, heading, caption, cta], spacing: 8)
        stack.setCustomSpacing(6, after: icon)
        stylePanel(stack)
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        fillArrangedViewsToWidth(of: stack)
        stack.heightAnchor.constraint(greaterThanOrEqualToConstant: 124).isActive = true
        return stack
    }

    private func makePanel(title: String, symbol: String) -> NSStackView {
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: title) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        let heading = label(title, size: 14, weight: .semibold, color: .labelColor)
        let stack = vertical([], spacing: 12)
        let titleRow = horizontal([icon, heading], spacing: 8)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        stack.addArrangedSubview(titleRow)
        stylePanel(stack)
        fillWidth(titleRow, to: stack)
        return stack
    }

    private func addInfoRow(to stack: NSStackView, title: String, detail: String, symbol: String) {
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let texts = vertical([
            label(title, size: 12, weight: .medium, color: .labelColor),
            label(detail, size: 10, weight: .regular, color: .secondaryLabelColor)
        ], spacing: 3)
        if let detailLabel = texts.arrangedSubviews.last as? NSTextField {
            detailLabel.maximumNumberOfLines = 2
            detailLabel.lineBreakMode = .byWordWrapping
        }
        texts.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = horizontal([icon, texts], spacing: 9)
        stack.addArrangedSubview(row)
        fillWidth(row, to: stack)
    }

    private func addText(_ text: String, to stack: NSStackView, size: CGFloat, color: NSColor) {
        let item = label(text, size: size, weight: .regular, color: color)
        item.maximumNumberOfLines = 4
        item.lineBreakMode = .byWordWrapping
        stack.addArrangedSubview(item)
        fillWidth(item, to: stack)
    }

    private func metric(value: String, title: String) -> NSView {
        let valueLabel = label(value, size: 16, weight: .semibold, color: .labelColor)
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let titleLabel = label(title, size: 10, weight: .regular, color: .secondaryLabelColor)
        let stack = vertical([valueLabel, titleLabel], spacing: 5)
        stylePanel(stack)
        return stack
    }

    private func equalizeWidths(of stack: NSStackView) {
        guard let first = stack.arrangedSubviews.first else { return }
        for item in stack.arrangedSubviews.dropFirst() {
            item.widthAnchor.constraint(equalTo: first.widthAnchor).isActive = true
        }
    }

    private func repositoryMetric() -> NSView {
        metric(
            value: snapshot.repositories.count.map(String.init) ?? "—",
            title: snapshot.repositories.isAvailable ? "local repositories" : "folder unavailable"
        )
    }

    private func label(_ value: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
        let field = NSTextField(labelWithString: value)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        // Content pages scroll vertically. Labels must grow the document,
        // rather than losing the top/bottom of headings inside nested stacks.
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        return field
    }

    private func bodyLabel(_ value: String, size: CGFloat, color: NSColor, lines: Int = 3) -> NSTextField {
        let field = label(value, size: size, weight: .regular, color: color)
        field.maximumNumberOfLines = lines
        field.lineBreakMode = .byWordWrapping
        return field
    }

    private func vertical(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func horizontal(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func stylePanel(_ view: NSView) {
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.58).cgColor
        view.layer?.cornerRadius = 10
        view.layer?.borderWidth = 0.5
        view.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.3).cgColor
        view.translatesAutoresizingMaskIntoConstraints = false
        if let stack = view as? NSStackView {
            stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        }
    }

    /// Gives the daily plan a clear anchor without turning every content card
    /// into a translucent or high-contrast surface.
    private func styleFocusPanel(_ view: NSView) {
        stylePanel(view)
        view.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.82).cgColor
        view.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.38).cgColor
        view.layer?.borderWidth = 1
        view.layer?.cornerRadius = 12
    }

    private func fillArrangedViewsToWidth(of stack: NSStackView) {
        guard stack.orientation == .vertical else { return }
        for arrangedView in stack.arrangedSubviews {
            guard !(arrangedView is NSButton), !(arrangedView is NSImageView) else { continue }
            fillWidth(arrangedView, to: stack)
        }
    }

    private func fillWidth(_ child: NSView, to parent: NSView) {
        let inset = (parent as? NSStackView)?.edgeInsets.left ?? 0
        let trailingInset = (parent as? NSStackView)?.edgeInsets.right ?? 0
        if let existing = (child.constraints + parent.constraints).first(where: { constraint in
            constraint.firstItem === child && constraint.firstAttribute == .width && constraint.secondItem === parent
        }) {
            // Some cards add their text before applying panel padding. Keep the
            // existing width constraint in sync instead of retaining a full-width
            // text field that forces AppKit to break the card's leading inset.
            existing.constant = -(inset + trailingInset)
            return
        }
        child.widthAnchor.constraint(equalTo: parent.widthAnchor, constant: -(inset + trailingInset)).isActive = true
    }

    private func separator() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        return line
    }

    private func symbol(for category: InstalledApplication.ApplicationCategory) -> String {
        switch category {
        case .ai: "sparkles"
        case .development: "hammer"
        case .communication: "bubble.left.and.bubble.right"
        case .other: "app"
        }
    }

    private func sidebarSymbol(_ name: String, label: String) -> NSImage? {
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: label) else { return nil }
        // NSButton places leading images almost flush with its content edge.
        // Give the symbol its own transparent leading gutter so both the icon
        // and its title sit comfortably inside the selected row.
        let leadingInset: CGFloat = 6
        let padded = NSImage(size: NSSize(width: symbol.size.width + leadingInset, height: symbol.size.height))
        padded.lockFocus()
        symbol.draw(
            at: NSPoint(x: leadingInset, y: 0),
            from: NSRect(origin: .zero, size: symbol.size),
            operation: .sourceOver,
            fraction: 1
        )
        padded.unlockFocus()
        padded.isTemplate = true
        return padded
    }

    private func displayPath(_ url: URL) -> String {
        url.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
    }
}

private final class QuickPanelDocument: NSView { override var isFlipped: Bool { true } }
final class QuickPanelController: NSViewController {
    private let openDashboard: () -> Void
    private let refreshSources: () -> Void
    private let openDesktopPanel: (() -> Void)?
    private let todaySummary = NSTextField(wrappingLabelWithString: "Loading your local Today list…")
    private let meetingSummary = NSTextField(wrappingLabelWithString: "Checking local Calendar…")
    private let sourceSummary = NSTextField(wrappingLabelWithString: "Checking connected sources…")
    private let freshnessSummary = NSTextField(wrappingLabelWithString: "Checking local refresh history…")
    private let taskRows = NSStackView()
    private var localSummaryTimer: Timer?
    private let quickActions: QuickAccessActions?
    private let captureModel: MeetingAssistant
    private let synthetic: Bool
    private let scroll = NSScrollView()
    private let document = QuickPanelDocument()
    private var contentStack: NSStackView?
    private let sourceDetailsButton = NSButton()

    init(openDashboard: @escaping () -> Void, refreshSources: @escaping () -> Void, openDesktopPanel: (() -> Void)? = nil, quickActions: QuickAccessActions? = nil, captureModel: MeetingAssistant = .shared, synthetic: Bool = false) {
        self.openDashboard = openDashboard
        self.refreshSources = refreshSources
        self.openDesktopPanel = openDesktopPanel
        self.quickActions = quickActions; self.captureModel = captureModel; self.synthetic = synthetic
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let title = NSTextField(labelWithString: "Work Hub")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        todaySummary.font = .systemFont(ofSize: 12, weight: .medium)
        todaySummary.maximumNumberOfLines = 2
        meetingSummary.font = .systemFont(ofSize: 11)
        meetingSummary.textColor = .secondaryLabelColor
        meetingSummary.maximumNumberOfLines = 2
        sourceSummary.font = .systemFont(ofSize: 11)
        sourceSummary.textColor = .secondaryLabelColor
        sourceSummary.maximumNumberOfLines = 2
        freshnessSummary.font = .systemFont(ofSize: 10)
        freshnessSummary.textColor = .secondaryLabelColor
        freshnessSummary.maximumNumberOfLines = 4
        taskRows.orientation = .vertical
        taskRows.alignment = .leading
        taskRows.spacing = 6

        let detail = NSTextField(wrappingLabelWithString: "Tasks stay here. Sources auto-refresh while Work Hub is visible; Refresh sources checks now.")
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.maximumNumberOfLines = 2
        let button = NSButton(title: "Open Today in Work Hub", target: self, action: #selector(openDashboardClicked))
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.keyEquivalent = "\r"
        let refreshButton = NSButton(title: "Refresh sources", target: self, action: #selector(refreshSourcesClicked))
        refreshButton.bezelStyle = .rounded
        refreshButton.controlSize = .small
        refreshButton.toolTip = "Refresh connected read-only sources now. Offline mode still blocks provider requests."
        refreshButton.setAccessibilityLabel("Refresh connected read-only sources")
        let actions = NSStackView(views: [button, refreshButton])
        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.spacing = 8

        let upNext = NSTextField(labelWithString: "YOUR NEXT TASKS")
        upNext.font = .systemFont(ofSize: 9, weight: .bold)
        upNext.textColor = .secondaryLabelColor
        freshnessSummary.isHidden = true
        detail.isHidden = true
        var panelViews: [NSView] = [title]
        if let quickActions {
            let quick = NSHostingView(rootView:QuickAccessView(capture:captureModel,actions:quickActions))
            quick.sizingOptions = [.intrinsicContentSize]
            quick.widthAnchor.constraint(equalToConstant:304).isActive = true
            panelViews.append(quick)
        }
        panelViews += [todaySummary,meetingSummary,upNext,taskRows,sourceSummary]
        let details = sourceDetailsButton
        details.title = "Source details"; details.target = self; details.action = #selector(toggleSourceDetails(_:))
        details.bezelStyle = .inline; details.controlSize = .small
        details.setAccessibilityLabel("Show source health and refresh details")
        panelViews += [details,freshnessSummary,detail,actions]
        if openDesktopPanel != nil {
            let desktopButton = NSButton(title: "Keep Today on desktop", target: self, action: #selector(openDesktopPanelClicked))
            desktopButton.bezelStyle = .rounded
            desktopButton.toolTip = "Open a small floating panel with local Today tasks and source freshness."
            desktopButton.setAccessibilityLabel("Show Today tasks in a floating desktop panel")
            panelViews.append(desktopButton)
        }
        let stack = NSStackView(views: panelViews)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView(frame:NSRect(x:0,y:0,width:340,height:600))
        document.frame = NSRect(x:0,y:0,width:340,height:600)
        document.addSubview(stack); contentStack = stack
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.documentView = document; scroll.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo:container.leadingAnchor),scroll.trailingAnchor.constraint(equalTo:container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo:container.topAnchor),scroll.bottomAnchor.constraint(equalTo:container.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            todaySummary.widthAnchor.constraint(equalToConstant: 304),
            meetingSummary.widthAnchor.constraint(equalTo: todaySummary.widthAnchor),
            sourceSummary.widthAnchor.constraint(equalTo: todaySummary.widthAnchor),
            freshnessSummary.widthAnchor.constraint(equalTo: todaySummary.widthAnchor),
            taskRows.widthAnchor.constraint(equalTo: todaySummary.widthAnchor),
            detail.widthAnchor.constraint(equalTo: todaySummary.widthAnchor),
            actions.widthAnchor.constraint(lessThanOrEqualTo: todaySummary.widthAnchor),
            container.widthAnchor.constraint(equalToConstant: 340)
        ])
        preferredContentSize = NSSize(width:340,height:600)
        view = container
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard let contentStack else { return }
        document.setFrameSize(NSSize(width:340,height:max(1,contentStack.fittingSize.height)))
        document.layoutSubtreeIfNeeded()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        refreshLocalSummary()
        localSummaryTimer?.invalidate()
        localSummaryTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            // Keep the visible desktop companion current after local task
            // changes or source refreshes. This reads local state only and
            // never starts a provider request.
            Task { @MainActor [weak self] in
                self?.refreshLocalSummary()
            }
        }
    }

    override func viewDidDisappear() {
        localSummaryTimer?.invalidate()
        localSummaryTimer = nil
        super.viewDidDisappear()
    }

    func refreshLocalSummary() {
        guard !synthetic else {
            todaySummary.stringValue = "Today · 3 open · 1 overdue · 2 done"
            meetingSummary.stringValue = "Next · Design review in 20 minutes"
            sourceSummary.stringValue = "Synthetic preview · no accounts accessed"
            freshnessSummary.stringValue = "Synthetic source status · no provider request"
            if taskRows.arrangedSubviews.isEmpty {
                for text in ["Review the deployment", "Reply to the project thread", "Confirm the rollback owner"] {
                    let label = NSTextField(wrappingLabelWithString:text);label.font = .systemFont(ofSize:12);label.widthAnchor.constraint(equalToConstant:304).isActive = true;taskRows.addArrangedSubview(label)
                }
            }
            view.needsLayout = true
            return
        }
        let calendarEnabled = MeetingCalendar.isConnected
        let hasCalendarAccess = MeetingCalendar.hasSnapshot
        let nextDay = Calendar.current.date(byAdding: .hour, value: 24, to: .now) ?? .now.addingTimeInterval(24 * 60 * 60)
        let upcomingMeetings = calendarEnabled && hasCalendarAccess
            ? MeetingCalendar.upcomingEvents(from: .now, through: nextDay)
            : []
        meetingSummary.stringValue = MeetingQuickSummary.label(
            calendarEnabled: calendarEnabled,
            hasFullAccess: hasCalendarAccess,
            meetings: upcomingMeetings
        )
        if GoogleCalendarConnector.isConnected, !MeetingCalendar.permitsAttention { meetingSummary.stringValue = MeetingCalendar.status }
        meetingSummary.textColor = meetingSummary.stringValue.hasPrefix("Meeting in progress") ? .systemOrange : .secondaryLabelColor

        let connectedSources: [String] = [
            GitLabConnection.account == nil ? nil : "GitLab",
            GitHubConnection.isConnected ? "GitHub" : nil,
            SlackConnector.identity == nil ? nil : "Slack",
            RootlyConnector.identity == nil ? nil : "Rootly",
            GmailConnector.isConnected ? "Gmail" : nil,
            OpenRouterConnector.isConnected ? "OpenRouter" : nil,
            MeetingCalendar.isConnected ? MeetingCalendar.sourceName : nil
        ].compactMap { $0 }
        sourceSummary.stringValue = connectedSources.isEmpty
            ? "No provider accounts connected · local tasks still work"
            : "\(connectedSources.count) connected · \(connectedSources.joined(separator: ", "))"

        var configuredLedgerSources = Set<String>()
        if GitLabConnection.account != nil { configuredLedgerSources.insert("GitLab") }
        if GitHubConnection.isConnected { configuredLedgerSources.insert("GitHub") }
        if SlackConnector.identity != nil {
            if SlackConnector.selectedGroup != nil { configuredLedgerSources.insert("Slack membership") }
            if !SlackConnector.selectedChannels.isEmpty { configuredLedgerSources.insert("Slack mentions") }
        }
        if RootlyConnector.identity != nil {
            if RootlyConnector.selectedSchedule != nil { configuredLedgerSources.insert("Rootly") }
            if RootlyConnector.isActiveIncidentOptIn { configuredLedgerSources.insert("Rootly incidents") }
        }
        if GmailConnector.isConnected { configuredLedgerSources.insert("Gmail") }
        if OpenRouterConnector.isConnected { configuredLedgerSources.insert("OpenRouter") }
        if MeetingCalendar.isConnected { configuredLedgerSources.insert(MeetingCalendar.sourceName) }

        let ledgerRecords = try? SourceSyncLedger.applicationStore().load()
        let health = SourceSyncLedger.healthSummary(
            forConfiguredSources: configuredLedgerSources,
            records: ledgerRecords,
            staleAfter: ReadOnlySourceRefreshDisclosure.staleAfter(offlineOnly: NetworkAccessPolicy.isOfflineOnly)
        )
        let offlinePrefix = NetworkAccessPolicy.isOfflineOnly ? "Offline mode · provider requests paused\n" : ""
        freshnessSummary.stringValue = offlinePrefix + health
        freshnessSummary.textColor = NetworkAccessPolicy.isOfflineOnly ||
            health.contains("Needs attention") || health.contains("Not checked") ||
            health.contains("history unavailable")
            ? .systemOrange
            : .secondaryLabelColor
        if freshnessSummary.isHidden {
            sourceDetailsButton.title = freshnessSummary.textColor == .systemOrange ? "Sources need attention…" : "Source details"
        }

        taskRows.arrangedSubviews.forEach { taskRows.removeArrangedSubview($0); $0.removeFromSuperview() }
        todaySummary.textColor = .labelColor
        do {
            let summary = try DailyTaskStore.applicationStore().daySummary()
            todaySummary.stringValue = "Today · \(summary.openTasks.count) open · \(summary.overdueTasks.count) overdue · \(summary.completedTasks.count) done"
            for task in summary.openTasks.prefix(3) {
                let isOverdue = Calendar.current.startOfDay(for: task.scheduledFor) < Calendar.current.startOfDay(for: .now)
                let marker: String
                let markerColor: NSColor
                if isOverdue {
                    marker = "OVERDUE"
                    markerColor = .systemOrange
                } else if task.priority == .urgent {
                    marker = "URGENT"
                    markerColor = .systemRed
                } else if task.priority == .high {
                    marker = "HIGH"
                    markerColor = .systemOrange
                } else {
                    marker = ""
                    markerColor = .labelColor
                }
                let category = task.category ?? .task
                let metadata = NSTextField(wrappingLabelWithString: "\(marker.trimmingCharacters(in: .whitespacesAndNewlines))\(marker.isEmpty ? "" : " · ")\(category.displayName)")
                metadata.font = .systemFont(ofSize: 9, weight: .semibold)
                metadata.textColor = marker.isEmpty ? .secondaryLabelColor : markerColor
                metadata.maximumNumberOfLines = 1
                metadata.lineBreakMode = .byTruncatingTail
                let title = NSTextField(wrappingLabelWithString: task.title)
                title.font = .systemFont(ofSize: 11, weight: isOverdue || task.priority == .urgent || task.priority == .high ? .semibold : .regular)
                title.textColor = .labelColor
                title.maximumNumberOfLines = 2
                title.lineBreakMode = .byTruncatingTail
                let accessibilityPriority = task.priority?.displayLabel.map { "\($0). " } ?? ""
                title.setAccessibilityLabel("\(isOverdue ? "Overdue. " : "")\(accessibilityPriority)\(category.displayName). Today task: \(task.title)")
                let taskText = NSStackView(views: [metadata, title])
                taskText.orientation = .vertical
                taskText.alignment = .leading
                taskText.spacing = 2
                taskText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                let complete = NSButton(title: "Done", target: self, action: #selector(completeTaskFromQuickPanel(_:)))
                complete.bezelStyle = .rounded
                complete.controlSize = .small
                complete.identifier = NSUserInterfaceItemIdentifier(task.id.uuidString)
                complete.setAccessibilityLabel("Mark task complete: \(task.title)")
                let row = NSStackView(views: [taskText, NSView(), complete])
                row.orientation = .horizontal
                row.alignment = .centerY
                row.spacing = 8
                row.translatesAutoresizingMaskIntoConstraints = false
                row.widthAnchor.constraint(equalTo: taskRows.widthAnchor).isActive = true
                title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                taskRows.addArrangedSubview(row)
            }
            if summary.openTasks.isEmpty {
                let empty = NSTextField(wrappingLabelWithString: "No open tasks. Add or draft tasks in Work Hub.")
                empty.font = .systemFont(ofSize: 11)
                empty.textColor = .secondaryLabelColor
                empty.widthAnchor.constraint(equalTo: taskRows.widthAnchor).isActive = true
                taskRows.addArrangedSubview(empty)
            } else if summary.openTasks.count > 3 {
                let more = NSTextField(labelWithString: "+\(summary.openTasks.count - 3) more in Today")
                more.font = .systemFont(ofSize: 10)
                more.textColor = .secondaryLabelColor
                more.widthAnchor.constraint(equalTo: taskRows.widthAnchor).isActive = true
                taskRows.addArrangedSubview(more)
            }
        } catch {
            todaySummary.stringValue = "Today’s local task list is unavailable. Open Work Hub to review it."
            todaySummary.textColor = .systemOrange
            let message = NSTextField(wrappingLabelWithString: error.localizedDescription)
            message.font = .systemFont(ofSize: 10)
            message.textColor = .secondaryLabelColor
            message.widthAnchor.constraint(equalTo: taskRows.widthAnchor).isActive = true
            taskRows.addArrangedSubview(message)
        }
    }

    @objc private func completeTaskFromQuickPanel(_ sender: NSButton) {
        guard !synthetic else { return }
        guard let id = sender.identifier.flatMap({ UUID(uuidString: $0.rawValue) }) else { return }
        do {
            try DailyTaskStore.applicationStore().complete(id)
            refreshLocalSummary()
        } catch {
            let alert = makeWorkHubAlert()
            alert.messageText = "Couldn’t complete this task"
            alert.informativeText = "The task list is stored locally. Open Work Hub to review it.\n\n\(error.localizedDescription)"
            alert.addButton(withTitle: "OK")
            alert.runModal()
            refreshLocalSummary()
        }
    }

    @objc private func openDashboardClicked() { openDashboard() }
    @objc private func toggleSourceDetails(_ sender: NSButton) {
        freshnessSummary.isHidden.toggle(); sender.title = freshnessSummary.isHidden ? "Source details" : "Hide source details"
    }
    @objc private func refreshSourcesClicked() { refreshSources() }
    @objc private func openDesktopPanelClicked() { openDesktopPanel?() }
}

// Metadata from the already-permitted snapshots only. This builder performs no
// provider calls and never changes task or workflow identity.
extension DashboardController {
    private func sourceNotificationFeeds(refreshed: Set<String>? = nil) throws -> [SourceNotificationFeed] {
        let tasks = try dailyTaskStore.load()
        guard nativeWorkflow.workflowError == nil, nativeWorkflow.organizationError == nil else { throw SourceNotificationStateError.changed }
        let ledger = try SourceSyncLedger.applicationStore().load()
        var scopes: [SourceNotificationProvider: String] = [:]
        if let account = GitLabConnection.account { scopes[.gitlab] = "gitlab:"+account.baseURL+":"+String(account.userID) }
        if let account = GitHubConnection.account { scopes[.github] = "github:"+String(account.connectedAt.timeIntervalSince1970) }
        if let account = SlackConnector.identity {
            scopes[.slack] = "slack:"+account.teamID+":"+account.userID+":"+SlackConnector.selectedChannels.map(\.id).sorted().joined(separator: ",")
        }
        if GmailConnector.isConnected { scopes[.gmail] = "gmail:"+GmailConnector.workScopeID+":important-unread-metadata" }
        if let account = RootlyConnector.identity, RootlyConnector.isActiveIncidentOptIn {
            scopes[.rootly] = "rootly:"+account.userID+":"+(RootlyConnector.selectedScheduleID ?? "none")+":incident-metadata"
        }
        var events: [SourceNotificationProvider: [String: SourceNotificationEvent]] = [:]
        for evidence in nativeWorkflow.suggestionInputs where evidence.signal != .followUp {
            guard let provider = SourceNotificationProvider(rawValue: evidence.suggestion.sourceLabel), scopes[provider] != nil else { continue }
            let item = nativeWorkflow.attention.first { $0.id == evidence.id }
            // Rootly's global incident metadata does not establish that this
            // user is responsible. Only explicit local relevance may interrupt.
            let responsible = provider != .rootly || evidence.projectID != nil || item.map { nativeWorkflow.decision($0).priority != nil } == true
            let related = tasks.filter { SmartTaskSuggestionPolicy.isTracked(evidence, tasks: [$0]) }
            let localAction = related.flatMap { [$0.createdAt, $0.completedAt, $0.dismissedAt].compactMap { $0 } }.max()
            var version = evidence.version
            var date = evidence.suggestion.signalAt
            // Notification versions use machine metadata, not localized labels.
            if provider == .gitlab, let queue = latestReviewQueue, let account = GitLabConnection.account {
                let prefix = "gitlab:"+account.baseURL+":"+String(account.userID)+":"
                if evidence.id.hasPrefix(prefix), let id = Int(evidence.id.dropFirst(prefix.count)), let mr = (queue.mergeRequests+queue.authoredQueue.mergeRequests).first(where: { $0.id == id }) {
                    version = mr.updated_at
                    if case .latestComment(let comment) = queue.authoredQueue.activityByMergeRequestID[id] {
                        version = "comment:"+String(comment.createdAt.timeIntervalSince1970)+":"+String(comment.isBot)+":"+String(comment.isFromSignedInUser)
                        date = comment.createdAt
                    } else if let activity = queue.activityByMergeRequestID[id] {
                        switch activity {
                        case .authorReplied(let needsReply): version += "|author-reply:"+String(needsReply)
                        case .newComment(let username, let bot): version += "|comment:"+(username ?? "unknown")+":"+String(bot)
                        default: break
                        }
                    }
                }
            }
            if provider == .github, let review = nativeWorkflow.reviews.first(where: { $0.id == evidence.id }) { version = review.version }
            let event = SourceNotificationEvent(id: evidence.id, version: version, provider: provider, category: evidence.suggestion.taskCategory, priority: evidence.suggestion.priority, occurredAt: date, localActionAt: evidence.signal == .pipeline ? nil : localAction, eligible: evidence.fresh && !evidence.suppressed && responsible, routeID: evidence.id)
            events[provider, default: [:]][event.id] = event
        }
        // Observe non-actionable pipeline states too: a later failure or delay
        // threshold is a new event on that pipeline, not a new task identity.
        if let account = GitLabConnection.account, let queue = latestReviewQueue {
            for mr in queue.mergeRequests+queue.authoredQueue.mergeRequests {
                guard let pipeline = mr.head_pipeline, let status = pipeline.status else { continue }
                let reviewID = "gitlab:"+account.baseURL+":"+String(account.userID)+":"+String(mr.id), id = "pipeline:"+reviewID
                guard events[.gitlab]?[id] == nil else { continue }
                events[.gitlab, default: [:]][id] = .init(id: id, version: (pipeline.id.map(String.init) ?? "unknown")+":"+status+":below-attention-threshold", provider: .gitlab, category: .buildPipeline, priority: .normal, occurredAt: pipeline.created_at.flatMap(parseTimestamp), eligible: false, routeID: reviewID)
            }
        }
        return scopes.map { provider, scope in
            let key: String = switch provider { case .slack: "Slack mentions"; case .rootly: "Rootly incidents"; default: provider.rawValue }
            let fresh = SmartTaskSuggestionPolicy.isFresh(ledger.first { $0.source == key }, offlineOnly: NetworkAccessPolicy.isOfflineOnly) && (refreshed?.contains(provider.rawValue) ?? true)
            return .init(scope: scope, events: Array(events[provider, default: [:]].values), fresh: fresh)
        }
    }
    func handleSourceAlert(tokens: Set<String>) {
        pendingSourceAlertTokens = tokens
        nativeWorkflow.page = .inbox
        resolvePendingSourceAlert()
    }
    private func resolvePendingSourceAlert() {
        guard !pendingSourceAlertTokens.isEmpty else { return }
        do {
            let events = try sourceNotificationFeeds().filter(\.fresh).flatMap { feed in feed.events.filter { pendingSourceAlertTokens.contains($0.token(scope: feed.scope)) && $0.eligible }.map { $0 } }
            guard let event = events.sorted(by: { $0.priority == $1.priority ? $0.id < $1.id : $0.priority > $1.priority }).first else {
                nativeWorkflow.notice = "The notification's source item is not current in the loaded scope. Refresh Inbox to check its latest state."
                return
            }
            if nativeWorkflow.attention.contains(where: { $0.id == event.routeID }) { nativeWorkflow.pendingInboxID = event.routeID; nativeWorkflow.page = .inbox }
            else if nativeWorkflow.reviews.contains(where: { $0.id == event.routeID }) { nativeWorkflow.pendingReviewID = event.routeID; nativeWorkflow.page = .reviews }
            nativeWorkflow.notice = "Opened the current source update. Review its evidence before adding or changing work."
            pendingSourceAlertTokens = []
        } catch { nativeWorkflow.sourceAlertStatus = error.localizedDescription }
    }
}
