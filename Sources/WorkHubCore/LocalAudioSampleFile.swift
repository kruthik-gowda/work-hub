import Foundation
import Darwin

/// Explicit diagnostic recordings only. Normal transcription never constructs this writer.
/// Streams at most ten minutes of normalized mono input; never buffers a whole recording.
public final class LocalAudioSampleFile: @unchecked Sendable {
    public static let sampleRate = 16_000
    public static let maximumSeconds = 600
    public static let maximumFrames = sampleRate * maximumSeconds
    public let url: URL
    private let lock = NSLock()
    private var handle: FileHandle?
    private var frameCount = 0
    private var didFinish = false
    public var frames: Int { lock.withLock { frameCount } }
    public var seconds: Double { Double(frames) / Double(Self.sampleRate) }

    public enum Failure: Error { case unsafeDirectory, unavailable, invalidAudio, closed }

    public init(directory: URL) throws {
        let directory = directory.standardizedFileURL
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Refuse symlinks, foreign ownership and shared directories. No existing file is overwritten.
        guard directory.resolvingSymlinksInPath().path == directory.path,
              let attributes = try? fm.attributesOfItem(atPath: directory.path),
              attributes[.type] as? FileAttributeType == .typeDirectory,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              ((attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o077 == 0 else { throw Failure.unsafeDirectory }
        url = directory.appendingPathComponent("meeting-sample-\(UUID().uuidString.lowercased()).wav")
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard fd >= 0 else { throw Failure.unavailable }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        handle = output
        do { try output.write(contentsOf: Self.header(frames: 0)) }
        catch { try? output.close(); handle = nil; try? fm.removeItem(at: url); throw error }
    }

    /// PCM Float32 WAV, exactly the converter output. No gain, silence trimming or overlap duplication.
    @discardableResult public func append(_ samples: [Float]) throws -> Bool {
        try lock.withLock {
            guard let handle, !didFinish else { throw Failure.closed }
            guard !samples.isEmpty, samples.count <= Self.sampleRate * 5,
                  samples.allSatisfy({ $0.isFinite && abs($0) <= 2 }) else { throw Failure.invalidAudio }
            let count = min(samples.count, Self.maximumFrames - frameCount)
            if count > 0 {
                let data = samples.withUnsafeBytes { Data($0.prefix(count * MemoryLayout<Float>.size)) }
                try handle.write(contentsOf: data)
                frameCount += count
            }
            return frameCount == Self.maximumFrames
        }
    }

    /// Idempotent. Empty files are removed; retained files get a complete RIFF header.
    @discardableResult public func finish() throws -> URL? {
        try lock.withLock {
            guard !didFinish else { return frameCount > 0 ? url : nil }
            didFinish = true
            guard let output = handle else { throw Failure.closed }
            handle = nil
            defer { try? output.close() }
            if frameCount == 0 { try FileManager.default.removeItem(at: url); return nil }
            try output.seek(toOffset: 0)
            try output.write(contentsOf: Self.header(frames: frameCount))
            try output.synchronize()
            return url
        }
    }
    deinit { _ = try? finish() }

    private static func header(frames: Int) -> Data {
        let bytes = UInt32(frames * MemoryLayout<Float>.size)
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: value.utf8) }
        func u16(_ value: UInt16) { var value = value.littleEndian; withUnsafeBytes(of: &value) { data.append(contentsOf: $0) } }
        func u32(_ value: UInt32) { var value = value.littleEndian; withUnsafeBytes(of: &value) { data.append(contentsOf: $0) } }
        text("RIFF"); u32(48 + bytes); text("WAVE")
        text("fmt "); u32(16); u16(3); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 4)); u16(4); u16(32)
        text("fact"); u32(4); u32(UInt32(frames))
        text("data"); u32(bytes)
        return data
    }
}
