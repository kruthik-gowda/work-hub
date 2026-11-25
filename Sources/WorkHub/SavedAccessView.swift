import SwiftUI
import WorkHubCore

@MainActor
final class SavedAccessModel: ObservableObject {
    static let shared = SavedAccessModel()
    @Published var busy = false
    @Published var status = "Check the stable credential service before moving saved access."
    @Published var savedCount = CredentialBrokerClient.savedCount
    @Published var checkPassed = false
    @Published var migrationCompleted = false
    var refreshSources: () -> Void = {}

    func check() {
        guard !busy else { return }; busy = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> String? in
                guard CredentialBrokerClient.ping() else { return nil }
                do { try CredentialBrokerClient.syntheticCheck(); return try CredentialBrokerClient.continuityCheck() } catch { return nil }
            }.value
            busy = false; checkPassed = result != nil
            status = result.map { "Secure service passed a synthetic write/read/delete check. "+$0+" No provider credential was read." } ?? "The secure service check failed. Existing saved credentials were left intact."
        }
    }
    func moveSavedAccess() {
        guard !busy, checkPassed else { return }
        busy = true; ConnectorCredentialStore.shared.suspend()
        status = "Moving only Work Hub’s saved access. Complete any password request only in the native macOS dialog."
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<Int, Error> in Result { try CredentialBrokerClient.migrateSavedCredentials() } }.value
            ConnectorCredentialStore.shared.resume(); ConnectorCredentialStore.shared.clear()
            busy = false; savedCount = CredentialBrokerClient.savedCount
            switch result {
            case .success(let count):
                migrationCompleted = true
                status = "\(count) saved entries verified in the stable service. Previous entries are retained for rollback. Refreshing the existing connections."
                refreshSources()
            case .failure(let error): status = error.localizedDescription+" Completed entries are kept; retry continues without replacing newer credentials."
            }
        }
    }
    func authorize() {
        guard !busy else { return }; busy = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { CredentialBrokerClient.authorize() }.value
            ConnectorCredentialStore.shared.retryFailedReads(); busy = false
            status = result == 0 ? "Saved access is available. Retrying connected sources." : "macOS did not authorize the saved-access service. Your credentials were kept."
            if result == 0 { refreshSources() }
        }
    }
}

struct NativeSavedAccessView: View {
    @ObservedObject var model: NativeWorkflowModel
    @ObservedObject private var access = SavedAccessModel.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Label("Saved connection access", systemImage: "key.horizontal").font(.title2).fontWeight(.semibold); Spacer(); Button("Done") { model.savedAccessPresented = false }.disabled(access.busy).keyboardShortcut(.cancelAction) }
            Text("A small credential service keeps one stable executable while Work Hub’s UI is updated. It holds Work Hub’s saved secrets in one macOS Keychain item and accepts only this app signed by the same certificate.").foregroundStyle(.secondary)
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(access.savedCount) saved entries use the stable service").font(.headline)
                    Text(access.status).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if access.busy { ProgressView().controlSize(.small) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
            }
            Text("One-time move: macOS may ask for each old item once. Choose Always Allow in the native dialog if you want access remembered. No provider token needs re-entry. Previous Keychain entries remain for rollback; disconnect removes both copies. Secrets never go to files, logs or chat.").font(.callout).foregroundStyle(.secondary)
            Text("No Keychain access lists, security policy or lock settings are changed. This personal signing identity cannot provide Touch ID protected items. Future changes to the credential service itself may still require macOS approval.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Check secure service", action: access.check).disabled(access.busy)
                Button("Move saved access…", action: access.moveSavedAccess).buttonStyle(.borderedProminent).disabled(access.busy || !access.checkPassed)
                Spacer()
            }
            HStack { Button("Authorize saved access…", action: access.authorize).disabled(access.busy); Text("Use only if the service reports a locked Keychain.").font(.caption).foregroundStyle(.secondary) }
        }.padding(24).frame(width: 580).interactiveDismissDisabled(access.busy)
    }
}
