import Foundation

/// A Slack status-write credential belongs to one user in one workspace.
/// Length-prefixing each component makes the Keychain account identifier
/// unambiguous even if a provider ever changes its identifier alphabet.
public enum SlackStatusCredentialScope {
    public static func keychainAccount(teamID: String, userID: String) -> String {
        "\(teamID.utf8.count):\(teamID)\(userID.utf8.count):\(userID)"
    }
}
