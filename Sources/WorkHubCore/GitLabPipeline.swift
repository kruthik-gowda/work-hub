import Foundation

public struct GitLabPipelineSnapshot: Decodable, Equatable, Sendable {
    public enum Tone: Equatable, Sendable {
        case positive
        case warning
        case negative
        case neutral
    }

    public let id: Int?
    public let status: String?
    public let duration: Int?
    public let queued_duration: Int?
    public let created_at: String?
    public let started_at: String?
    public let web_url: String?

    public var tone: Tone {
        switch status?.lowercased() {
        case "success": .positive
        case "failed": .negative
        case "running", "pending", "canceled", "cancelled", "manual", "scheduled", "waiting_for_resource": .warning
        default: .neutral
        }
    }

    public func queuedSeconds(now: Date = .now) -> Int? {
        queued_duration ?? (status?.lowercased() == "pending" ? elapsedSince(created_at, now: now) : nil)
    }

    public func runSeconds(now: Date = .now) -> Int? {
        duration ?? (status?.lowercased() == "running" ? elapsedSince(started_at, now: now) : nil)
    }

    public func statusLine(now: Date = .now) -> String {
        guard let status, !status.isEmpty else { return "Pipeline status unavailable" }
        let normalized = status.lowercased()
        if normalized == "pending" {
            let waited = queued_duration ?? elapsedSince(created_at, now: now)
            return "Pipeline pending" + (waited.map { " · queued \(Self.formatDuration($0))" } ?? "")
        }

        var pieces = ["Pipeline \(normalized.replacingOccurrences(of: "_", with: " "))"]
        let runTime = duration ?? (normalized == "running" ? elapsedSince(started_at, now: now) : nil)
        if let runTime {
            pieces.append(normalized == "running" ? "\(Self.formatDuration(runTime)) so far" : "run \(Self.formatDuration(runTime))")
        }
        if let queued = queued_duration, queued > 0 {
            pieces.append("queued \(Self.formatDuration(queued))")
        }
        return pieces.joined(separator: " · ")
    }

    private func elapsedSince(_ timestamp: String?, now: Date) -> Int? {
        guard let timestamp, let start = Self.parseDate(timestamp) else { return nil }
        return max(0, Int(now.timeIntervalSince(start)))
    }

    private static func parseDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let regular = ISO8601DateFormatter()
        return regular.date(from: value)
    }

    private static func formatDuration(_ value: Int) -> String {
        let seconds = max(value, 0)
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let remainder = seconds % 60
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m \(remainder)s" }
        return "\(remainder)s"
    }
}
