import Foundation
import WorkHubCore

enum LocalAudioSampleChecks {
    static func files() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("workhub-sample-check-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let firstUse = try LocalAudioSampleFile(directory: root.appendingPathComponent("first-use"))
        try LocalSpeechCoreChecks.expect(try firstUse.finish() == nil, "A newly created private directory was rejected")
        let file = try LocalAudioSampleFile(directory: root)
        let samples: [Float] = [0, 0.25, -0.5, 1]
        _ = try file.append(samples)
        let url = try file.finish()
        try LocalSpeechCoreChecks.expect(url == file.url && file.frames == 4 && (try file.finish()) == url, "Sample finalization lost frames or changed paths")
        let data = try Data(contentsOf: file.url)
        try LocalSpeechCoreChecks.expect(data.count == 56 + 16 && String(data: data.prefix(4), encoding: .utf8) == "RIFF" && String(data: data[48..<52], encoding: .utf8) == "data", "Invalid float WAV header or length")
        func u32(_ offset: Int) -> UInt32 { data[offset..<offset+4].enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << ($1.offset * 8) } }
        try LocalSpeechCoreChecks.expect(u32(4) == UInt32(data.count - 8) && u32(24) == 16_000 && u32(44) == 4 && u32(52) == 16, "WAV duration/rate/data byte count differs from captured frames")
        let pcm = samples.withUnsafeBytes { Data($0) }
        let recording = try LocalSpeechRecordingInput(url: file.url)
        try LocalSpeechCoreChecks.expect(recording.frames == 4 && recording.sha256.count == 64 && recording.seconds == 0.00025, "Explicit recording identity or units changed")
        try LocalSpeechCoreChecks.expect(data.suffix(16) == pcm, "Sample recording changed PCM")
        let attributes = try fm.attributesOfItem(atPath: file.url.path)
        try LocalSpeechCoreChecks.expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600, "Private sample became shared")
        try LocalSpeechCoreChecks.rejects { _ = try file.append([0]) }
        let empty = try LocalAudioSampleFile(directory: root)
        try LocalSpeechCoreChecks.expect(try empty.finish() == nil && !fm.fileExists(atPath: empty.url.path), "Empty canceled recording remained on disk")
        let invalid = try LocalAudioSampleFile(directory: root)
        for samples in [[Float.nan], [Float.infinity], [3], [], Array(repeating: Float(0), count: 80_001)] {
            try LocalSpeechCoreChecks.rejects { _ = try invalid.append(samples) }
        }
        try LocalSpeechCoreChecks.expect(try invalid.finish() == nil, "Rejected audio created retained samples")
        let bounded = try LocalAudioSampleFile(directory: root)
        for _ in 0..<60 { _ = try bounded.append(Array(repeating: 0.1, count: 80_000)) }
        try LocalSpeechCoreChecks.expect(bounded.frames == 4_800_000, "Five-minute sample was truncated by the old one-minute limit")
        for _ in 0..<60 { _ = try bounded.append(Array(repeating: 0.1, count: 80_000)) }
        try LocalSpeechCoreChecks.expect(try bounded.append([0.2]) && bounded.frames == 9_600_000, "Recording exceeded ten minutes")
        _ = try bounded.finish()
        let boundedAttributes = try fm.attributesOfItem(atPath: bounded.url.path)
        try LocalSpeechCoreChecks.expect((boundedAttributes[.size] as? NSNumber)?.intValue == 38_400_056, "Recording size is unbounded")
        let alias = root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: root)
        try LocalSpeechCoreChecks.rejects { _ = try LocalAudioSampleFile(directory: alias) }
        let shared = root.appendingPathComponent("shared")
        try fm.createDirectory(at: shared, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o755])
        try LocalSpeechCoreChecks.rejects { _ = try LocalAudioSampleFile(directory: shared) }
        let inputAlias = root.appendingPathComponent("recording-alias.wav")
        try fm.createSymbolicLink(at: inputAlias, withDestinationURL: file.url)
        try LocalSpeechCoreChecks.rejects { _ = try LocalSpeechRecordingInput(url: inputAlias) }
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.url.path)
        try LocalSpeechCoreChecks.rejects { _ = try LocalSpeechRecordingInput(url: file.url) }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.url.path)
        var changed = data; changed[20] = 1
        try changed.write(to: file.url)
        try LocalSpeechCoreChecks.rejects { _ = try LocalSpeechRecordingInput(url: file.url) }
        try data.dropLast().write(to: file.url)
        try LocalSpeechCoreChecks.rejects { _ = try LocalSpeechRecordingInput(url: file.url) }
        try LocalSpeechCoreChecks.rejects { _ = try LocalSpeechRecordingInput(url: URL(string: "https://example.com/meeting.wav")!) }
    }
}
