import Foundation
import Security
import WorkHubCore

struct SlackIdentity: Codable, Sendable {
    let userID: String
    let userName: String
    let teamID: String
    let teamName: String
}

struct SlackUserGroup: Codable, Sendable, Hashable {
    let id: String
    let name: String
    let handle: String
}

struct RootlyIdentity: Codable, Sendable {
    let userID: String
    let name: String
    let email: String?
}

struct RootlySchedule: Codable, Sendable, Hashable {
    let id: String
    let name: String
    let slackGroupID: String?
    let slackGroupName: String?
}

struct RootlyShift: Codable, Sendable, Hashable {
    let id: String
    let scheduleID: String
    let startsAt: String
    let endsAt: String
    let isOverride: Bool
}

typealias RootlyIncident = RootlyIncidentMetadata

struct RootlyIncidentSnapshot: Sendable {
    let items: [RootlyIncident]
    let isPartial: Bool
}

enum OnCallConnectorError: LocalizedError {
    case invalidResponse
    case unauthorized(String)
    case forbidden(String)
    case rateLimited(service: String, retryAt: Date?)
    case api(String)
    case keychain(OSStatus)
    case missingSetup(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: "The service returned a response Work Hub could not read."
        case .unauthorized(let service): "\(service) rejected this credential. Check that it is valid and has the requested read permission."
        case .forbidden(let service): "\(service) denied access. Ask your workspace administrator whether this credential is allowed to read this data."
        case .rateLimited(let service, let retryAt):
            "\(service) rate limited this request. \(retryAt.map { "Try again at \($0.formatted(date: .omitted, time: .shortened))." } ?? "Wait before refreshing again.")"
        case .api(let message): message
        case .keychain(let status): "macOS Keychain error (\(status))."
        case .missingSetup(let message): message
        }
    }
}

enum SlackConnector {

    private static let connectionRevision = ConnectionRevision()
    static var connectionReadLease: ConnectionReadLease { connectionRevision.readLease() }
    private static let channelRevision = ConnectionRevision()
    private static let membershipRevision = ConnectionRevision()
    private static let mentionStamp = SourceSnapshotStamp()
    private static let membershipStamp = SourceSnapshotStamp()
    private static func changeFeature(_ feature: ConnectionRevision, parentLease: ConnectionReadLease? = nil, _ mutation: () throws -> Void) throws {
        let ownLease = feature.readLease()
        try ProviderReadScope.$leases.withValue([parentLease ?? connectionRevision.readLease(), ownLease]) {
            _ = try ProviderReadScope.completeReplacement(ownLease, mutation)
        }
    }
    private(set) static var lastMentionReadScope: String? { get { mentionStamp.current() } set { mentionStamp.set(newValue) } }
    private(set) static var lastMembershipReadScope: String? { get { membershipStamp.current() } set { membershipStamp.set(newValue) } }
    static var mentionScope: String { scope("mentions") }
    static var membershipScope: String { scope("membership") }
    static var hasCurrentMentionSnapshot: Bool { lastMentionReadScope == mentionScope }
    static var hasCurrentMembershipSnapshot: Bool { lastMembershipReadScope == membershipScope }
    private static func scope(_ feature: String) -> String {
        let connection = String(connectionRevision.current())
        if feature == "connection" { return connection }
        let account = (identity?.teamID ?? "")+":"+(identity?.userID ?? "")
        if feature == "mentions" { return [connection, account, String(channelRevision.current()), selectedChannelIDs.sorted().joined(separator: ","), setuSenderID ?? ""].joined(separator: "|") }
        if feature == "membership" { return [connection, account, String(membershipRevision.current()), selectedGroupID ?? ""].joined(separator: "|") }
        return connection+"|"+account
    }
    private static func scopedRead<T: Sendable>(_ feature: String, expectedConnection: UInt64? = nil, operation: () async throws -> T) async throws -> T {
        var leases = [connectionRevision.readLease(expected: expectedConnection)]
        if feature == "mentions" { leases.append(channelRevision.readLease()) }
        if feature == "membership" { leases.append(membershipRevision.readLease()) }
        let expected = scope(feature)
        return try await ProviderReadScope.$leases.withValue(ProviderReadScope.leases + leases) {
            try ProviderReadScope.validate()
            let result = try await operation()
            if feature == "connection" { return result } // The checked publication deliberately advances its lifetime.
            try ProviderReadScope.validate()
            guard expected == scope(feature) else { throw ProviderReadScopeError.changed }
            if feature == "membership" { try ProviderReadScope.commit { lastMembershipReadScope = expected } }
            return result
        }
    }

    private static let service = "com.local.workhub.slack"
    private static let statusWriteService = "com.local.workhub.slack-status-write"
    private static let accountKey = "slackIdentity"
    private static let groupsKey = "slackUserGroups"
    private static let selectedGroupKey = "slackOnCallGroupID"
    private static let channelsKey = "slackPublicChannels"
    private static let selectedChannelsKey = "slackSelectedPublicChannelIDs"
    private static let allJoinedKey = "slackAllJoinedPublicChannels"
    private static let channelListIncompleteKey = "slackPublicChannelListIncomplete"
    private static let membershipSuccessKey = "slackMembershipLastSuccess"
    private static let mentionSuccessKey = "slackMentionLastSuccess"
    private static let setuSenderIDKey = "slackSetuSenderID"
    private static let recommendationsKey = "slackChannelRecommendations"
    static var channelRecommendations: [SlackChannelRecommendation] { read([SlackChannelRecommendation].self, key: recommendationsKey) ?? [] }

    static var identity: SlackIdentity? { read(SlackIdentity.self, key: accountKey) }
    static var groups: [SlackUserGroup] { read([SlackUserGroup].self, key: groupsKey) ?? [] }
    static var selectedGroupID: String? { UserDefaults.standard.string(forKey: selectedGroupKey) }
    static var selectedGroup: SlackUserGroup? { groups.first { $0.id == selectedGroupID } }
    static var channels: [SlackChannel] { read([SlackChannel].self, key: channelsKey) ?? [] }
    static var selectedChannels: [SlackChannel] { let ids = Set(selectedChannelIDs); return channels.filter { ids.contains($0.id) } }
    static var allJoinedPublicChannels: Bool { UserDefaults.standard.bool(forKey: allJoinedKey) }
    static var selectedChannelIDs: [String] { SlackChannelCoverage.resolve(channels: channels, manualIDs: UserDefaults.standard.stringArray(forKey: selectedChannelsKey) ?? [], allJoined: allJoinedPublicChannels) }
    static func setAllJoinedPublicChannels(_ enabled: Bool) {
        try? changeFeature(channelRevision) {
            UserDefaults.standard.set(enabled, forKey: allJoinedKey)
            UserDefaults.standard.removeObject(forKey: mentionSuccessKey)
        }
    }
    static var channelListIncomplete: Bool { UserDefaults.standard.bool(forKey: channelListIncompleteKey) }
    static var lastMembershipSuccess: Date? { UserDefaults.standard.object(forKey: membershipSuccessKey) as? Date }
    static var lastMentionSuccess: Date? { UserDefaults.standard.object(forKey: mentionSuccessKey) as? Date }
    static var setuSenderID: String? { UserDefaults.standard.string(forKey: setuSenderIDKey) }
    static var hasStatusWriteToken: Bool {
        guard let identity else { return false }
        return ConnectorCredentialStore.contains(service: statusWriteService, account: SlackStatusCredentialScope.keychainAccount(teamID: identity.teamID, userID: identity.userID))
    }

