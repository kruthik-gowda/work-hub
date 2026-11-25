import Foundation

/// Host-only scope snapshot for a single reviewed inference. Unselected
/// providers do not invalidate it; selected account/feature lifetimes do.
public struct AssistantSourceSelection: Sendable {
    private let scopes: [String: String]
    private let complete: Bool
    public init(sourceNames: Set<String>, scopes: [String: String]) {
        self.scopes = scopes.filter { sourceNames.contains($0.key) }
        complete = Set(self.scopes.keys) == sourceNames
    }
    public func isCurrent(_ current: [String: String]) -> Bool {
        complete && scopes.allSatisfy { current[$0.key] == $0.value }
    }
}
