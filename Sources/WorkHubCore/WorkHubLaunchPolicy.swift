import Foundation
import Darwin

public enum WorkHubLaunchPolicy {
    public static let recognizedBundleIdentifiers: Set<String> = [
        "com.local.workhub",
        "com.local.workhub.visualqa",
        WorkHubRuntimeMode.sourceRunBundleIdentifier
    ]

    /// Returns another process with the same app identity, ignoring this launch.
    public static func existingProcessID(currentProcessID: Int32, runningProcessIDs: [Int32]) -> Int32? {
        runningProcessIDs.first { $0 != currentProcessID }
    }

    /// Rejects a stale lock PID if the operating system has reused it for an unrelated app.
    public static func isWorkHubProcess(bundleURL: URL?, executableURL: URL?, bundleIdentifier: String?) -> Bool {
        guard let bundleURL, let executableURL,
              bundleURL.pathExtension == "app",
              let bundleIdentifier,
              recognizedBundleIdentifiers.contains(bundleIdentifier) else { return false }
        let expectedExecutable = bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("MacOS", isDirectory: true)
            .appendingPathComponent("WorkHub", isDirectory: false)
        return executableURL.standardizedFileURL == expectedExecutable.standardizedFileURL
    }
}

/// Serializes Work Hub launches across copies with different bundle identifiers.
/// The lock file contains only the owning PID; ownership is held by the open file descriptor.
public final class WorkHubInstanceLock: @unchecked Sendable {
    private let descriptor: Int32

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        Darwin.close(descriptor)
    }

    public static func applicationLockURL(fileManager: FileManager = .default) -> URL {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appending(path: "Library/Application Support")
        return support.appending(path: "WorkHub/instance.lock")
    }

    /// Reads the owner PID after `acquire` reports that another process holds the lock.
    public static func existingProcessID(at fileURL: URL) -> Int32? {
        guard let data = try? Data(contentsOf: fileURL), data.count <= 32,
              let value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let processID = Int32(value), processID > 0 else { return nil }
        return processID
    }

    /// Returns nil when another Work Hub copy already owns the per-user lock.
    public static func acquire(at fileURL: URL, fileManager: FileManager = .default) throws -> WorkHubInstanceLock? {
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

        let descriptor = Darwin.open(fileURL.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else {
            if errno == EWOULDBLOCK || errno == EAGAIN { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        var info = stat()
        guard Darwin.fstat(descriptor, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == Darwin.geteuid() else {
            let code = errno == 0 ? POSIXErrorCode.EPERM : POSIXErrorCode(rawValue: errno) ?? .EPERM
            Darwin.close(descriptor)
            throw POSIXError(code)
        }
        guard Darwin.fchmod(descriptor, S_IRUSR | S_IWUSR) == 0 else {
            let code = POSIXErrorCode(rawValue: errno) ?? .EIO
            Darwin.close(descriptor)
            throw POSIXError(code)
        }
        let processID = Data(String(Darwin.getpid()).utf8)
        guard Darwin.ftruncate(descriptor, 0) == 0 else {
            let code = POSIXErrorCode(rawValue: errno) ?? .EIO
            Darwin.close(descriptor)
            throw POSIXError(code)
        }
        let wroteProcessID = processID.withUnsafeBytes { bytes in
            Darwin.pwrite(descriptor, bytes.baseAddress, bytes.count, 0)
        }
        guard wroteProcessID == processID.count else {
            let code = POSIXErrorCode(rawValue: errno) ?? .EIO
            Darwin.close(descriptor)
            throw POSIXError(code)
        }
        return WorkHubInstanceLock(descriptor: descriptor)
    }
}