    static func connectStatusWriteToken(_ token: String) async throws {
        try await ProviderReadScope.$leases.withValue([connectionReadLease]) {
        try ProviderReadScope.validate()
        guard let currentIdentity = identity, !token.isEmpty else {
            throw OnCallConnectorError.missingSetup("Connect the read-only Slack account before setting up a separate status token.")
        }
        let response: SlackAuthResponse = try await slackRequest("auth.test", token: token)
        guard response.ok, response.user_id == currentIdentity.userID, response.team_id == currentIdentity.teamID else {
            throw OnCallConnectorError.api("The status token must identify the same Slack user and workspace as the connected read-only account.")
        }
        // Discard the old workspace-only entry: it has no recorded user scope
        // and must never be silently reused after an account switch.
        try ProviderReadScope.commit {
            try removeLegacyStatusWriteToken(teamID: currentIdentity.teamID)
            try storeStatusWriteToken(token, identity: currentIdentity)
        }
        }
    }

    static func disconnectStatusWriteToken() throws {
        guard let identity else { return }
        for query in [statusWriteQuery(identity: identity), legacyStatusWriteQuery(teamID: identity.teamID)] {
            let status = ConnectorCredentialStore.delete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw OnCallConnectorError.keychain(status) }
        }
    }

    static func applyApprovedStatusAction(_ approval: LocalWorkAssistantApproval, proposal: LocalWorkAssistantProposal, at now: Date = .now) async throws {
        guard approval.authorizes(proposal, at: now), let identity else {
            throw LocalWorkAssistantActionError.proposalExpired
        }
        let token = try await readStatusWriteToken(identity: identity)
        guard Self.identity?.userID == identity.userID, Self.identity?.teamID == identity.teamID,
              approval.authorizes(proposal, at: .now) else { throw LocalWorkAssistantActionError.proposalExpired }
        let payload: SlackStatusProfile
        switch approval.action {
        case .setSlackStatus(let text, let emoji, let expiresAt):
            payload = try SlackStatusProfile(text: text, emoji: emoji, expiration: expiresAt)
        case .clearSlackStatus:
            payload = try SlackStatusProfile(text: "", emoji: "", expiration: nil)
        default:
            throw OnCallConnectorError.api("This Slack status action is unsupported.")
        }
        try await SlackStatusAPIClient.set(profile: payload, token: token)
    }

    static func selectSetuSenderID(_ rawValue: String?) -> Bool {
        let parentLease = connectionReadLease
        let value = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard value == nil || value?.isEmpty == true || value.map(SlackSetuTriageParser.isValidSenderID) == true else { return false }
        if value != setuSenderID {
            do { try changeFeature(channelRevision, parentLease: parentLease) {
                if let value, !value.isEmpty { UserDefaults.standard.set(value, forKey: setuSenderIDKey) }
                else { UserDefaults.standard.removeObject(forKey: setuSenderIDKey) }
                UserDefaults.standard.removeObject(forKey: mentionSuccessKey)
            } } catch { return false }
        }
        return true
    }

    static func connect(token: String) async throws -> (SlackIdentity, [SlackUserGroup]) {
        let expected = connectionRevision.beginReplacement()
        return try await scopedRead("connection", expectedConnection: expected) { try await connectAttemptScoped(token: token, expectedRevision: expected) }
    }

    private static func connectAttemptScoped(token: String, expectedRevision: UInt64) async throws -> (SlackIdentity, [SlackUserGroup]) {
        let auth: SlackAuthResponse = try await slackRequest("auth.test", token: token)
        guard auth.ok, let userID = auth.user_id, let userName = auth.user, let teamID = auth.team_id, let teamName = auth.team else {
            throw OnCallConnectorError.api("Slack could not identify this user token. Use a Slack user token with usergroups:read.")
        }
        let groupResponse: SlackGroupsResponse = try await slackRequest("usergroups.list?include_disabled=false", token: token)
        guard groupResponse.ok else { throw OnCallConnectorError.api("Slack could not list user groups. Check that the token includes usergroups:read.") }
        let identity = SlackIdentity(userID: userID, userName: userName, teamID: teamID, teamName: teamName)
        let groups = (groupResponse.usergroups ?? []).map { SlackUserGroup(id: $0.id, name: $0.name, handle: $0.handle ?? "") }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let published = try connectionRevision.completeReplacement(ifCurrent: expectedRevision) {
        if let previous = Self.identity, previous.teamID != teamID || previous.userID != userID {
            UserDefaults.standard.removeObject(forKey: allJoinedKey)
            UserDefaults.standard.removeObject(forKey: selectedGroupKey)
            UserDefaults.standard.removeObject(forKey: channelsKey)
            UserDefaults.standard.removeObject(forKey: selectedChannelsKey)
            UserDefaults.standard.removeObject(forKey: channelListIncompleteKey)
            UserDefaults.standard.removeObject(forKey: membershipSuccessKey)
            UserDefaults.standard.removeObject(forKey: mentionSuccessKey)
            UserDefaults.standard.removeObject(forKey: setuSenderIDKey)
            UserDefaults.standard.removeObject(forKey: recommendationsKey)
        }
        try store(token, key: teamID)
        UserDefaults.standard.removeObject(forKey: membershipSuccessKey)
        UserDefaults.standard.removeObject(forKey: mentionSuccessKey)
        save(identity, key: accountKey)
        save(groups, key: groupsKey)
        if selectedGroupID == nil || !groups.contains(where: { $0.id == selectedGroupID }) {
            UserDefaults.standard.set(groups.first?.id, forKey: selectedGroupKey)
        }
        }
        try SlackPrivateConnector.publicAccountDidChange(to: identity, parentLease: connectionRevision.readLease(expected: published.revision))
        return (identity, groups)
    }

    static func selectGroup(id: String) {
        let parentLease = connectionReadLease
        guard groups.contains(where: { $0.id == id }) else { return }
        guard selectedGroupID != id else { return }
        try? changeFeature(membershipRevision, parentLease: parentLease) {
            UserDefaults.standard.set(id, forKey: selectedGroupKey)
            UserDefaults.standard.removeObject(forKey: membershipSuccessKey)
        }
    }

    static func selectChannels(ids: [String]) {
        let parentLease = connectionReadLease
        let available = Set(channels.filter { !$0.isPrivate }.map(\.id))
        var seen = Set<String>()
        let selected = ids.filter { available.contains($0) && seen.insert($0).inserted }
        if selected != selectedChannelIDs || allJoinedPublicChannels {
            try? changeFeature(channelRevision, parentLease: parentLease) {
                UserDefaults.standard.set(false, forKey: allJoinedKey)
                UserDefaults.standard.set(selected, forKey: selectedChannelsKey)
                UserDefaults.standard.removeObject(forKey: mentionSuccessKey)
            }
        }
    }

    static func refreshPublicChannels() async throws -> [SlackChannel] {
        return try await scopedRead("directory") { try await refreshPublicChannelsAttemptScoped() }
    }

    private static func refreshPublicChannelsAttemptScoped() async throws -> [SlackChannel] {
        guard let identity else { throw OnCallConnectorError.missingSetup("Connect Slack before selecting channels.") }
        let token = try await readToken(key: identity.teamID)
        var cursor: String?
        var seenCursors = Set<String>()
        var incomplete = false
        var values: [SlackChannel] = []
        for _ in 0..<5 {
            let response: SlackConversationsListResponse = try await slackRequest(
                SlackJoinedChannelDirectory.path(cursor: cursor), token: token
            )
            guard response.ok else { throw slackAPIError(response.error, operation: .listChannels) }
            values.append(contentsOf: (response.channels ?? []).compactMap(\.publicChannel))
            let next = response.response_metadata?.next_cursor?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let next, !next.isEmpty else { incomplete = false; break }
            incomplete = true
            guard seenCursors.insert(next).inserted else { break }
            cursor = next
        }
        guard Self.identity?.teamID == identity.teamID, Self.identity?.userID == identity.userID else { throw CancellationError() }
        var seen = Set<String>()
        let unique = values.filter { seen.insert($0.id).inserted }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        try ProviderReadScope.commit {
            save(unique, key: channelsKey)
            UserDefaults.standard.set(incomplete, forKey: channelListIncompleteKey)
        }
        if !allJoinedPublicChannels { selectChannels(ids: selectedChannelIDs) }
        return unique
    }

    /// Explicit auto-pick action: bounded API sampling, local rules, no training
    /// archive. Only channel IDs/names and short reasons survive this call.
    static func autoSelectChannels(context: SlackRelevanceContext, now: Date = .now) async throws -> (selected: [SlackChannelRecommendation], inspected: Int, partial: Int, warning: String?) {
        return try await scopedRead("directory") { try await autoSelectChannelsAttemptScoped(context: context, now: now) }
    }

    private static func autoSelectChannelsAttemptScoped(context: SlackRelevanceContext, now: Date = .now) async throws -> (selected: [SlackChannelRecommendation], inspected: Int, partial: Int, warning: String?) {
        try NetworkAccessPolicy.requireOnline()
        guard let identity else { throw OnCallConnectorError.missingSetup("Connect Slack first.") }
        let originalChannelRevision = channelRevision.current()
        let available = try await refreshPublicChannels()
        guard channelRevision.current() == originalChannelRevision else { throw ProviderReadScopeError.changed }
        let selectionLease = channelRevision.readLease(expected: originalChannelRevision)
        return try await ProviderReadScope.$leases.withValue(ProviderReadScope.leases + [selectionLease]) {
        let originalSelection = selectedChannelIDs
        let candidates = Array(SlackChannelRelevance.ranked(channels: available, context: context).prefix(SlackChannelRelevance.maximumCandidates))
        guard !candidates.isEmpty else {
            throw OnCallConnectorError.missingSetup("No strong channel matches yet. Refresh your MRs, or search for a channel below. Existing selections were kept.")
        }
        let token = try await readToken(key: identity.teamID)
        var activity: [SlackChannelActivityEvidence] = []
        var inspected = 0
        var partial = 0
        var warning: String?
        let since = now.addingTimeInterval(-SlackChannelRelevance.lookback)
        for candidate in candidates {
            do {
                var components = URLComponents()
                components.queryItems = [URLQueryItem(name: "channel", value: candidate.channel.id),
                    URLQueryItem(name: "limit", value: String(SlackChannelRelevance.maximumHistoryMessages)),
                    URLQueryItem(name: "oldest", value: String(since.timeIntervalSince1970))]
                let response: SlackConversationHistoryResponse = try await slackRequest("conversations.history", token: token, method: "POST", formBody: components.percentEncodedQuery)
                guard response.ok else { throw slackAPIError(response.error, operation: .readHistory) }
                let messages = (response.messages ?? []).prefix(SlackChannelRelevance.maximumHistoryMessages).filter {
                    guard let seconds = Double($0.ts), seconds.isFinite else { return false }
                    return seconds >= since.timeIntervalSince1970 && seconds <= now.timeIntervalSince1970
                }
                activity.append(SlackChannelActivityEvidence(channelID: candidate.channel.id,
                    directMentions: messages.filter { ($0.text ?? "").contains("<@\(identity.userID)>") }.count,
                    ownMessages: messages.filter { $0.user == identity.userID && $0.bot_id == nil }.count))
                inspected += 1
                if response.has_more != false { partial += 1 }
            } catch {
                warning = "History sampling stopped: \(error.localizedDescription) Selection uses available context; unread channels are not assumed quiet."
                break
            }
        }
        guard Self.identity?.teamID == identity.teamID, Self.identity?.userID == identity.userID,
              selectedChannelIDs == originalSelection, channelRevision.current() == originalChannelRevision else { throw OnCallConnectorError.api("Slack account or selections changed. Auto-pick results were discarded.") }
        let ranked = SlackChannelRelevance.ranked(channels: available, context: context, activity: activity)
        try ProviderReadScope.validate()
        _ = try ProviderReadScope.completeReplacement(selectionLease) {
            UserDefaults.standard.set(false, forKey: allJoinedKey)
            UserDefaults.standard.set(ranked.map(\.channel.id), forKey: selectedChannelsKey)
            UserDefaults.standard.removeObject(forKey: mentionSuccessKey)
            save(ranked, key: recommendationsKey)
        }
        return (ranked, inspected, partial, warning)
        }
    }

    static func refreshSelectedMentions(since: Date = Date().addingTimeInterval(-24 * 60 * 60), now: Date = .now) async throws -> (signals: [SlackMentionSignal], setuSignals: [SlackSetuTriageSignal], securitySignals: [SlackSecuritySignal], inspectedChannels: Int, partialChannels: Int) {
        return try await scopedRead("mentions") { try await refreshSelectedMentionsAttemptScoped(since: since, now: now) }
    }

    private static func refreshSelectedMentionsAttemptScoped(since: Date = Date().addingTimeInterval(-24 * 60 * 60), now: Date = .now) async throws -> (signals: [SlackMentionSignal], setuSignals: [SlackSetuTriageSignal], securitySignals: [SlackSecuritySignal], inspectedChannels: Int, partialChannels: Int) {
        do {
            let result = try await refreshSelectedMentionsAttempt(since: since, now: now)
            try ProviderReadScope.validate()
            let completedScope = mentionScope
            try ProviderReadScope.commit { lastMentionReadScope = completedScope }
            try ProviderReadScope.commit { SourceSyncLedger.recordBestEffort(source: "Slack mentions", outcome: result.partialChannels > 0 ? .partial : .success, at: now) }
            return result
        } catch {
            try? ProviderReadScope.commit { SourceSyncLedger.recordBestEffort(source: "Slack mentions", outcome: .unavailable, at: now) }
            throw error
        }
    }

    /// Fetches a small, one-time context sample only from the user's selected
    /// joined public channels. Message text is returned to the caller for the
    /// visible preview and local model request; this method does not persist it.
    static func fetchSelectedAssistantContext(since: Date = Calendar.current.startOfDay(for: .now), through: Date = .now) async throws -> SlackAssistantContext {
        try SlackAssistantWindow.validate(since: since, through: through)
        return try await scopedRead("mentions") { try await fetchSelectedAssistantContextAttemptScoped(since: since, through: through) }
    }

    private static func fetchSelectedAssistantContextAttemptScoped(since: Date, through: Date) async throws -> SlackAssistantContext {
        guard let identity else { throw OnCallConnectorError.missingSetup("Connect Slack before asking about channel messages.") }
        let selected = selectedChannels
        guard !selected.isEmpty else { throw OnCallConnectorError.missingSetup("Choose joined public channels in Connections first.") }
        let selectedIDs = selected.map(\.id)
        let token = try await readToken(key: identity.teamID)
        return try await SlackConversationContextReader.read(conversations: selected.map { .init(id: $0.id, label: $0.name) }, teamID: identity.teamID, userID: identity.userID, aliases: SlackPrivateConnector.aliases, directMessage: false, since: since, through: through, validate: {
            try ProviderReadScope.validate()
            guard Self.identity?.teamID == identity.teamID, Self.identity?.userID == identity.userID, Set(selectedChannelIDs) == Set(selectedIDs) else { throw ProviderReadScopeError.changed }
        }, classifyFailure: contextFailureDisposition, request: { input in
            var query = URLComponents(); query.queryItems = input.fields
            return try await slackRequest(input.method.rawValue, token: token, method: "POST", formBody: query.percentEncodedQuery, timeoutInterval: input.timeout)
        })
    }

    static func contextFailureDisposition(_ error: Error) -> SlackContextFailureDisposition {
        if error is NetworkAccessError || error is ConnectorCredentialError || error is ProviderReadScopeError { return .abort }
        if let error = error as? OnCallConnectorError {
            switch error {
            case .rateLimited: return .stop
            case .unauthorized, .forbidden, .keychain, .missingSetup: return .abort
            default: break
            }
        }
        return .skip
    }

    private static func refreshSelectedMentionsAttempt(since: Date, now: Date) async throws -> (signals: [SlackMentionSignal], setuSignals: [SlackSetuTriageSignal], securitySignals: [SlackSecuritySignal], inspectedChannels: Int, partialChannels: Int) {
        guard let identity else { throw OnCallConnectorError.missingSetup("Connect Slack first.") }
        let requestedTeamID = identity.teamID
        let selected = selectedChannels
        let requestedChannelIDs = selected.map(\.id)
        let requestedSetuSenderID = setuSenderID
        guard !selected.isEmpty else { throw OnCallConnectorError.missingSetup("Choose at least one public Slack channel in Connections.") }
        let token = try await readToken(key: identity.teamID)
        var signals: [SlackMentionSignal] = []
        var setuSignals: [SlackSetuTriageSignal] = []
        var securitySignals: [SlackSecuritySignal] = []
        var partialChannels = 0
        var inspectedChannels = 0
        let startedAt = Date.now
        channelLoop: for (channelIndex, channel) in selected.enumerated() {
            if Date.now.timeIntervalSince(startedAt) > 55 { partialChannels += selected.count - channelIndex; break }
            do {
            var cursor: String?
            var seenCursors = Set<String>()
            var channelIsPartial = false
            pageLoop: for pageIndex in 0..<SlackHistoryPagination.maximumPagesPerChannel {
                var queryItems = [
                    URLQueryItem(name: "channel", value: channel.id),
                    URLQueryItem(name: "limit", value: "100"),
                    URLQueryItem(name: "oldest", value: String(since.timeIntervalSince1970)),
                    URLQueryItem(name: "inclusive", value: "true")
                ]
                if let cursor { queryItems.append(URLQueryItem(name: "cursor", value: cursor)) }
                var components = URLComponents()
                components.queryItems = queryItems
                let body = components.percentEncodedQuery ?? ""
                let response: SlackConversationHistoryResponse = try await slackRequest("conversations.history", token: token, method: "POST", formBody: body)
                guard response.ok else { throw slackAPIError(response.error, operation: .readHistory) }
                let candidates = (response.messages ?? []).map { SlackMessageCandidate(timestamp: $0.ts, text: $0.text ?? "", userID: $0.user, botID: $0.bot_id) }
                signals.append(contentsOf: SlackSignalParser.directMentions(messages: candidates, userID: identity.userID, channel: channel, teamID: identity.teamID, since: since, now: now))
                securitySignals.append(contentsOf: SlackSecuritySignalParser.signals(messages: candidates, channel: channel, teamID: identity.teamID, since: since, now: now))
                if let requestedSetuSenderID {
                    setuSignals.append(contentsOf: SlackSetuTriageParser.signals(messages: candidates, senderID: requestedSetuSenderID, channel: channel, teamID: identity.teamID, since: since, now: now))
                }
                switch SlackHistoryPagination.decision(
                    hasMore: response.has_more,
                    nextCursor: response.response_metadata?.next_cursor,
                    seenCursors: seenCursors,
                    pageIndex: pageIndex
                ) {
                case .complete:
                    break pageLoop
                case .partial:
                    channelIsPartial = true
                    break pageLoop
                case .next(let nextCursor):
                    seenCursors.insert(nextCursor)
                    cursor = nextCursor
                }
            }
            if channelIsPartial { partialChannels += 1 }
            inspectedChannels += 1
            } catch {
                if inspectedChannels == 0 { throw error }
                partialChannels += selected.count - channelIndex
                break channelLoop
            }
        }
        guard SlackConnector.identity?.teamID == requestedTeamID,
              SlackConnector.identity?.userID == identity.userID,
              Set(SlackConnector.selectedChannelIDs) == Set(requestedChannelIDs),
              SlackConnector.setuSenderID == requestedSetuSenderID else {
            throw OnCallConnectorError.missingSetup("Slack connection or channel selection changed during refresh; results were discarded.")
        }
        try ProviderReadScope.validate()
        try ProviderReadScope.commit { UserDefaults.standard.set(Date(), forKey: mentionSuccessKey) }
        return (signals.sorted { $0.timestamp > $1.timestamp }, setuSignals.sorted { $0.timestamp > $1.timestamp }, securitySignals.sorted { $0.timestamp > $1.timestamp }, inspectedChannels, partialChannels)
    }

    static func messagePermalink(channel: String, timestamp: String) async throws -> URL {
        return try await scopedRead("mentions") { try await messagePermalinkAttemptScoped(channel: channel, timestamp: timestamp) }
    }

    private static func messagePermalinkAttemptScoped(channel: String, timestamp: String) async throws -> URL {
        guard let identity, selectedChannels.contains(where: { $0.id == channel && !$0.isPrivate }),
              let query = SlackMessagePermalink.query(channel: channel, timestamp: timestamp) else { throw OnCallConnectorError.invalidResponse }
        func stillSelected() -> Bool {
            Self.identity?.teamID == identity.teamID && Self.identity?.userID == identity.userID && selectedChannels.contains(where: { $0.id == channel && !$0.isPrivate })
        }
        let token = try await readToken(key: identity.teamID)
        guard stillSelected() else { throw CancellationError() }
        struct Response: Decodable, Sendable { let ok: Bool; let permalink: String? }
        let response: Response = try await slackRequest("chat.getPermalink?"+query, token: token)
        guard stillSelected(), response.ok, let raw = response.permalink,
              let url = SlackMessagePermalink.validatedURL(raw, channel: channel, timestamp: timestamp) else {
            throw OnCallConnectorError.api("Slack could not return this message link. Open the selected channel instead.")
        }
        return url
    }

    static func isCurrentUserInSelectedGroup() async throws -> Bool {
        return try await scopedRead("membership") { try await isCurrentUserInSelectedGroupAttemptScoped() }
    }

    private static func isCurrentUserInSelectedGroupAttemptScoped() async throws -> Bool {
        do {
            guard let identity, let group = selectedGroup else { throw OnCallConnectorError.missingSetup("Connect Slack and choose the on-call user group first.") }
            let token = try await readToken(key: identity.teamID)
            let response: SlackMembersResponse = try await slackRequest("usergroups.users.list?usergroup=\(group.id)", token: token)
            guard response.ok, let users = response.users else {
                throw OnCallConnectorError.api("Slack could not read this group’s membership. Check usergroups:read access.")
            }
            try ProviderReadScope.validate()
            try ProviderReadScope.commit {
                UserDefaults.standard.set(Date(), forKey: membershipSuccessKey)
                SourceSyncLedger.recordBestEffort(source: "Slack membership", outcome: .success)
            }
            return users.contains(identity.userID)
        } catch {
            try? ProviderReadScope.commit { SourceSyncLedger.recordBestEffort(source: "Slack membership", outcome: .unavailable) }
            throw error
        }
    }

    static func disconnect() throws {
        let expected = connectionRevision.beginReplacement()
        try SlackPrivateConnector.disconnect(parentLease: connectionRevision.readLease(expected: expected))
        try connectionRevision.perform(ifCurrent: expected) {
        if let identity {
            try removeToken(key: identity.teamID)
            try disconnectStatusWriteToken()
        }
        UserDefaults.standard.removeObject(forKey: accountKey)
        UserDefaults.standard.removeObject(forKey: groupsKey)
        UserDefaults.standard.removeObject(forKey: selectedGroupKey)
        UserDefaults.standard.removeObject(forKey: channelsKey)
        UserDefaults.standard.removeObject(forKey: selectedChannelsKey)
        UserDefaults.standard.removeObject(forKey: allJoinedKey)
        UserDefaults.standard.removeObject(forKey: channelListIncompleteKey)
        UserDefaults.standard.removeObject(forKey: membershipSuccessKey)
        UserDefaults.standard.removeObject(forKey: mentionSuccessKey)
        UserDefaults.standard.removeObject(forKey: setuSenderIDKey)
        UserDefaults.standard.removeObject(forKey: recommendationsKey)
        }
    }

    private enum SlackOperation { case listChannels, readHistory }

    /// The separately entered private-read token is never substituted for the
    /// existing public/read or status-write token.
    static func optionalPrivateRead<T: Decodable & Sendable>(_ method: String, token: String, fields: [URLQueryItem] = [], timeoutInterval: TimeInterval = 20) async throws -> T {
        guard ["auth.test", "users.conversations", "users.info", "conversations.history", "conversations.replies"].contains(method) else { throw OnCallConnectorError.invalidResponse }
        var query = URLComponents(); query.queryItems = fields
        return try await slackRequest(method, token: token, method: "POST", formBody: query.percentEncodedQuery, timeoutInterval: timeoutInterval)
    }

    private static func slackAPIError(_ code: String?, operation: SlackOperation) -> OnCallConnectorError {
        switch code {
        case "missing_scope":
            switch operation {
            case .listChannels: return .api("Slack needs channels:read to list public channels. Add the scope to your Slack app and reinstall it to the workspace.")
            case .readHistory: return .api("Slack needs channels:history to inspect selected public-channel messages. Add the scope to your Slack app and reinstall it to the workspace.")
            }
        case "not_in_channel", "channel_not_found": return .api("Slack no longer exposes one selected channel. Reload the public-channel list and choose channels you have joined.")
        case "ratelimited": return .api("Slack is rate limiting this request. Wait before refreshing again.")
        default: return .api("Slack could not complete this read-only request (\(code ?? "unknown_error")).")
        }
    }

    private static func slackRequest<T: Decodable & Sendable>(_ path: String, token: String, method: String = "GET", formBody: String? = nil, timeoutInterval: TimeInterval = 20) async throws -> T {
        try NetworkAccessPolicy.requireOnline()
        // Callers encode individual query values. Encoding the whole path
        // again corrupts opaque pagination cursors by escaping '%' twice.
        guard let url = URL(string: "https://slack.com/api/\(path)"), url.host == "slack.com", url.scheme == "https" else { throw OnCallConnectorError.invalidResponse }
        var request = URLRequest(url: url)
        ProviderRequestPolicy.disableCaching(for: &request)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let formBody {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = formBody.data(using: .utf8)
        }
        request.timeoutInterval = max(1, min(20, timeoutInterval))
        let (data, response) = try await BoundedHTTPResponseReader.read(request, using: .shared, maximumBytes: 2 * 1_024 * 1_024, delegate: ProviderRedirectBlocker())
        if response.statusCode == 401 { throw OnCallConnectorError.unauthorized("Slack") }
        if response.statusCode == 403 { throw OnCallConnectorError.forbidden("Slack") }
        if response.statusCode == 429 {
            let headers = response.allHeaderFields.reduce(into: [String: String]()) { result, pair in
                if let key = pair.key as? String, let value = pair.value as? String { result[key] = value }
            }
            throw OnCallConnectorError.rateLimited(service: "Slack", retryAt: HTTPRetryAfter.retryDate(headers: headers))
        }
        guard (200..<300).contains(response.statusCode) else { throw OnCallConnectorError.api("Slack returned HTTP \(response.statusCode).") }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }
    private static func read<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
    }
    private static func store(_ token: String, key: String) throws {
        var item = query(key)
        let current = SecItemCopyMatching(item as CFDictionary, nil)
        let value = Data(token.utf8)
        let status: OSStatus
        if current == errSecSuccess { status = ConnectorCredentialStore.update(item as CFDictionary, [kSecValueData as String: value] as CFDictionary) }
        else if current == errSecItemNotFound {
            item[kSecValueData as String] = value
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = ConnectorCredentialStore.add(item as CFDictionary, nil)
        } else { throw OnCallConnectorError.keychain(current) }
        guard status == errSecSuccess else { throw OnCallConnectorError.keychain(status) }
    }
    private static func readToken(key: String) async throws -> String {
        let data = try await ConnectorCredentialStore.shared.readAsync(service: service, account: key)
        guard let token = String(data: data, encoding: .utf8), !token.isEmpty else { throw ConnectorCredentialError.keychain(errSecDecode) }
        return token
    }
    private static func removeToken(key: String) throws {
        let status = ConnectorCredentialStore.delete(query(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw OnCallConnectorError.keychain(status) }
    }

    private static func statusWriteQuery(identity: SlackIdentity) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: statusWriteService, kSecAttrAccount as String: SlackStatusCredentialScope.keychainAccount(teamID: identity.teamID, userID: identity.userID)]
    }
    private static func legacyStatusWriteQuery(teamID: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: statusWriteService, kSecAttrAccount as String: teamID]
    }
    private static func removeLegacyStatusWriteToken(teamID: String) throws {
        let status = ConnectorCredentialStore.delete(legacyStatusWriteQuery(teamID: teamID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw OnCallConnectorError.keychain(status) }
    }
    private static func storeStatusWriteToken(_ token: String, identity: SlackIdentity) throws {
        var item = statusWriteQuery(identity: identity)
        let existing = SecItemCopyMatching(item as CFDictionary, nil)
        let value = Data(token.utf8)
        let status: OSStatus
        if existing == errSecSuccess { status = ConnectorCredentialStore.update(item as CFDictionary, [kSecValueData as String: value] as CFDictionary) }
        else if existing == errSecItemNotFound {
            item[kSecValueData as String] = value
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = ConnectorCredentialStore.add(item as CFDictionary, nil)
        } else { throw OnCallConnectorError.keychain(existing) }
        guard status == errSecSuccess else { throw OnCallConnectorError.keychain(status) }
    }
    private static func readStatusWriteToken(identity: SlackIdentity) async throws -> String {
        let data = try await ConnectorCredentialStore.shared.readAsync(service: statusWriteService, account: SlackStatusCredentialScope.keychainAccount(teamID: identity.teamID, userID: identity.userID))
        guard let token = String(data: data, encoding: .utf8), !token.isEmpty else { throw ConnectorCredentialError.keychain(errSecDecode) }
        return token
    }
}

