import AppKit
import SwiftUI
import Security
import WorkHubCore

struct SlackPrivateConversation: Codable, Identifiable, Sendable {
    let id: String
    let label: String
}

enum SlackPrivateConnector {
    private static let revision = ConnectionRevision()
    private static func scopedRead<T: Sendable>(_ operation: () async throws -> T) async throws -> T {
        try await ProviderReadScope.$leases.withValue(ProviderReadScope.leases + [SlackConnector.connectionReadLease, revision.readLease()]) {
            try ProviderReadScope.validate()
            let result = try await operation()
            try ProviderReadScope.validate()
            return result
        }
    }
    private static let service = "com.local.workhub.slack-private-read"
    private static let settingsKey = "slackPrivateReadConfiguration"
    private struct Configuration: Codable {
        var generation: UUID
        let teamID: String
        let userID: String
        var conversations: [SlackPrivateConversation]
        var nextCursor: String?
        var seenCursors: [String]
        var selected: [String]
    }
    private static var rawConfig: Configuration? {
        guard let data = UserDefaults.standard.data(forKey: settingsKey) else { return nil }
        return try? JSONDecoder().decode(Configuration.self, from: data)
    }
    private static var config: Configuration? {
        guard let value = rawConfig, value.teamID == SlackConnector.identity?.teamID, value.userID == SlackConnector.identity?.userID else { return nil }
        return value
    }
    static var conversations: [SlackPrivateConversation] { config?.conversations ?? [] }
    static var selectedIDs: [String] { config?.selected ?? [] }
    static var isConfigured: Bool { config != nil }
    static var hasMoreConversations: Bool { config?.nextCursor != nil }
    static var scopeVersion: UUID? { config?.generation }
    static var aliases: [String] { (UserDefaults.standard.string(forKey: "slackExplicitNameAliases") ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { (3...60).contains($0.count) }.prefix(4).map { $0 } }
    private static func account(_ identity: SlackIdentity) -> String { identity.teamID+":"+identity.userID }
    private static func query(_ key: String) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key] }
    private static func same(_ identity: SlackIdentity) -> Bool { SlackConnector.identity?.teamID == identity.teamID && SlackConnector.identity?.userID == identity.userID }

    private static func directoryPage(token: String, cursor: String?, identity: SlackIdentity, expectedScope: UUID?) async throws -> (values: [SlackPrivateConversation], cursor: String?) {
        struct Conversation: Decodable, Sendable { let id: String; let user: String?; let is_im: Bool? }
        struct Directory: Decodable, Sendable {
            struct Metadata: Decodable, Sendable { let next_cursor: String? }
            let ok: Bool; let channels: [Conversation]?; let error: String?; let response_metadata: Metadata?
        }
        var fields: [URLQueryItem] = [.init(name: "types", value: "im"), .init(name: "limit", value: "20"), .init(name: "exclude_archived", value: "true")]
        if let cursor { fields.append(.init(name: "cursor", value: cursor)) }
        let directory: Directory = try await SlackConnector.optionalPrivateRead("users.conversations", token: token, fields: fields)
        guard directory.ok else { throw OnCallConnectorError.missingSetup("Slack needs im:read to list DMs. Reinstall your Slack app with the disclosed private-read scopes; your public connection is unchanged.") }
        struct UserResponse: Decodable, Sendable {
            struct User: Decodable, Sendable {
                struct Profile: Decodable, Sendable { let display_name: String?; let real_name: String? }
                let id: String; let name: String?; let profile: Profile?
            }
            let ok: Bool; let user: User?
        }
        var values: [SlackPrivateConversation] = []
        guard let channels = directory.channels else { throw OnCallConnectorError.invalidResponse }
        for item in channels.prefix(20) where item.is_im == true && item.id.range(of: "^D[A-Z0-9]+$", options: .regularExpression) != nil {
            guard same(identity), expectedScope == nil || expectedScope == scopeVersion else { throw CancellationError() }
            var label = "DM with "+(item.user ?? item.id)
            if let user = item.user {
                let response: UserResponse = try await SlackConnector.optionalPrivateRead("users.info", token: token, fields: [.init(name: "user", value: user)])
                if response.ok, response.user?.id == user {
                    let names = [response.user?.profile?.display_name, response.user?.profile?.real_name, response.user?.name]
                    if let name = names.compactMap({ $0 }).first(where: { !$0.isEmpty }) { label = String(name.prefix(100)) }
                }
            }
            values.append(.init(id: item.id, label: label))
        }
        let cursor = directory.response_metadata?.next_cursor?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (cursor?.utf8.count ?? 0) <= 8192 else { throw OnCallConnectorError.invalidResponse }
        return (values, cursor.flatMap { $0.isEmpty ? nil : $0 })
    }

    static func connect(token raw: String) async throws {
        let ownLease = revision.readLease(expected: revision.beginReplacement())
        try await ProviderReadScope.$leases.withValue([SlackConnector.connectionReadLease, ownLease]) {
        try ProviderReadScope.validate()
        guard let identity = SlackConnector.identity else { throw OnCallConnectorError.missingSetup("Connect your normal Slack account first.") }
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.hasPrefix("xoxp-"), !token.contains(where: \.isWhitespace) else { throw OnCallConnectorError.missingSetup("Enter a Slack user token in this secure field only.") }
        struct Auth: Decodable, Sendable { let ok: Bool; let user_id: String?; let team_id: String? }
        let auth: Auth = try await SlackConnector.optionalPrivateRead("auth.test", token: token)
        guard auth.ok, auth.user_id == identity.userID, auth.team_id == identity.teamID, same(identity) else { throw OnCallConnectorError.missingSetup("This token must belong to your connected Slack user and workspace.") }
        let page = try await directoryPage(token: token, cursor: nil, identity: identity, expectedScope: nil)
        _ = try ProviderReadScope.completeReplacement(ownLease) {
        guard same(identity) else { throw ProviderReadScopeError.changed }
        var item = query(account(identity)); item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let lookup = SecItemCopyMatching(query(account(identity)) as CFDictionary, nil)
        let status = lookup == errSecSuccess ? ConnectorCredentialStore.update(query(account(identity)) as CFDictionary, [kSecValueData as String: Data(token.utf8)] as CFDictionary) : lookup == errSecItemNotFound ? ConnectorCredentialStore.add(item as CFDictionary, nil) : lookup
        guard status == errSecSuccess else { throw ConnectorCredentialError.keychain(status) }
        let value = Configuration(generation: UUID(), teamID: identity.teamID, userID: identity.userID, conversations: page.values, nextCursor: page.cursor, seenCursors: [], selected: [])
        UserDefaults.standard.set(try JSONEncoder().encode(value), forKey: settingsKey)
        }
        }
    }
    static func loadMore() async throws {
        try await scopedRead { try await loadMoreScoped() }
    }
    private static func loadMoreScoped() async throws {
        guard let identity = SlackConnector.identity, var value = config, let cursor = value.nextCursor else { return }
        guard !value.seenCursors.contains(cursor) else { throw OnCallConnectorError.invalidResponse }
        let data = try await ConnectorCredentialStore.shared.readAsync(service: service, account: account(identity))
        guard let token = String(data: data, encoding: .utf8) else { throw ConnectorCredentialError.keychain(errSecDecode) }
        let page = try await directoryPage(token: token, cursor: cursor, identity: identity, expectedScope: value.generation)
        try ProviderReadScope.commit {
        guard same(identity), scopeVersion == value.generation, let current = config else { throw CancellationError() }
        value.selected = current.selected
        var seen = Set(value.conversations.map(\.id))
        value.conversations.append(contentsOf: page.values.filter { seen.insert($0.id).inserted })
        value.seenCursors.append(cursor)
        value.nextCursor = page.cursor
        UserDefaults.standard.set(try JSONEncoder().encode(value), forKey: settingsKey)
        }
    }
    static func selectAllLoaded(_ enabled: Bool) throws {
        try revision.invalidate {
        guard var value = config else { return }
        value.selected = enabled ? value.conversations.map(\.id) : []
        value.generation = UUID()
        UserDefaults.standard.set(try JSONEncoder().encode(value), forKey: settingsKey)
        }
    }
    static func select(_ id: String, enabled: Bool) throws {
        try revision.invalidate {
        guard var value = config, value.conversations.contains(where: { $0.id == id }) else { throw CancellationError() }
        value.selected.removeAll { $0 == id }
        if enabled { value.selected.append(id) }
        value.generation = UUID()
        UserDefaults.standard.set(try JSONEncoder().encode(value), forKey: settingsKey)
        }
    }
    private static func deleteRawConfiguration() throws {
        if let value = rawConfig {
            let result = ConnectorCredentialStore.delete(query(value.teamID+":"+value.userID) as CFDictionary)
            guard result == errSecSuccess || result == errSecItemNotFound else { throw ConnectorCredentialError.keychain(result) }
        }
        UserDefaults.standard.removeObject(forKey: settingsKey)
    }
    static func disconnect(parentLease: ConnectionReadLease? = nil) throws {
        let ownLease = revision.readLease()
        try ProviderReadScope.$leases.withValue([parentLease ?? SlackConnector.connectionReadLease, ownLease]) {
            _ = try ProviderReadScope.completeReplacement(ownLease) { try deleteRawConfiguration() }
        }
    }
    /// Called after the public account is published. Delete only the known
    /// old private item's exact identity, or rotate the retained same-account
    /// context. Holding both lifetimes prevents a late cleanup deleting a new
    /// account's freshly configured private grant.
    static func publicAccountDidChange(to identity: SlackIdentity, parentLease: ConnectionReadLease) throws {
        let ownLease = revision.readLease()
        try ProviderReadScope.$leases.withValue([parentLease, ownLease]) {
            _ = try ProviderReadScope.completeReplacement(ownLease) {
                guard var value = rawConfig else { return }
                if value.teamID != identity.teamID || value.userID != identity.userID { try deleteRawConfiguration() }
                else { value.generation = UUID(); UserDefaults.standard.set(try JSONEncoder().encode(value), forKey: settingsKey) }
            }
        }
    }
    static func saveAliases(_ aliases: String) throws {
        try revision.invalidate {
            UserDefaults.standard.set(aliases, forKey: "slackExplicitNameAliases")
            if var value = rawConfig { value.generation = UUID(); UserDefaults.standard.set(try JSONEncoder().encode(value), forKey: settingsKey) }
        }
    }
    static func context(since: Date, through: Date = .now) async throws -> SlackAssistantContext {
        try SlackAssistantWindow.validate(since: since, through: through)
        return try await scopedRead { try await contextScoped(since: since, through: through) }
    }
    private static func contextScoped(since: Date, through: Date) async throws -> SlackAssistantContext {
        guard let identity = SlackConnector.identity, let config, !config.selected.isEmpty else { throw OnCallConnectorError.missingSetup("Set up private Slack reads and choose DMs first.") }
        let selection = config.selected, generation = config.generation
        let conversations: [SlackContextConversation] = selection.map { id in .init(id: id, label: config.conversations.first(where: { $0.id == id })?.label ?? id) }
        let data = try await ConnectorCredentialStore.shared.readAsync(service: service, account: account(identity))
        guard let token = String(data: data, encoding: .utf8), same(identity), selectedIDs == selection, scopeVersion == generation else { throw CancellationError() }
        return try await SlackConversationContextReader.read(conversations: conversations, teamID: identity.teamID, userID: identity.userID, aliases: aliases, directMessage: true, since: since, through: through, validate: {
            try ProviderReadScope.validate()
            guard same(identity), selectedIDs == selection, scopeVersion == generation else { throw ProviderReadScopeError.changed }
        }, classifyFailure: SlackConnector.contextFailureDisposition, request: { input in
            try await SlackConnector.optionalPrivateRead(input.method.rawValue, token: token, fields: input.fields, timeoutInterval: input.timeout)
        })
    }

}

