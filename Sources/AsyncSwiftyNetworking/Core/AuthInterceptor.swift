import Foundation

/// An interceptor that adds the Authorization header with a Bearer token.
/// Thread-safe implementation for concurrent use.
///
/// Requests whose endpoint returns `false` from `requiresAuthentication` (or that use
/// `RequestBuilder.noAuthentication()`) are left without a token.
public final class AuthInterceptor: RequestInterceptor, @unchecked Sendable {

    /// Internal header the client uses to mark requests that must not get a token.
    /// The client removes it before the request is sent.
    public static let skipAuthenticationHeader = "X-Skip-Authentication"

    /// Whether the client marked `request` as not using the access token.
    static func skipsAuthentication(_ request: URLRequest) -> Bool {
        request.value(forHTTPHeaderField: skipAuthenticationHeader) == "true"
    }

    private let storage: TokenStorage

    /// Initializes the interceptor with a token storage.
    /// - Parameter storage: The token storage to read from. Defaults to the shared container.
    public init(storage: TokenStorage = TokenStorageContainer.shared) {
        self.storage = storage
    }

    public func intercept(_ request: URLRequest) async throws -> URLRequest {
        var modifiedRequest = request

        if !Self.skipsAuthentication(request), let token = storage.currentToken {
            modifiedRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        return modifiedRequest
    }
}