@MainActor enum RootlyConnector {

    private static let connectionRevision = ConnectionRevision()
    private static let scheduleRevision = ConnectionRevision()
    private static let incidentRevision = ConnectionRevision()
    private(set) static var lastShiftReadScope: String?
    private(set) static var lastIncidentReadScope: String?
    static var shiftScope: String { scope("shifts") }
    static var incidentScope: String { scope("incidents") }
    static var hasCurrentShiftSnapshot: Bool { lastShiftReadScope == shiftScope }
    static var hasCurrentIncidentSnapshot: Bool { lastIncidentReadScope == incidentScope }
    static var currentActiveIncidents: [RootlyIncident] { hasCurrentIncidentSnapshot ? activeIncidents : [] }
    private static func scope(_ feature: String) -> String {
        let connection = String(connectionRevision.current())
        if feature == "connection" { return connection }
        let account = identity?.userID ?? ""
        if feature == "shifts" { return [connection, account, String(scheduleRevision.current()), selectedScheduleID ?? ""].joined(separator: "|") }
        if feature == "incidents" { return [connection, account, String(incidentRevision.current()), String(isActiveIncidentOptIn)].joined(separator: "|") }
        return connection+"|"+account
    }
    private static func scopedRead<T: Sendable>(_ feature: String, expectedConnection: UInt64? = nil, operation: () async throws -> T) async throws -> T {
        var leases = [connectionRevision.readLease(expected: expectedConnection)]
        if feature == "shifts" { leases.append(scheduleRevision.readLease()) }
        if feature == "incidents" { leases.append(incidentRevision.readLease()) }
        let expected = scope(feature)
        return try await ProviderReadScope.$leases.withValue(leases) {
            try ProviderReadScope.validate()
            let result = try await operation()
            if feature == "connection" { return result } // The checked publication deliberately advances its lifetime.
            try ProviderReadScope.validate()
            guard expected == scope(feature) else { throw ProviderReadScopeError.changed }
            if feature == "shifts" { lastShiftReadScope = expected }
            if feature == "incidents" { lastIncidentReadScope = expected }
            return result
        }
    }

