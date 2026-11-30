import Foundation

// MARK: - Request Interceptor Protocol

/// A protocol for intercepting and modifying URLRequests before they are sent.
/// Must be `Sendable` for use with Swift Concurrency.
public protocol RequestInterceptor: Sendable {
    /// Intercepts and potentially modifies a URLRequest.
    /// - Parameter request: The original request.
    /// - Returns: The modified request.
    func intercept(_ request: URLRequest) async throws -> URLRequest
}

// MARK: - Response Interceptor Protocol

/// A protocol for intercepting responses after they are received.
/// Must be `Sendable` for use with Swift Concurrency.
public protocol ResponseInterceptor: Sendable {
    /// Intercepts a response and its data.
    /// - Parameters:
    ///   - response: The HTTP response.
    ///   - data: The response data.
    /// - Returns: Potentially modified data.
    func intercept(_ response: HTTPURLResponse, data: Data) async throws -> Data

    /// Intercepts a response together with the request that produced it.
    ///
    /// `URLSessionNetworkClient` calls this method. The default implementation forwards to
    /// `intercept(_:data:)`, so existing interceptors keep working. Implement it when the
    /// decision depends on the request, for example its logging settings or the token it carried.
    /// - Parameters:
    ///   - response: The HTTP response.
    ///   - data: The response data.
    ///   - request: The request after all request interceptors ran. It still carries the
    ///     client's internal `X-Log-*` headers, which are removed before sending.
    /// - Returns: Potentially modified data.
    func intercept(_ response: HTTPURLResponse, data: Data, for request: URLRequest) async throws -> Data
}

public extension ResponseInterceptor {
    func intercept(_ response: HTTPURLResponse, data: Data, for request: URLRequest) async throws -> Data {
        try await intercept(response, data: data)
    }
}
