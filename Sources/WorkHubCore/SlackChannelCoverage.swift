import Foundation

public enum SlackChannelCoverage {
    /// Selection is permission/scope based, not capped to a top-five recommendation.
    public static func resolve(channels: [SlackChannel], manualIDs: [String], allJoined: Bool) -> [String] {
        let publicIDs = Set(channels.filter { !$0.isPrivate }.map(\.id))
        var seen = Set<String>()
        let requested = allJoined ? channels.map(\.id) : manualIDs
        return requested.filter { publicIDs.contains($0) && seen.insert($0).inserted }
    }
}
