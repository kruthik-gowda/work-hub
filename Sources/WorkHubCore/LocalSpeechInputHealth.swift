import Foundation

/// Ephemeral counters only. No samples, transcript, recording or device identity.
/// An audio level measures input energy, not speech or recognition accuracy.
public struct LocalSpeechInputHealth: Equatable, Sendable {
    public private(set) var frames: Int64 = 0
    public private(set) var peak: Float = 0
    public private(set) var lastReceivedAt: Date?
    public private(set) var rejectedWindows = 0
    public init() {}
    public var seconds: Double { Double(frames)/Double(LocalSpeechChunk.sampleRate) }
    public var decibels: Double? { peak > 0 ? max(-120, 20*log10(Double(peak))) : nil }
    public mutating func receive(_ samples: [Float], at date: Date = .now) {
        guard !samples.isEmpty, samples.count <= LocalSpeechChunker.maximumAppendFrames,
              samples.allSatisfy({ $0.isFinite && abs($0) <= 2 }), frames <= Int64.max-Int64(samples.count) else { return }
        frames += Int64(samples.count); peak = samples.reduce(Float(0)) { max($0, abs($1)) }; lastReceivedAt = date
    }
    public mutating func rejectedWindow() { if rejectedWindows < Int.max { rejectedWindows += 1 } }
    public func description(now: Date = .now, live: Bool) -> String {
        guard frames > 0 else { return "No audio received. Check the selected app or microphone; audio is not inferred from a shared window." }
        let level = decibels.map { String(format: "%.0f dBFS", $0) } ?? "digital silence"
        let stale = live && lastReceivedAt.map { now.timeIntervalSince($0) > 5 } == true
        let gaps = rejectedWindows > 0 ? " · \(rejectedWindows) recognition window(s) rejected; review gaps" : ""
        return String(format: "%.1f s received", seconds)+" · "+(stale ? "input has not delivered audio for 5 seconds" : "latest level: "+level)+gaps
    }
}