    private static let service = "com.local.workhub.rootly"
    private static let accountKey = "rootlyIdentity"
    private static let schedulesKey = "rootlySchedules"
    private static let selectedScheduleKey = "rootlyScheduleID"
    private static let shiftSuccessKey = "rootlyShiftLastSuccess"
    private static let incidentsOptInKey = "rootlyActiveIncidentsOptIn"
    private static let incidentSuccessKey = "rootlyIncidentLastSuccess"
    private(set) static var activeIncidents: [RootlyIncident] = []
    private(set) static var activeIncidentPartial = false
    static var isActiveIncidentOptIn: Bool { UserDefaults.standard.bool(forKey: incidentsOptInKey) }
    static var lastIncidentSuccess: Date? { UserDefaults.standard.object(forKey: incidentSuccessKey) as? Date }
    static var identity: RootlyIdentity? { read(RootlyIdentity.self, key: accountKey) }
    static var schedules: [RootlySchedule] { read([RootlySchedule].self, key: schedulesKey) ?? [] }
    static var selectedScheduleID: String? { UserDefaults.standard.string(forKey: selectedScheduleKey) }
    static var selectedSchedule: RootlySchedule? { schedules.first { $0.id == selectedScheduleID } }
    static var lastShiftSuccess: Date? { UserDefaults.standard.object(forKey: shiftSuccessKey) as? Date }