@MainActor
final class SlackPrivateSetup: ObservableObject {
    static let shared = SlackPrivateSetup()
    @Published var token = ""
    @Published var status = "Off by default. No DM messages have been requested by this setup screen."
    @Published var busy = false
    @Published var conversations = SlackPrivateConnector.conversations
    @Published var selected = Set(SlackPrivateConnector.selectedIDs)
    @Published var hasMore = SlackPrivateConnector.hasMoreConversations
    @Published var aliases = UserDefaults.standard.string(forKey: "slackExplicitNameAliases") ?? ""
    var onSelectionChanged: () -> Void = {}
    private var window: NSWindow?
    func present() {
        conversations = SlackPrivateConnector.conversations; selected = Set(SlackPrivateConnector.selectedIDs); hasMore = SlackPrivateConnector.hasMoreConversations
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 620), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "Private Slack context"; window.isReleasedWhenClosed = false
            let host = NSHostingController(rootView: SlackPrivateSetupView(model: self))
            host.sizingOptions = []
            window.contentViewController = host
            window.minSize = NSSize(width: 580, height: 560)
            window.setContentSize(NSSize(width: 600, height: 620))
            window.center(); self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
    }
    func connect() {
        guard !busy else { return }; busy = true
        let token = self.token; self.token = ""
        Task {
            do { try await SlackPrivateConnector.connect(token: token); conversations = SlackPrivateConnector.conversations; selected = []; hasMore = SlackPrivateConnector.hasMoreConversations; status = "Private token saved in Keychain. Choose DMs below; no messages read yet. Load more pages as needed."; onSelectionChanged() }
            catch { status = error.localizedDescription }
            busy = false
        }
    }
    func loadMore() {
        guard !busy else { return }; busy = true
        Task {
            do { try await SlackPrivateConnector.loadMore(); conversations = SlackPrivateConnector.conversations; hasMore = SlackPrivateConnector.hasMoreConversations; status = "Loaded \(conversations.count) DMs. No message history was read by discovery." }
            catch { status = error.localizedDescription }
            busy = false
        }
    }
    func selectAll(_ enabled: Bool) {
        do { try SlackPrivateConnector.selectAllLoaded(enabled); selected = Set(SlackPrivateConnector.selectedIDs); onSelectionChanged() }
        catch { status = error.localizedDescription }
    }
    func toggle(_ id: String, enabled: Bool) {
        do { try SlackPrivateConnector.select(id, enabled: enabled); selected = Set(SlackPrivateConnector.selectedIDs); onSelectionChanged() }
        catch { status = error.localizedDescription }
    }
    func disconnect() {
        do { try SlackPrivateConnector.disconnect(); selected = []; conversations = []; hasMore = false; status = "Private Slack credential and selection removed; public Slack remains connected."; onSelectionChanged() }
        catch { status = error.localizedDescription }
    }
    func saveAliases() {
        do { try SlackPrivateConnector.saveAliases(aliases); onSelectionChanged(); status = "Name aliases saved. Matches are approximate and require context review." }
        catch { status = error.localizedDescription }
    }
}

