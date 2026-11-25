import SwiftUI
import WorkHubCore

@MainActor
final class JiraSetupSession: ObservableObject {
    @Published var origin = ""
    @Published var cloudID = ""
    @Published var email = ""
    @Published var token = ""
    @Published var busy = false
    @Published var status = "Jira is not connected to Work Hub. Unknown issue status is held out of task suggestions."
    @Published var connected = false
    private var operation: Task<Void, Never>?
    let isolated: Bool
    init(isolated: Bool) {
        self.isolated = isolated
        if isolated { status = "Synthetic fixture · no account or Keychain access."; return }
        if let account = JiraConnection.account { connected = true; origin = account.site.origin; cloudID = account.site.cloudID; email = account.email; status = "Saved read-only Jira access. Status is checked only when finding or saving Slack task suggestions." }
    }
    func cancel() { operation?.cancel(); token = "" }
    func connect() {
        guard !isolated, !busy else { return }; busy = true; status = "Checking your Jira identity directly…"
        let host = origin.trimmingCharacters(in: .whitespacesAndNewlines), cloud = cloudID, address = email.trimmingCharacters(in: .whitespacesAndNewlines), secret = token
        operation = Task { [weak self] in
            guard let self else { return }; defer { self.busy = false }
            do { try await JiraConnection.connect(origin: host, cloudID: cloud, email: address, token: secret); self.token = ""; self.connected = true; self.status = "Jira connected. Only GET identity, issue status and assignee reads are implemented. Find tasks again to use current checks." }
            catch { self.status = error.localizedDescription }
        }
    }
    func authorize() {
        guard !isolated, !busy else { return }; busy = true
        operation = Task { [weak self] in guard let self else { return }; defer { self.busy = false }; do { try await JiraConnection.authorizeSavedAccess(); self.status = "Jira Keychain access authorized. Automatic reads do not display authorization dialogs." } catch { self.status = error.localizedDescription } }
    }
    func disconnect() { guard !isolated, !busy else { return }; do { try JiraConnection.disconnect(); connected = false; token = ""; status = "Jira access removed. Other saved connections and tasks are unchanged." } catch { status = error.localizedDescription } }
}
struct NativeJiraSetupView: View {
    @StateObject private var session: JiraSetupSession
    @Environment(\.dismiss) private var dismiss
    init(isolated: Bool) { _session = StateObject(wrappedValue: JiraSetupSession(isolated: isolated)) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Jira issue checks", systemImage: "checkmark.shield").font(.title2)
            Text("Verify current status and personal assignment before suggesting work. The Jira connection in Codex is separate; Work Hub requires explicit access of its own.").foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
            Form {
                TextField("Jira site", text: $session.origin, prompt: Text("https://yourcompany.atlassian.net"))
                TextField("Cloud ID (optional)", text: $session.cloudID, prompt: Text("Discovered from your site if left blank"))
                TextField("Atlassian account email", text: $session.email)
                SecureField("Scoped read-only API token", text: $session.token)
            }.textFieldStyle(.roundedBorder).disabled(session.busy || session.isolated)
            DisclosureGroup("Setup and read permissions") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Create a scoped token for Jira with read-only issue and user access. Classic equivalents are read:jira-work and read:jira-user; use the provider's documented granular read scopes where offered. No write, admin, comment or transition scope is needed. Paste it only above.")
                    Link("Create a scoped API token", destination: URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")!)
                    Link("Jira issue read scopes", destination: URL(string: "https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issues/#api-rest-api-3-issue-issueidorkey-get")!)
                    Text("Work Hub discovers the public Cloud ID at your HTTPS site's /_edge/tenant_info. If blocked, enter the Cloud ID manually. Scoped requests go to api.atlassian.com/ex/jira/<cloudId>. Redirects and cookies are disabled.")
                    Text("Only keys in selected Slack messages are looked up on this site (at most 8 per check). Tokens stay in a new Jira-only macOS Keychain item; the seven existing sources' stable credential service is unchanged. Automatic checks never open Keychain dialogs. Use Authorize saved Jira access if macOS blocks this item's access.")
                }.font(.caption).foregroundStyle(.secondary)
            }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 4)
            }
            Text(session.status).font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Connect Jira", action: session.connect).buttonStyle(.borderedProminent).disabled(session.busy || session.isolated || session.token.isEmpty)
                if session.connected { Menu("Saved access") { Button("Authorize saved Jira access…", action: session.authorize); Button("Disconnect Jira", action: session.disconnect) }.disabled(session.busy) }
                if session.busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Done") { session.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(minWidth: 540, idealWidth: 620, maxWidth: 740, minHeight: 380, idealHeight: 540, maxHeight: 650).onDisappear { session.cancel() }
    }
}
