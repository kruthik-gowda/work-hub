import Foundation

/// User-facing state for macOS sign-in launch registration.
/// This deliberately models the system status without persisting a second,
/// potentially stale copy of Login Items settings.
public enum LoginItemStatus: Equatable, Sendable {
    case enabled
    case awaitingApproval
    case off
    case unavailable
    case unknown

    public var isSelected: Bool {
        self == .enabled || self == .awaitingApproval
    }

    public var needsApproval: Bool {
        self == .awaitingApproval
    }

    public var message: String {
        switch self {
        case .enabled:
            "Enabled · Work Hub opens when you sign in."
        case .awaitingApproval:
            "Added · macOS needs you to allow Work Hub in Login Items."
        case .off:
            "Off · Work Hub will not open automatically at sign-in."
        case .unavailable:
            "Unavailable · macOS can’t register this app bundle as a login item."
        case .unknown:
            "Status unavailable · check Login Items in System Settings."
        }
    }
}