private struct SlackPrivateSetupView: View {
    @ObservedObject var model: SlackPrivateSetup
    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 14) {
            Text("Private Slack context").font(.title2)
            Text("Separate opt-in · read only · no background DM polling").foregroundStyle(.secondary)
            Text("Create/reinstall your Slack user-token app with im:read, im:history and users:read, subject to your workspace policy. Use a separate token for this optional connection. It must identify the same user/workspace as your public Slack account. No MPIM, private-channel, posting or status scope is used.").font(.callout)
            SecureField("Private-read Slack user token", text: $model.token).textFieldStyle(.roundedBorder)
            HStack { Button(model.busy ? "Connecting…" : "Connect private reads", action: model.connect).disabled(model.busy || model.token.isEmpty); Button("Disconnect private reads", action: model.disconnect).disabled(model.busy); Spacer() }
            Text(model.status).font(.caption).foregroundStyle(.secondary)
            Text("Choose DMs · \(model.conversations.count) loaded").font(.headline)
            HStack { Button("Select all loaded") { model.selectAll(true) }; Button("Clear selection") { model.selectAll(false) }; Button("Load more DMs", action: model.loadMore).disabled(model.busy || !model.hasMore) }
            ScrollView {
                VStack(alignment: .leading) {
                    ForEach(model.conversations) { conversation in
                        Toggle(conversation.label, isOn: Binding(get: { model.selected.contains(conversation.id) }, set: { model.toggle(conversation.id, enabled: $0) }))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 90)
            Text("Names people use for you (comma-separated, up to four)").font(.headline)
            TextField("For example: your first name, full name", text: $model.aliases).textFieldStyle(.roundedBorder)
            Button("Save name aliases", action: model.saveAliases)
            Text("In Assistant, explicitly select DMs for a question. Choose Today, last 24 hours or last 7 days in Assistant. Work Hub samples up to three history pages of 15 messages per selected DM (60 history attempts per question), then up to three discovered selected-window threads with three pages of 15 messages each, within a 55-second feed budget. The exact preview reports failures and omissions and includes at most 30 rows / 8 KB. Older-parent thread replies remain unknown. Explicit chat-read samples are temporary and discarded by Clear chat or quit, and unusable after 15 minutes or changed scope/window. Model-question text is temporary; no raw DM archive is written. Metadata/selection and accepted tasks persist; no raw DM archive is created.").font(.caption).foregroundStyle(.secondary)
        }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(minWidth: 560, minHeight: 520)
    }
}
