import Foundation

/// Generic Mutation Service for POST/PUT/DELETE requests with dynamic body
public final class GenericMutationService<Request: Encodable, Response: HTTPResponseDecodable>: @unchecked Sendable {

    private let path: String
    private let method: HTTPMethod
    private let loggingEnabled: Bool
    private let requiresAuthentication: Bool
    private let client = LazyNetworkClient()

    /// Initialize with HTTP method and path
    /// - Parameters:
    ///   - method: The HTTP method.
    ///   - path: The endpoint path.
    ///   - loggingEnabled: Whether `LoggingInterceptor` may log these requests. Pass `false`
    ///     for mutations that carry credentials or personal data, such as login or signup.
    ///   - requiresAuthentication: Whether these requests use the access token. Pass `false`
    ///     for login and signup, so a wrong password is reported instead of refreshing a token.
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
    }

    /// Execute the mutation with request body
    public func execute(_ request: Request) async throws -> Response {
        let resolvedClient = getClient()
        var builder = createBuilder().body(request)
        if !loggingEnabled {
            builder = builder.noLogging()
        }
        if !requiresAuthentication {
            builder = builder.noAuthentication()
        }
        return try await resolvedClient.request(builder)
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

    private func getClient() -> URLSessionNetworkClient {
        client.get { DI.shared.resolve(URLSessionNetworkClient.self) }
    }
}