    static func setActiveIncidentOptIn(_ enabled: Bool) {
        incidentRevision.invalidate {
            UserDefaults.standard.set(enabled, forKey: incidentsOptInKey)
            if !enabled { activeIncidents.removeAll(); activeIncidentPartial = false; UserDefaults.standard.removeObject(forKey: incidentSuccessKey) }
        }
    }

    static func loadActiveIncidents() async throws -> RootlyIncidentSnapshot {
        return try await scopedRead("incidents") { try await loadActiveIncidentsAttemptScoped() }
    }

    private static func loadActiveIncidentsAttemptScoped() async throws -> RootlyIncidentSnapshot {
        do {
            let snapshot = try await loadActiveIncidentsAttempt()
            try ProviderReadScope.validate()
            SourceSyncLedger.recordBestEffort(source: "Rootly incidents", outcome: snapshot.isPartial ? .partial : .success)
            return snapshot
        } catch {
            if ProviderReadScope.isCurrent { SourceSyncLedger.recordBestEffort(source: "Rootly incidents", outcome: .unavailable) }
            throw error
        }
    }

    private static func loadActiveIncidentsAttempt() async throws -> RootlyIncidentSnapshot {
        guard let requestedIdentity = identity, isActiveIncidentOptIn else { throw OnCallConnectorError.missingSetup("Enable active incident context in Connections first.") }
        let token = try await readToken(key: requestedIdentity.userID)
        let baseQuery = "incidents?filter%5Bstatus%5D%5Bin%5D=started%2Cin_triage%2Cmitigated&page%5Bsize%5D=100&sort=-updated_at"
        var cursor: String?
        var seenCursors = Set<String>()
        var incidents: [RootlyIncident] = []
        var seenIDs = Set<String>()
        var isPartial = false
        for pageIndex in 0..<RootlyIncidentPagination.maximumPages {
            let path = baseQuery + (cursor.map { "&page%5Bafter%5D=\(Self.encodeQueryValue($0))" } ?? "")
            let response: RootlyIncidentListResponse = try await request(path, token: token)
            for incident in response.data.compactMap(\.safeMetadata) where seenIDs.insert(incident.id).inserted { incidents.append(incident) }
            switch RootlyIncidentPagination.decision(
                itemCount: response.data.count,
                nextCursor: response.meta?.next_cursor,
                seenCursors: seenCursors,
                pageIndex: pageIndex
            ) {
            case .complete:
                cursor = nil
                break
            case .partial:
                cursor = nil
                isPartial = true
                break
            case .next(let next):
                seenCursors.insert(next)
                cursor = next
            }
            if cursor == nil { break }
        }
        guard identity?.userID == requestedIdentity.userID, isActiveIncidentOptIn else { return RootlyIncidentSnapshot(items: [], isPartial: false) }
        try ProviderReadScope.validate()
        activeIncidents = incidents
        activeIncidentPartial = isPartial || cursor != nil
        UserDefaults.standard.set(Date(), forKey: incidentSuccessKey)
        return RootlyIncidentSnapshot(items: incidents, isPartial: activeIncidentPartial)
    }

