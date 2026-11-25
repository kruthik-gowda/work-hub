import Foundation

/// An explicit launch mode, parsed before accounts, stores or GUI controllers.
/// This is intentionally separate from the older polling-only --ui-qa flag.
public struct RenderedFixtureConfiguration: Equatable, Sendable {
    public enum State: String, CaseIterable, Sendable { case sample, disconnected, loading, error, stale }
    public let state: State
    public let compact: Bool
    public let dark: Bool
    public init(state: State = .sample, compact: Bool = false, dark: Bool = false) { self.state = state; self.compact = compact; self.dark = dark }
    public static func parse(arguments: [String], bundledFixture: Bool = false) throws -> Self? {
        let args = Array(arguments.dropFirst())
        // A separately signed QA bundle can be opened through Finder/CUA without
        // shell-launching a GUI. Ordinary packages never include this opt-in.
        if bundledFixture && args.isEmpty { return .init(compact: true) }
        guard args.contains(where: { $0.hasPrefix("--ui-fixtures") || $0.hasPrefix("--fixture-") }) else { return nil }
        guard args.first == "--ui-fixtures" else { throw InvalidArguments() }
        var state = State.sample, compact = false, dark = false, seen = Set<String>(), index = 1
        while index < args.count {
            let option = args[index]
            guard seen.insert(option).inserted else { throw InvalidArguments() }
            switch option {
            case "--fixture-state":
                index += 1; guard index < args.count, let value = State(rawValue: args[index]) else { throw InvalidArguments() }; state = value
            case "--fixture-compact": compact = true
            case "--fixture-dark": dark = true
            default: throw InvalidArguments()
            }
            index += 1
        }
        return .init(state: state, compact: compact, dark: dark)
    }
    public struct InvalidArguments: LocalizedError {
        public init() {}
        public var errorDescription: String? { "Use --ui-fixtures [--fixture-state sample|disconnected|loading|error|stale] [--fixture-compact] [--fixture-dark]. Fixture options cannot be combined with ordinary app flags." }
    }
}
