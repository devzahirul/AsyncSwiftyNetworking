import Foundation

// MARK: - Decoding Any Decodable

public extension URLSessionNetworkClient {

    /// Sends a request and decodes the body as any `Decodable` type, using the client's base URL.
    ///
    /// Unlike `request(_:)`, the response type doesn't need to conform to
    /// `HTTPResponseDecodable` or declare a `statusCode`, so arrays, strings and third-party
    /// types work directly:
    /// ```swift
    /// let users: [User] = try await client.send(.get("/users"))
    /// ```
    /// - Parameters:
    ///   - endpoint: The endpoint to request.
    ///   - type: The type to decode. Usually inferred.
    /// - Returns: The decoded body.
    func send<T: Decodable>(_ endpoint: Endpoint, as type: T.Type = T.self) async throws -> T {
        guard let baseURL = storedBaseURL else {
            throw NetworkError.invalidURL
        }
        return try await send(endpoint, baseUrl: baseURL, as: type)
    }

    /// Sends a request to `baseUrl` and decodes the body as any `Decodable` type.
    /// - Parameters:
    ///   - endpoint: The endpoint to request.
    ///   - baseUrl: The base URL for the API.
    ///   - type: The type to decode. Usually inferred.
    /// - Returns: The decoded body.
    func send<T: Decodable>(_ endpoint: Endpoint, baseUrl: String, as type: T.Type = T.self) async throws -> T {
        let request = try buildRequest(for: endpoint, baseUrl: baseUrl)
        let (data, _) = try await withRetry(request) { try await self.exchange(request) }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw NetworkError.decodingError(error.localizedDescription)
        }
    }
}
