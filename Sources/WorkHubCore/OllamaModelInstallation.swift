import Foundation
import CoreFoundation

public enum OllamaInstallChoice: String, CaseIterable, Sendable {
    case compact = "qwen3.5:4b", larger = "qwen3.5:9b"
    public var label: String { self == .compact ? "Qwen 3.5 4B · about 4 GB" : "Qwen 3.5 9B · about 8 GB" }
}
public struct OllamaPullProgress: Sendable {
    public let completed: Int64
    public let total: Int64
    public let success: Bool
    public static func parse(_ data: Data) throws -> Self {
        guard data.count <= 8192, let row = try JSONSerialization.jsonObject(with:data) as? [String:Any], row["error"] == nil, let status = row["status"] as? String, status.utf8.count <= 200 else { throw LocalModelError.invalid }
        func integer(_ key: String) throws -> Int64 {
            guard let raw = row[key] else { return 0 }
            guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite,
                  number.doubleValue >= 0, number.doubleValue <= 12_000_000_000, number.doubleValue.rounded(.down) == number.doubleValue else { throw LocalModelError.invalid }
            return number.int64Value
        }
        let total = try integer("total"), completed = try integer("completed")
        guard (0...12_000_000_000).contains(total), completed >= 0, completed <= total else { throw LocalModelError.invalid }
        return .init(completed:completed,total:total,success:status == "success")
    }
}
public struct OllamaPullDecoder {
    private var line = Data()
    private var consumed = 0
    private var records = 0
    public private(set) var success = false
    public init() {}
    public mutating func append(_ byte: UInt8) throws -> OllamaPullProgress? {
        consumed += 1; guard consumed <= 8_000_000 else { throw LocalModelError.invalid }
        if byte != 10 { guard line.count < 8192 else { throw LocalModelError.invalid }; line.append(byte); return nil }
        return try publish()
    }
    private mutating func publish() throws -> OllamaPullProgress? {
        guard !line.isEmpty else { return nil }
        records += 1; guard records <= 20_000, !success else { throw LocalModelError.invalid }
        let update = try OllamaPullProgress.parse(line); success = update.success; line = Data(); return update
    }
    public mutating func finish() throws -> OllamaPullProgress? {
        let last = try publish(); guard success else { throw LocalModelError.invalid }; return last
    }
}
private final class PullRedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition,URLCredential?) -> Void) { completionHandler(.cancelAuthenticationChallenge,nil) }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
public enum OllamaModelInstallation {
    public static func request(_ choice: OllamaInstallChoice) throws -> URLRequest { try LocalModelHTTP.request("pull",body:["model":choice.rawValue,"stream":true],timeout:60) }
    public static func pull(_ choice: OllamaInstallChoice, progress: @escaping @Sendable (OllamaPullProgress) -> Void) async throws -> LocalOllamaMeetingModel {
        try NetworkAccessPolicy.requireOnline(); try Task.checkCancellation()
        let blocker = PullRedirectBlocker(), session = URLSession(configuration:LocalModelHTTP.configuration(),delegate:blocker,delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let request = try request(choice)
        return try await withTaskCancellationHandler {
            let (bytes,raw) = try await session.bytes(for:request,delegate:blocker)
            guard let response = raw as? HTTPURLResponse, response.statusCode == 200, response.url == request.url else { throw LocalModelError.unavailable }
            var decoder = OllamaPullDecoder(), consumed = 0
            let deadline = ContinuousClock.now.advanced(by:.seconds(2700))
            for try await byte in bytes {
                try Task.checkCancellation(); consumed += 1
                guard ContinuousClock.now < deadline else { throw LocalModelError.invalid }
                if consumed & 4095 == 0 { try NetworkAccessPolicy.requireOnline() }
                if let update = try decoder.append(byte) { progress(update) }
            }
            if let update = try decoder.finish() { progress(update) }
            try Task.checkCancellation(); try NetworkAccessPolicy.requireOnline()
            guard decoder.success, let installed = try await LocalOllamaMeetingModel.list().first(where:{ $0.name == choice.rawValue }) else { throw LocalModelError.invalid }
            return installed
        } onCancel: { session.invalidateAndCancel() }
    }
}
