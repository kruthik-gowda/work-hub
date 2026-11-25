import Foundation

private final class LocalOllamaRedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public enum LocalOllamaModelCatalog {
    public static let maximumResponseBytes = 1_000_000

    public enum CatalogError: LocalizedError, Equatable {
        case unavailable
        case invalidResponse
        case responseTooLarge
        case noModels
        case cloudModelsUnavailable

        public var errorDescription: String? {
            switch self {
            case .unavailable: "Local Ollama is unavailable at 127.0.0.1:11434. Start Ollama, then try again."
            case .invalidResponse: "Local Ollama returned a model list Work Hub could not read."
            case .responseTooLarge: "Local Ollama returned an unexpectedly large model list."
            case .noModels: "Ollama is running, but no local models are installed. Install a model in Ollama, then try again."
            case .cloudModelsUnavailable: "Ollama lists only cloud models. Work Hub hides cloud models so selected work context stays on this Mac. Choose an installed local model."
            }
        }
    }

    /// Queries the local Ollama model catalog after an explicit user action.
    /// The request contains no prompt, task text, credentials, or API key.
    public static func load() async throws -> [String] {
        let endpoint = URL(string: "http://127.0.0.1:11434/api/tags")!
        guard isApprovedEndpoint(endpoint) else { throw CatalogError.unavailable }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        let redirectBlocker = LocalOllamaRedirectBlocker()
        let session = URLSession(configuration: .ephemeral, delegate: redirectBlocker, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (data, response) = try await BoundedHTTPResponseReader.read(
                request,
                using: session,
                maximumBytes: maximumResponseBytes,
                delegate: redirectBlocker
            )
            guard response.statusCode == 200,
                  isApprovedEndpoint(response.url) else {
                throw CatalogError.unavailable
            }
            return try parse(data)
        } catch BoundedHTTPResponseError.responseTooLarge(_) {
            throw CatalogError.responseTooLarge
        } catch let error as CatalogError {
            throw error
        } catch {
            throw CatalogError.unavailable
        }
    }

    public static func isApprovedEndpoint(_ url: URL?) -> Bool {
        guard let url,
              url.scheme == "http",
              url.host == "127.0.0.1",
              url.port == 11434,
              url.path == "/api/tags",
              url.user == nil,
              url.password == nil,
              url.query == nil,
              url.fragment == nil else { return false }
        return true
    }

    public static func parse(_ data: Data) throws -> [String] {
        guard let payload = try? JSONDecoder().decode(ModelList.self, from: data) else {
            throw CatalogError.invalidResponse
        }
        let candidates: [String] = payload.models.compactMap { model in
            guard model.remote_host == nil, model.remote_model == nil else { return nil }
            let name = (model.name ?? model.model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 200 else { return nil }
            return name
        }
        let localNames = candidates.filter { !isCloudModelName($0) }
        let names = Array(Set(localNames)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        guard !names.isEmpty else {
            if !candidates.isEmpty { throw CatalogError.cloudModelsUnavailable }
            throw CatalogError.noModels
        }
        return names
    }

    /// Ollama cloud models use a `:cloud` tag in its app and CLI. Reject those
    /// names even when a caller bypasses the local model picker.
    public static func isCloudModelName(_ name: String) -> Bool {
        let value = name.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return value == "cloud" || value.hasSuffix(":cloud") || value.hasSuffix("-cloud") || value.contains("ollama.com/")
    }

    private struct ModelList: Decodable {
        let models: [Model]
    }

    private struct Model: Decodable {
        let name: String?
        let model: String?
        let remote_host: String?
        let remote_model: String?
    }
}
