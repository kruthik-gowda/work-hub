import Foundation

public enum OnCallMembershipComparison: Equatable, Sendable {
    case linkedOnly
    case currentShiftMatches
    case currentShiftMissingMembership

    public static func assess(activeShiftConfirmed: Bool, isSlackMember: Bool) -> Self {
        guard activeShiftConfirmed else { return .linkedOnly }
        return isSlackMember ? .currentShiftMatches : .currentShiftMissingMembership
    }

    public var message: String {
        switch self {
        case .linkedOnly: "The Rootly schedule and Slack group are linked. No active shift is confirmed in this checked snapshot; Slack membership is shown separately."
        case .currentShiftMatches: "Rootly confirms a current shift, and your Slack user is in the linked group."
        case .currentShiftMissingMembership: "Rootly confirms you are on call now, but your Slack user is absent from the linked group. Check the schedule and group in their source apps."
        }
    }
}
