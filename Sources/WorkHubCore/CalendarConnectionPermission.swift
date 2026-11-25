import Foundation

public enum CalendarConnectionPermission {
    public enum NextStep: Equatable, Sendable {
        case unsupported
        case enableExistingGrant
        case requestFullAccess
    }

    public static func nextStep(isSupported: Bool, hasFullAccess: Bool) -> NextStep {
        guard isSupported else { return .unsupported }
        return hasFullAccess ? .enableExistingGrant : .requestFullAccess
    }
}
