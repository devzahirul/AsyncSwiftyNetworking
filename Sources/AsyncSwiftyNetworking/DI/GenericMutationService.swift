import Foundation

/// Generic Mutation Service for POST/PUT/DELETE requests with dynamic body
public final class GenericMutationService<Request: Encodable, Response: HTTPResponseDecodable>: @unchecked Sendable {

    private let path: String
    private let method: HTTPMethod
    private let loggingEnabled: Bool
    private let requiresAuthentication: Bool
    private let client: LazyNetworkClient

    /// Initialize with HTTP method and path
    /// - Parameters:
    ///   - method: The HTTP method.
    ///   - path: The endpoint path.
    ///   - loggingEnabled: Whether `LoggingInterceptor` may log these requests. Pass `false`
    ///     for mutations that carry credentials or personal data, such as login or signup.
    ///   - requiresAuthentication: Whether these requests use the access token. Pass `false`
    ///     for login and signup, so a wrong password is reported instead of refreshing a token.
    ///   - container: The DI container to resolve a `URLSessionNetworkClient` from, the first
    ///     time it's needed. Default is `DI.shared`.
    public init(
        _ method: HTTPMethod,
        _ path: String,
        loggingEnabled: Bool = true,
        requiresAuthentication: Bool = true,
        container: DI = .shared
    ) {
        self.method = method
        self.path = path
        self.loggingEnabled = loggingEnabled
        self.requiresAuthentication = requiresAuthentication
        self.client = LazyNetworkClient(container: container)
    }

    /// Initialize with HTTP method and path, resolving the client from `DI.shared`.
    ///
    /// Kept with its 2.1.0 signature, so code that refers to it by name still compiles (#71).
    public init(
        _ method: HTTPMethod,
        _ path: String,
        loggingEnabled: Bool = true,
        requiresAuthentication: Bool = true
    ) {
        self.method = method
        self.path = path
        self.loggingEnabled = loggingEnabled
        self.requiresAuthentication = requiresAuthentication
        self.client = LazyNetworkClient(container: .shared)
    }

    /// Initialize with a client that has a base URL.
    /// - Parameters:
    ///   - method: The HTTP method.
    ///   - path: The endpoint path.
    ///   - loggingEnabled: Whether `LoggingInterceptor` may log these requests.
    ///   - requiresAuthentication: Whether these requests use the access token.
    ///   - client: The client that sends the requests.
    public init(
        _ method: HTTPMethod,
        _ path: String,
        loggingEnabled: Bool = true,
        requiresAuthentication: Bool = true,
        client: URLSessionNetworkClient
    ) {
        self.method = method
        self.path = path
        self.loggingEnabled = loggingEnabled
        self.requiresAuthentication = requiresAuthentication
        self.client = LazyNetworkClient(.urlSession(client))
    }

    /// Initialize with any `NetworkClient`, such as a test double, sending requests to `baseURL`.
    /// - Parameters:
    ///   - method: The HTTP method.
    ///   - path: The endpoint path.
    ///   - loggingEnabled: Whether `LoggingInterceptor` may log these requests.
    ///   - requiresAuthentication: Whether these requests use the access token.
    ///   - client: The client that sends the requests.
    ///   - baseURL: The base URL for the requests.
    public init(
        _ method: HTTPMethod,
        _ path: String,
        loggingEnabled: Bool = true,
        requiresAuthentication: Bool = true,
        client: any NetworkClient,
        baseURL: String
    ) {
        self.method = method
        self.path = path
        self.loggingEnabled = loggingEnabled
        self.requiresAuthentication = requiresAuthentication
        self.client = LazyNetworkClient(.client(client, baseURL: baseURL))
    }

    /// Execute the mutation with request body
    /// - Throws: `NetworkError` if the request fails, or if no client was given and none is
    ///   registered in the container.
    public func execute(_ request: Request) async throws -> Response {
        var builder = createBuilder().body(request)
        if !loggingEnabled {
            builder = builder.noLogging()
        }
        if !requiresAuthentication {
            builder = builder.noAuthentication()
        }
        return try await client.request(builder)
    }

    private func createBuilder() -> RequestBuilder {
        switch method {
        case .get: return .get(path)
        case .post: return .post(path)
        case .put: return .put(path)
        case .delete: return .delete(path)
        case .patch: return .patch(path)
        }
    }
}
