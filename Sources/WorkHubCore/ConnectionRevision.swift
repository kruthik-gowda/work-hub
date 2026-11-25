import Foundation

/// Serializes final credential/profile mutations with connection replacement.
/// Slow provider work happens outside the lock. A result from an older account
/// revision cannot restore a disconnected or replaced connection.
public final class ConnectionRevision: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0
    public init() {}
    public func current() -> UInt64 { lock.lock(); defer { lock.unlock() }; return value }
    public func beginReplacement() -> UInt64 { lock.lock(); defer { lock.unlock() }; value &+= 1; return value }
    public func perform<T>(ifCurrent expected: UInt64, _ mutation: () throws -> T) throws -> T {
        try perform(ifCurrent: expected, ending: false, mutation)
    }
    func perform<T>(ifCurrent expected: UInt64, ending: Bool, _ mutation: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        guard value == expected else { throw CancellationError() }
        let result = try mutation()
        if ending { value &+= 1 }
        return result
    }
    /// Publishing new credentials/profile ends the validation lifetime. Reads
    /// begun against the old profile during validation must also be revoked.
    public func completeReplacement<T>(ifCurrent expected: UInt64, _ mutation: () throws -> T) throws -> (value: T, revision: UInt64) {
        lock.lock(); defer { lock.unlock() }
        guard value == expected else { throw CancellationError() }
        let result = try mutation(); value &+= 1
        return (result, value)
    }
    public func invalidate<T>(_ mutation: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }; value &+= 1
        return try mutation()
    }
}
