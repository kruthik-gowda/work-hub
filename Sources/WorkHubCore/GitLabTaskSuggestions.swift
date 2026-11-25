import Foundation

public struct GitLabReviewSignal: Sendable {
    public let baseURL: URL
    public let mergeRequestID: Int
    public let reference: String
    public let title: String
    public let updatedAt: String
    public let mergeRequestURL: URL?
    public let needsYourReply: Bool
    public let pipeline: GitLabPipelineSnapshot?

    public init(
        baseURL: URL,
        mergeRequestID: Int,
        reference: String,
        title: String,
        updatedAt: String,
        mergeRequestURL: URL?,
        needsYourReply: Bool,
        pipeline: GitLabPipelineSnapshot?
    ) {
        self.baseURL = baseURL
        self.mergeRequestID = mergeRequestID
        self.reference = reference
        self.title = title
        self.updatedAt = updatedAt
        self.mergeRequestURL = mergeRequestURL
        self.needsYourReply = needsYourReply
        self.pipeline = pipeline
    }
}

/// Produces review tasks only from explicit, structured signals. It does not
/// read message bodies or invoke an AI/CLI tool.
public enum GitLabTaskSuggester {
    public static func suggestion(
        for signal: GitLabReviewSignal,
        now: Date = .now,
        queuedAttentionAfter: Int = 300,
        runningAttentionAfter: Int = 900
    ) -> LocalTaskSuggestion? {
        suggestions(for: signal, now: now, queuedAttentionAfter: queuedAttentionAfter, runningAttentionAfter: runningAttentionAfter).first
    }

    /// Returns each independent follow-up signal for an MR. A reviewer reply
    /// and a pipeline problem can require separate actions at the same time.
    public static func suggestions(
        for signal: GitLabReviewSignal,
        now: Date = .now,
        queuedAttentionAfter: Int = 300,
        runningAttentionAfter: Int = 900
    ) -> [LocalTaskSuggestion] {
        let reference = signal.reference.isEmpty ? "!\(signal.mergeRequestID)" : signal.reference
        var suggestions: [LocalTaskSuggestion] = []
        if signal.needsYourReply {
            suggestions.append(make(
                title: "Reply to author on \(reference)",
                detail: "An author replied in a thread you commented on. Review the thread and decide whether you need to respond.",
                sourceKey: "gitlab|\(hostKey(signal.baseURL))|mr:\(signal.mergeRequestID)|reply:\(signal.updatedAt)",
                signal: signal,
                preferredEvidenceURL: signal.mergeRequestURL,
                priority: .high
            ))
        }

        guard let pipeline = signal.pipeline, let status = pipeline.status?.lowercased() else { return suggestions }
        let pipelineKey = pipeline.id.map(String.init) ?? "updated:\(signal.updatedAt)"
        switch status {
        case "failed":
            suggestions.append(make(
                title: "Inspect failed pipeline for \(reference)",
                detail: "The latest merge request pipeline failed. Open the pipeline to inspect its job results.",
                sourceKey: "gitlab|\(hostKey(signal.baseURL))|mr:\(signal.mergeRequestID)|pipeline:\(pipelineKey):failed",
                signal: signal,
                preferredEvidenceURL: pipeline.web_url.flatMap(URL.init(string:)),
                priority: .urgent
            ))
        case "pending":
            guard let wait = pipeline.queuedSeconds(now: now), wait >= queuedAttentionAfter else { return suggestions }
            suggestions.append(make(
                title: "Check queued pipeline for \(reference)",
                detail: "The latest pipeline has waited in the queue for at least \(formatDuration(queuedAttentionAfter)). Check its current state and queue time.",
                sourceKey: "gitlab|\(hostKey(signal.baseURL))|mr:\(signal.mergeRequestID)|pipeline:\(pipelineKey):queued",
                signal: signal,
                preferredEvidenceURL: pipeline.web_url.flatMap(URL.init(string:)),
                priority: .high
            ))
        case "running":
            guard let runtime = pipeline.runSeconds(now: now), runtime >= runningAttentionAfter else { return suggestions }
            suggestions.append(make(
                title: "Check long-running pipeline for \(reference)",
                detail: "The latest pipeline has been running for at least \(formatDuration(runningAttentionAfter)). Check its current state and elapsed time.",
                sourceKey: "gitlab|\(hostKey(signal.baseURL))|mr:\(signal.mergeRequestID)|pipeline:\(pipelineKey):running",
                signal: signal,
                preferredEvidenceURL: pipeline.web_url.flatMap(URL.init(string:)),
                priority: .high
            ))
        default:
            break
        }
        return suggestions
    }

    /// Returns only pipeline follow-ups for authored MRs, where the author's
    /// own reply is not a review-queue action but pipeline state still needs
    /// the same configured attention thresholds and evidence handling.
    public static func pipelineSuggestions(
        for signal: GitLabReviewSignal,
        now: Date = .now,
        queuedAttentionAfter: Int = 300,
        runningAttentionAfter: Int = 900
    ) -> [LocalTaskSuggestion] {
        suggestions(
            for: signal,
            now: now,
            queuedAttentionAfter: queuedAttentionAfter,
            runningAttentionAfter: runningAttentionAfter
        ).filter { $0.sourceKey.contains("|pipeline:") }
    }

    private static func make(
        title: String,
        detail: String,
        sourceKey: String,
        signal: GitLabReviewSignal,
        preferredEvidenceURL: URL?,
        priority: DailyTaskPriority
    ) -> LocalTaskSuggestion {
        let evidence = [preferredEvidenceURL, signal.mergeRequestURL]
            .compactMap { $0 }
            .first(where: { isSameHTTPSOrigin($0, signal.baseURL) })
        return LocalTaskSuggestion(title: title, detail: detail, sourceLabel: "GitLab", sourceKey: sourceKey, evidenceURL: evidence, priority: priority)
    }

    private static func hostKey(_ url: URL) -> String {
        "\(url.host?.lowercased() ?? "unknown"):\(url.port ?? 443)"
    }

    private static func formatDuration(_ seconds: Int) -> String {
        let minutes = max(seconds, 0) / 60
        let remainder = max(seconds, 0) % 60
        return minutes > 0 ? "\(minutes)m \(remainder)s" : "\(remainder)s"
    }

    private static func isSameHTTPSOrigin(_ candidate: URL, _ base: URL) -> Bool {
        candidate.scheme?.lowercased() == "https" &&
        candidate.host?.lowercased() == base.host?.lowercased() &&
        (candidate.port ?? 443) == (base.port ?? 443)
    }
}
