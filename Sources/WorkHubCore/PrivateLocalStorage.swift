import Foundation

/// Helpers for small local JSON stores that may contain personal work context.
public enum PrivateLocalStorage {
    public static func readData(at fileURL: URL, fileManager: FileManager = .default) throws -> Data {
        try LocalWorkRecoveryGate.withAccess(to: fileURL) {
            try prepareParentDirectory(for: fileURL, fileManager: fileManager)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            return try Data(contentsOf: fileURL)
        }
    }

    public static func writeData(_ data: Data, to fileURL: URL, fileManager: FileManager = .default) throws {
        try LocalWorkRecoveryGate.withAccess(to: fileURL) {
            try prepareParentDirectory(for: fileURL, fileManager: fileManager)
            try data.write(to: fileURL, options: .atomic)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        }
    }

    private static func prepareParentDirectory(for fileURL: URL, fileManager: FileManager) throws {
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }
}
