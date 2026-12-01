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
    /// `Data` (and `RawDataResponse`) receive the raw body, and `VoidResponse` accepts any body,
    /// including none. For a response without a body, `send(_:)` without a result type is simpler.
    /// - Parameters:
    ///   - endpoint: The endpoint to request.
    ///   - type: The type to decode. Usually inferred.
    /// - Returns: The decoded body.
    func send<T: Decodable>(_ endpoint: Endpoint, as type: T.Type = T.self) async throws -> T {
        try await send(endpoint, baseUrl: requireBaseURL(), as: type)
    }

    /// Sends a request to `baseUrl` and decodes the body as any `Decodable` type.
    /// - Parameters:
    ///   - endpoint: The endpoint to request.
    ///   - baseUrl: The base URL for the API.
    ///   - type: The type to decode. Usually inferred.
    /// - Returns: The decoded body.
    func send<T: Decodable>(_ endpoint: Endpoint, baseUrl: String, as type: T.Type = T.self) async throws -> T {
        let (body, response) = try await self.data(endpoint, baseUrl: baseUrl)
        return try decodeBody(body, as: T.self, response: response)
    }

    // MARK: - Responses Without a Body

    /// Sends a request whose response has no body worth decoding, such as a `204 No Content`
    /// reply to a DELETE, using the client's base URL.
    ///
    /// ```swift
    /// try await client.send(.delete("/sessions/current"))
    /// ```
    /// The status code is still checked, and any body is ignored.
    /// - Parameter endpoint: The endpoint to request.
    func send(_ endpoint: Endpoint) async throws {
        try await send(endpoint, baseUrl: requireBaseURL())
    }

    /// Sends a request to `baseUrl` whose response has no body worth decoding.
    /// - Parameters:
    ///   - endpoint: The endpoint to request.
    ///   - baseUrl: The base URL for the API.
    func send(_ endpoint: Endpoint, baseUrl: String) async throws {
        _ = try await data(endpoint, baseUrl: baseUrl)
    }

    // MARK: - Raw Responses

    /// Sends a request and returns the body as bytes, with the response, using the client's
    /// base URL. Interceptors, retries and status checks apply as for any other request.
    ///
    /// ```swift
    /// let (pdf, response) = try await client.data(.get("/invoices/42.pdf"))
    /// ```
    /// - Parameter endpoint: The endpoint to request.
    /// - Returns: The body and the HTTP response.
    func data(_ endpoint: Endpoint) async throws -> (Data, HTTPURLResponse) {
        try await data(endpoint, baseUrl: requireBaseURL())
    }

    /// Sends a request to `baseUrl` and returns the body as bytes, with the response.
    /// - Parameters:
    ///   - endpoint: The endpoint to request.
    ///   - baseUrl: The base URL for the API.
    /// - Returns: The body and the HTTP response.
    func data(_ endpoint: Endpoint, baseUrl: String) async throws -> (Data, HTTPURLResponse) {
        let request = try buildRequest(for: endpoint, baseUrl: baseUrl)
        return try await withRetry(request) { try await self.exchange(request) }
    }
}

// MARK: - Helpers

extension URLSessionNetworkClient {

    func requireBaseURL() throws -> String {
        guard let baseURL = storedBaseURL else {
            throw NetworkError.invalidURL
        }
        return baseURL
    }

    /// Decodes a body as `T`, handling the types that don't come from JSON the same way
    /// `request(_:)` does: `Data` and `RawDataResponse` get the raw bytes, and `VoidResponse`
    /// accepts any body.
    func decodeBody<T: Decodable>(_ data: Data, as type: T.Type, response: HTTPURLResponse) throws -> T {
        if T.self == Data.self, let raw = data as? T {
            return raw
        }
        if T.self == RawDataResponse.self, let raw = RawDataResponse(data: data, statusCode: response.statusCode) as? T {
            return raw
        }
        if T.self == VoidResponse.self, let empty = VoidResponse(statusCode: response.statusCode) as? T {
            return empty
        }
        guard !data.isEmpty else {
            // Say what happened, instead of the decoder's "The data isn't in the correct format".
            throw NetworkError.decodingError(
                "The response (status \(response.statusCode)) has no body to decode as \(T.self). "
                    + "Use send(_:) for responses without a body."
            )
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw NetworkError.decodingError(error.localizedDescription)
        }
    }
}
