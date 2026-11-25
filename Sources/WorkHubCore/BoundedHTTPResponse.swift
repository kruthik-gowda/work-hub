import Foundation

public enum BoundedHTTPResponseError: LocalizedError, Equatable {
    case invalidLimit
    case responseTooLarge(maximumBytes: Int)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .invalidLimit:
            "Work Hub rejected an invalid response-size limit."
        case .responseTooLarge(let maximumBytes):
            "Provider response exceeded Work Hub’s \(maximumBytes)-byte safety limit."
        case .invalidResponse:
            "Provider returned a non-HTTP response."
        }
    }
}

/// Accumulates a response body only while it remains within a fixed byte cap.
public struct BoundedHTTPResponseBody: Sendable {
    public let maximumBytes: Int
    public private(set) var data = Data()

    public init(maximumBytes: Int) {
        self.maximumBytes = max(0, maximumBytes)
    }

    public mutating func reserveCapacity(_ capacity: Int) {
        data.reserveCapacity(min(max(0, capacity), maximumBytes))
    }

    public mutating func append(_ byte: UInt8) throws {
        guard data.count < maximumBytes else {
            throw BoundedHTTPResponseError.responseTooLarge(maximumBytes: maximumBytes)
        }
        data.append(byte)
    }
}

public enum BoundedHTTPResponseReader {
    /// Streams a response body into a capped buffer. Redirect handling remains
    /// the caller's responsibility and is preserved by passing its delegate.
    public static func read(
        _ request: URLRequest,
        using session: URLSession,
        maximumBytes: Int,
        delegate: URLSessionTaskDelegate? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        try ProviderReadScope.validate()
        guard maximumBytes > 0 else { throw BoundedHTTPResponseError.invalidLimit }
        let (bytes, rawResponse) = try await session.bytes(for: request, delegate: delegate)
        try ProviderReadScope.validate()
        guard let response = rawResponse as? HTTPURLResponse else {
            throw BoundedHTTPResponseError.invalidResponse
        }
        if response.expectedContentLength > Int64(maximumBytes) {
            throw BoundedHTTPResponseError.responseTooLarge(maximumBytes: maximumBytes)
        }

        var body = BoundedHTTPResponseBody(maximumBytes: maximumBytes)
        if response.expectedContentLength > 0 {
            body.reserveCapacity(Int(response.expectedContentLength))
        }
        for try await byte in bytes {
            try body.append(byte)
            if body.data.count & 4095 == 0 { try ProviderReadScope.validate() }
        }
        try ProviderReadScope.validate()
        return (body.data, response)
    }
}
