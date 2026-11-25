import Foundation

public enum ProviderReadScopeError: LocalizedError {
    case changed
    public var errorDescription: String? { "The source connection or selection changed. Older results were discarded; refresh the current scope." }
}

public struct ConnectionReadLease: Sendable {
    fileprivate let revision: ConnectionRevision
    fileprivate let expected: UInt64
    fileprivate init(revision: ConnectionRevision, expected: UInt64) { self.revision = revision; self.expected = expected }
    public var isCurrent: Bool { revision.current() == expected }
    public func validate() throws { guard isCurrent else { throw CancellationError() } }
}
extension ConnectionRevision {
    public func readLease(expected: UInt64? = nil) -> ConnectionReadLease { .init(revision: self, expected: expected ?? current()) }
}

/// Inherited by structured child/page reads. Provider clients check before
/// starting a request and while consuming its bounded response. A replaced
/// account/selection cannot authorize another page or commit an old result.
public enum ProviderReadScope {
    @TaskLocal public static var leases: [ConnectionReadLease] = []
    public static var isCurrent: Bool { !Task.isCancelled && leases.allSatisfy(\.isCurrent) }
    /// Serialize the final local metadata commit with replacement/selection
    /// changes. A mutation must not await or re-enter its own revision lock.
    public static func commit<T>(_ mutation: () throws -> T) throws -> T {
        try commit(ending: nil, mutation)
    }
    /// Publish a replacement while also holding its parent-account lifetime.
    /// The same ordered locks serve validation and publication, with no gap in
    /// which a parent replacement could leave a newly stored orphaned grant.
    public static func completeReplacement<T>(_ lease: ConnectionReadLease, _ mutation: () throws -> T) throws -> (value: T, revision: UInt64) {
        let value = try commit(ending: lease, mutation)
        return (value, lease.expected &+ 1)
    }
    private static func commit<T>(ending: ConnectionReadLease?, _ mutation: () throws -> T) throws -> T {
        try Task.checkCancellation()
        var selected: [ObjectIdentifier: ConnectionReadLease] = [:]
        for lease in leases + (ending.map { [$0] } ?? []) {
            let id = ObjectIdentifier(lease.revision)
            if let existing = selected[id], existing.expected != lease.expected { throw ProviderReadScopeError.changed }
            selected[id] = lease
        }
        let ordered = selected.values.sorted {
            UInt(bitPattern: ObjectIdentifier($0.revision)) < UInt(bitPattern: ObjectIdentifier($1.revision))
        }
        func locked(_ index: Int) throws -> T {
            guard index < ordered.count else { return try mutation() }
            let lease = ordered[index]
            return try lease.revision.perform(ifCurrent: lease.expected, ending: ending.map { $0.revision === lease.revision } ?? false) { try locked(index+1) }
        }
        do { return try locked(0) }
        catch is CancellationError {
            if !leases.allSatisfy(\.isCurrent) { throw ProviderReadScopeError.changed }
            throw CancellationError()
        }
    }
    public static func validate() throws {
        try Task.checkCancellation()
        guard leases.allSatisfy(\.isCurrent) else { throw ProviderReadScopeError.changed }
    }
}

/// A snapshot stamp shared by non-actor source adapters. Values are metadata
/// only; reading one does not inspect credentials or enter a provider request.
public final class SourceSnapshotStamp: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    public init() {}
    public func current() -> String? { lock.lock(); defer { lock.unlock() }; return value }
    public func set(_ value: String?) { lock.lock(); defer { lock.unlock() }; self.value = value }
}
