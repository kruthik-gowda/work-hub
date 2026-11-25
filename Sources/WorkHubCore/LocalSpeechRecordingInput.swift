import CryptoKit
import Darwin
import Foundation

/// Explicit private recordings made by Audio Sample; never discovers user files.
public struct LocalSpeechRecordingInput: Sendable {
    public let url: URL
    public let frames: Int
    public let sha256: String
    public var seconds: Double { Double(frames) / 16_000 }
    public init(url: URL) throws {
        guard url.isFileURL else { throw LocalSpeechChunkError.invalidAudio }
        let input = url.standardizedFileURL
        let attributes = try FileManager.default.attributesOfItem(atPath: input.path)
        guard input.resolvingSymlinksInPath().path == input.path,
              attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              ((attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o077 == 0,
              let size = (attributes[.size] as? NSNumber)?.intValue, (60...38_400_056).contains(size) else { throw LocalSpeechChunkError.invalidAudio }
        let file = try FileHandle(forReadingFrom: input); defer { try? file.close() }
        let header = try file.read(upToCount: 56) ?? Data()
        guard header.count == 56 else { throw LocalSpeechChunkError.invalidAudio }
        func u32(_ offset: Int) -> UInt32 { header[offset..<offset+4].enumerated().reduce(0) { $0 | UInt32($1.element) << ($1.offset * 8) } }
        func u16(_ offset: Int) -> UInt16 { UInt16(header[offset]) | UInt16(header[offset+1]) << 8 }
        func tag(_ start: Int, _ text: String) -> Bool { header[start..<start+4] == Data(text.utf8) }
        let frames = Int(u32(44))
        guard tag(0,"RIFF"), tag(8,"WAVE"), tag(12,"fmt "), tag(36,"fact"), tag(48,"data"),
              u32(4) == size-8, u32(16) == 16, u16(20) == 3, u16(22) == 1, u32(24) == 16_000, u32(28) == 64_000,
              u16(32) == 4, u16(34) == 32, u32(40) == 4, (1...9_600_000).contains(frames),
              u32(52) == frames*4, size == frames*4+56 else { throw LocalSpeechChunkError.invalidAudio }
        var hash = SHA256(); hash.update(data: header)
        var read = 56
        while let data = try file.read(upToCount: 1_048_576), !data.isEmpty {
            read += data.count; guard read <= size else { throw LocalSpeechChunkError.invalidAudio }; hash.update(data: data)
        }
        guard read == size else { throw LocalSpeechChunkError.invalidAudio }
        self.url = input; self.frames = frames; sha256 = hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
