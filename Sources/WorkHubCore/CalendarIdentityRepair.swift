import Foundation

public enum CalendarIdentityRepairError: LocalizedError {
    case notNeeded, changed, preservedOriginalExists
    public var errorDescription: String? {
        switch self {
        case .notNeeded: "Calendar identity does not need repair. Refresh Calendar to load its current scope."
        case .changed: "Calendar identity changed after review. Nothing was repaired; review its current state again."
        case .preservedOriginalExists: "An earlier Calendar identity original is already preserved. Copy it if needed, then explicitly discard it before repairing a different original."
        }
    }
}

public struct CalendarIdentityRepairPreview: Sendable {
    public let checksum: String
    public let byteCount: Int
    fileprivate let original: Data
    fileprivate let preserved: Data?
}

/// Explicit metadata repair only. Never rebinds legacy identifiers to an
/// account or touches work/meeting-choice/credential files. A newer schema is
/// left for a compatible reader. Preserve the original before atomic repair.
public struct CalendarIdentityRepairStore: Sendable {
    public let identityStore: CalendarSourceIdentityStore
    public var preservedURL: URL { identityStore.fileURL.deletingLastPathComponent().appendingPathComponent("calendar-source-identity-preserved.json") }
    public init(identityStore: CalendarSourceIdentityStore) { self.identityStore = identityStore }
    public func preview() throws -> CalendarIdentityRepairPreview {
        try LocalWorkRecoveryGate.locked {
            guard identityStore.fileURL.isFileURL, identityStore.fileURL.standardizedFileURL != preservedURL.standardizedFileURL else { throw LocalWorkRecoveryError.unsafePath }
            guard FileManager.default.fileExists(atPath: identityStore.fileURL.deletingLastPathComponent().path) else { throw CalendarIdentityRepairError.notNeeded }
            let parent = try identityStore.fileURL.deletingLastPathComponent().resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard parent.isDirectory == true, parent.isSymbolicLink != true else { throw LocalWorkRecoveryError.unsafePath }
            do { _ = try identityStore.load(); throw CalendarIdentityRepairError.notNeeded }
            catch CalendarSourceIdentityError.invalid { }
            guard let original = try OwnerLocalFileIO.read(identityStore.fileURL, maximumBytes: 128_000) else { throw CalendarIdentityRepairError.changed }
            let preserved = try OwnerLocalFileIO.read(preservedURL, maximumBytes: 128_000)
            guard preserved == nil || preserved == original else { throw CalendarIdentityRepairError.preservedOriginalExists }
            return .init(checksum: SourceNotificationStateStore.digest(original.base64EncodedString()), byteCount: original.count, original: original, preserved: preserved)
        }
    }
    public func repair(_ preview: CalendarIdentityRepairPreview) throws {
        try LocalWorkRecoveryGate.locked {
            let original = try OwnerLocalFileIO.read(identityStore.fileURL, maximumBytes: 128_000)
            let preserved = try OwnerLocalFileIO.read(preservedURL, maximumBytes: 128_000)
            guard original == preview.original, preserved == preview.preserved else { throw CalendarIdentityRepairError.changed }
            _ = try self.preview() // Includes newer-schema and safe-path checks.
            try OwnerLocalFileIO.write(preview.original, to: preservedURL)
            var value = CalendarSourceIdentityDocument(); value.initialized = true
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            try OwnerLocalFileIO.write(encoder.encode(value), to: identityStore.fileURL)
        }
    }
    public func preservedChecksum() throws -> String? {
        try LocalWorkRecoveryGate.locked { try OwnerLocalFileIO.read(preservedURL, maximumBytes: 128_000).map { SourceNotificationStateStore.digest($0.base64EncodedString()) } }
    }
    public func discardPreserved(expectedChecksum: String) throws {
        try LocalWorkRecoveryGate.locked {
            guard try preservedChecksum() == expectedChecksum else { throw CalendarIdentityRepairError.changed }
            try OwnerLocalFileIO.write(nil, to: preservedURL)
        }
    }
}