    private static func encodeQueryValue(_ value: String) -> String {
        let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }


    static func connect(token: String) async throws -> (RootlyIdentity, [RootlySchedule]) {
        let expected = connectionRevision.beginReplacement()
        return try await scopedRead("connection", expectedConnection: expected) { try await connectAttemptScoped(token: token, expectedRevision: expected) }
    }

    private static func connectAttemptScoped(token: String, expectedRevision: UInt64) async throws -> (RootlyIdentity, [RootlySchedule]) {
        let user: RootlySingleResponse<RootlyUserAttributes> = try await request("users/me", token: token)
        let identity = RootlyIdentity(userID: user.data.id, name: user.data.attributes.displayName, email: user.data.attributes.email)
        let scheduleResponse: RootlyCollectionResponse<RootlyScheduleAttributes> = try await request("schedules?page%5Bnumber%5D=1&page%5Bsize%5D=100", token: token)
        let schedules = scheduleResponse.data.map { RootlySchedule(id: $0.id, name: $0.attributes.name, slackGroupID: $0.attributes.slack_user_group?.id, slackGroupName: $0.attributes.slack_user_group?.name) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        _ = try connectionRevision.completeReplacement(ifCurrent: expectedRevision) {
        if Self.identity?.userID != identity.userID {
            UserDefaults.standard.removeObject(forKey: incidentsOptInKey)
            UserDefaults.standard.removeObject(forKey: selectedScheduleKey)
            UserDefaults.standard.removeObject(forKey: schedulesKey)
            UserDefaults.standard.removeObject(forKey: shiftSuccessKey)
        }
        activeIncidents = []; activeIncidentPartial = false
        UserDefaults.standard.removeObject(forKey: incidentSuccessKey)
        UserDefaults.standard.removeObject(forKey: shiftSuccessKey)
        try store(token, key: identity.userID)
        save(identity, key: accountKey); save(schedules, key: schedulesKey)
        if selectedScheduleID == nil || !schedules.contains(where: { $0.id == selectedScheduleID }) {
            UserDefaults.standard.set(schedules.first?.id, forKey: selectedScheduleKey)
        }
        }
        return (identity, schedules)
    }

    static func selectSchedule(id: String) {
        guard schedules.contains(where: { $0.id == id }) else { return }
        scheduleRevision.invalidate {
            UserDefaults.standard.set(id, forKey: selectedScheduleKey)
            UserDefaults.standard.removeObject(forKey: shiftSuccessKey)
        }
    }

    static func refreshSchedules() async throws -> (RootlyIdentity, [RootlySchedule]) {
        return try await scopedRead("directory") { try await refreshSchedulesAttemptScoped() }
    }

    private static func refreshSchedulesAttemptScoped() async throws -> (RootlyIdentity, [RootlySchedule]) {
        guard let identity else { throw OnCallConnectorError.missingSetup("Connect Rootly first.") }
        let token = try await readToken(key: identity.userID)
        let response: RootlyCollectionResponse<RootlyScheduleAttributes> = try await request("schedules?page%5Bnumber%5D=1&page%5Bsize%5D=100", token: token)
        let schedules = response.data.map { RootlySchedule(id: $0.id, name: $0.attributes.name, slackGroupID: $0.attributes.slack_user_group?.id, slackGroupName: $0.attributes.slack_user_group?.name) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        try ProviderReadScope.validate()
        save(schedules, key: schedulesKey)
        if let selectedScheduleID, !schedules.contains(where: { $0.id == selectedScheduleID }) {
            UserDefaults.standard.set(schedules.first?.id, forKey: selectedScheduleKey)
            UserDefaults.standard.removeObject(forKey: shiftSuccessKey)
        }
        return (identity, schedules)
    }

    static func loadMyShifts() async throws -> [RootlyShift] {
        return try await scopedRead("shifts") { try await loadMyShiftsAttemptScoped() }
    }

    private static func loadMyShiftsAttemptScoped() async throws -> [RootlyShift] {
        do {
            guard let identity, let schedule = selectedSchedule else { throw OnCallConnectorError.missingSetup("Connect Rootly and choose a schedule first.") }
            guard let userID = Int(identity.userID) else { throw OnCallConnectorError.api("Rootly returned a user ID format Work Hub cannot match to shifts.") }
            let token = try await readToken(key: identity.userID)
            let now = ISO8601DateFormatter().string(from: Date())
            let until = ISO8601DateFormatter().string(from: Date().addingTimeInterval(30 * 24 * 60 * 60))
            let query = "shifts?user_ids%5B%5D=\(userID)&schedule_ids%5B%5D=\(schedule.id)&from=\(now)&to=\(until)&page%5Bnumber%5D=1&page%5Bsize%5D=100"
            let response: RootlyCollectionResponse<RootlyShiftAttributes> = try await request(query, token: token)
            let shifts = response.data.map { RootlyShift(id: $0.id, scheduleID: $0.attributes.schedule_id, startsAt: $0.attributes.starts_at, endsAt: $0.attributes.ends_at, isOverride: $0.attributes.is_override ?? false) }
                .sorted { $0.startsAt < $1.startsAt }
            try ProviderReadScope.validate()
            UserDefaults.standard.set(Date(), forKey: shiftSuccessKey)
            SourceSyncLedger.recordBestEffort(source: "Rootly", outcome: .success)
            return shifts
        } catch {
            if ProviderReadScope.isCurrent { SourceSyncLedger.recordBestEffort(source: "Rootly", outcome: .unavailable) }
            throw error
        }
    }

    static func disconnect() throws {
        _ = connectionRevision.beginReplacement()
        if let identity { try removeToken(key: identity.userID) }
        UserDefaults.standard.removeObject(forKey: accountKey); UserDefaults.standard.removeObject(forKey: schedulesKey); UserDefaults.standard.removeObject(forKey: selectedScheduleKey); UserDefaults.standard.removeObject(forKey: shiftSuccessKey); UserDefaults.standard.removeObject(forKey: incidentSuccessKey); UserDefaults.standard.removeObject(forKey: incidentsOptInKey); activeIncidents.removeAll(); activeIncidentPartial = false
    }

    private static func request<T: Decodable & Sendable>(_ path: String, token: String) async throws -> T {
        try NetworkAccessPolicy.requireOnline()
        guard let url = URL(string: "https://api.rootly.com/v1/\(path)") else { throw OnCallConnectorError.invalidResponse }
        var request = URLRequest(url: url); ProviderRequestPolicy.disableCaching(for: &request); request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.api+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        let (data, response) = try await BoundedHTTPResponseReader.read(request, using: .shared, maximumBytes: 2 * 1_024 * 1_024, delegate: ProviderRedirectBlocker())
        if response.statusCode == 401 { throw OnCallConnectorError.unauthorized("Rootly") }
        if response.statusCode == 403 { throw OnCallConnectorError.forbidden("Rootly") }
        if response.statusCode == 429 {
            let headers = response.allHeaderFields.reduce(into: [String: String]()) { result, pair in
                if let key = pair.key as? String, let value = pair.value as? String { result[key] = value }
            }
            throw OnCallConnectorError.rateLimited(service: "Rootly", retryAt: HTTPRetryAfter.retryDate(headers: headers))
        }
        guard (200..<300).contains(response.statusCode) else { throw OnCallConnectorError.api("Rootly returned HTTP \(response.statusCode).") }
        return try JSONDecoder().decode(T.self, from: data)
    }
    private static func save<T: Encodable>(_ value: T, key: String) { if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) } }
    private static func read<T: Decodable>(_ type: T.Type, key: String) -> T? { guard let data = UserDefaults.standard.data(forKey: key) else { return nil }; return try? JSONDecoder().decode(type, from: data) }
    private static func query(_ key: String) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key] }
    private static func store(_ token: String, key: String) throws {
        var item = query(key); let current = SecItemCopyMatching(item as CFDictionary, nil); let value = Data(token.utf8); let status: OSStatus
        if current == errSecSuccess { status = ConnectorCredentialStore.update(item as CFDictionary, [kSecValueData as String: value] as CFDictionary) }
        else if current == errSecItemNotFound { item[kSecValueData as String] = value; item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly; status = ConnectorCredentialStore.add(item as CFDictionary, nil) }
        else { throw OnCallConnectorError.keychain(current) }
        guard status == errSecSuccess else { throw OnCallConnectorError.keychain(status) }
    }
    private static func readToken(key: String) async throws -> String {
        let data = try await ConnectorCredentialStore.shared.readAsync(service: service, account: key)
        guard let token = String(data: data, encoding: .utf8), !token.isEmpty else { throw ConnectorCredentialError.keychain(errSecDecode) }
        return token
    }
    private static func removeToken(key: String) throws { let status = ConnectorCredentialStore.delete(query(key) as CFDictionary); guard status == errSecSuccess || status == errSecItemNotFound else { throw OnCallConnectorError.keychain(status) } }
}

