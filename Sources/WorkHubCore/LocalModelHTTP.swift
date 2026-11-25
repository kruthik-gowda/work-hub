import Foundation

public enum LocalModelError: LocalizedError, Equatable {
    case unavailable, invalid, changed, busy, integrity, structuredOutputUnavailable
    public var errorDescription: String? {
        switch self {
        case .unavailable: "Local Ollama is unavailable. Open Ollama, check installed models, then retry. No cloud fallback was used."
        case .invalid: "The local model returned an incomplete or invalid response. Nothing was saved automatically."
        case .changed: "The selected local model changed or is no longer installed. Check models and select it again before analysis."
        case .busy: "A model installation is already running. Wait or cancel it first."
        case .integrity: "The model files did not pass verification. Your previous installation was kept; retry the download."
        case .structuredOutputUnavailable: "This local runtime cannot constrain JSON output for the selected model."
        }
    }
}
private final class ModelRedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition,URLCredential?) -> Void) { completionHandler(.cancelAuthenticationChallenge,nil) }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
public enum LocalModelHTTP {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data,HTTPURLResponse)
    public static func endpoint(_ path: String) -> URL { URL(string:"http://127.0.0.1:11434/api/"+path)! }
    public static func request(_ path: String, body: [String:Any]? = nil, timeout: TimeInterval = 90) throws -> URLRequest {
        guard ["tags","chat","pull"].contains(path) else { throw LocalModelError.invalid }
        var request = URLRequest(url:endpoint(path),cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:timeout)
        request.httpMethod = body == nil ? "GET" : "POST"; request.httpShouldHandleCookies = false
        request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        if let body { request.setValue("application/json",forHTTPHeaderField:"Content-Type"); request.httpBody = try JSONSerialization.data(withJSONObject:body) }
        return request
    }
    public static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil; config.httpCookieStorage = nil; config.urlCache = nil; config.connectionProxyDictionary = [:]
        return config
    }
    public static func read(_ request: URLRequest) async throws -> (Data,HTTPURLResponse) {
        guard ["tags","chat","pull"].contains(request.url?.lastPathComponent ?? ""), request.url == endpoint(request.url!.lastPathComponent) else { throw LocalModelError.invalid }
        let blocker = ModelRedirectBlocker(), session = URLSession(configuration:configuration(),delegate:blocker,delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        do { return try await BoundedHTTPResponseReader.read(request,using:session,maximumBytes:request.url?.lastPathComponent == "tags" ? 1_000_000 : 64_000,delegate:blocker) }
        catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw LocalModelError.unavailable }
    }
    public static func checked(_ request: URLRequest, using transport: Transport) async throws -> Data {
        try Task.checkCancellation()
        let (data,response) = try await transport(request)
        try Task.checkCancellation()
        if response.url == request.url, request.url == endpoint("chat"), response.statusCode == 501, data.count <= 64_000,
           let object = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any], Set(object.keys) == ["error"], object["error"] as? String == "structured output is unavailable" { throw LocalModelError.structuredOutputUnavailable }
        guard response.statusCode == 200, response.url == request.url, data.count <= (request.url?.lastPathComponent == "tags" ? 1_000_000 : 64_000) else { throw LocalModelError.invalid }
        return data
    }
}

public struct LocalOllamaMeetingModel: Codable, Hashable, Identifiable, Sendable {
    public let name: String
    public let digest: String
    public var id: String { name+"@"+digest }
    private enum CodingKeys: String, CodingKey { case name, digest }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy:CodingKeys.self)
        try self.init(name:values.decode(String.self,forKey:.name),digest:values.decode(String.self,forKey:.digest))
    }
    public init(name: String, digest: String) throws {
        guard Self.safeName(name), digest.count == 64, digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw LocalModelError.invalid }
        self.name = name; self.digest = digest
    }
    public static func safeName(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 200 && !value.hasPrefix("-") && !LocalOllamaModelCatalog.isCloudModelName(value) && value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45,46,47,58,95].contains($0) }
    }
    public static func list(using transport: LocalModelHTTP.Transport = LocalModelHTTP.read) async throws -> [Self] {
        try parse(await LocalModelHTTP.checked(LocalModelHTTP.request("tags",timeout:5),using:transport))
    }
    public static func parse(_ data: Data) throws -> [Self] {
        guard data.count <= 1_000_000, let root = try JSONSerialization.jsonObject(with:data) as? [String:Any], let rows = root["models"] as? [[String:Any]], rows.count <= 1000 else { throw LocalModelError.invalid }
        var models: [Self] = [], seen = Set<String>(), duplicated = Set<String>()
        for row in rows {
            guard row["remote_host"] == nil || row["remote_host"] is NSNull, row["remote_model"] == nil || row["remote_model"] is NSNull,
                  let name = row["name"] as? String ?? row["model"] as? String, let digest = row["digest"] as? String,
                  let model = try? Self(name:name,digest:digest.hasPrefix("sha256:") ? String(digest.dropFirst(7)) : digest) else { continue }
            if !seen.insert(name).inserted { duplicated.insert(name) }; models.append(model)
        }
        return models.filter { !duplicated.contains($0.name) }.sorted { $0.name < $1.name }
    }
    public func validate(using transport: LocalModelHTTP.Transport = LocalModelHTTP.read) async throws {
        guard try await Self.list(using:transport).contains(self) else { throw LocalModelError.changed }
    }
}