private struct SlackAuthResponse: Decodable, Sendable { let ok: Bool; let user_id: String?; let user: String?; let team_id: String?; let team: String? }
private struct SlackGroupsResponse: Decodable, Sendable { let ok: Bool; let usergroups: [SlackGroupWire]? }
private struct SlackGroupWire: Decodable, Sendable { let id: String; let name: String; let handle: String? }
private struct SlackMembersResponse: Decodable, Sendable { let ok: Bool; let users: [String]? }
private struct SlackConversationsListResponse: Decodable, Sendable {
    let ok: Bool
    let error: String?
    let channels: [SlackJoinedChannelResource]?
    let response_metadata: SlackResponseMetadata?
}
private struct SlackResponseMetadata: Decodable, Sendable { let next_cursor: String? }
private typealias SlackConversationHistoryResponse = SlackConversationReadPage
private struct RootlySingleResponse<T: Decodable & Sendable>: Decodable, Sendable { let data: RootlyResource<T> }
private struct RootlyCollectionResponse<T: Decodable & Sendable>: Decodable, Sendable { let data: [RootlyResource<T>] }
private struct RootlyResource<T: Decodable & Sendable>: Decodable, Sendable { let id: String; let attributes: T }
private struct RootlyUserAttributes: Decodable, Sendable {
    let name: String?
    let first_name: String?
    let last_name: String?
    let email: String?
    var displayName: String { name ?? [first_name, last_name].compactMap { $0 }.joined(separator: " ") }
}
private struct RootlyScheduleAttributes: Decodable, Sendable { let name: String; let slack_user_group: RootlySlackGroupWire? }
private struct RootlySlackGroupWire: Decodable, Sendable { let id: String?; let name: String? }
private struct RootlyShiftAttributes: Decodable, Sendable { let schedule_id: String; let starts_at: String; let ends_at: String; let is_override: Bool? }

private final class ProviderRedirectBlocker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
