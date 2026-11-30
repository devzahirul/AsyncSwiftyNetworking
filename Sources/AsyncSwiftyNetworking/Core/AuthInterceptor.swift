import Foundation

/// An interceptor that adds the Authorization header with a Bearer token.
/// Thread-safe implementation for concurrent use.
///
/// Requests whose endpoint returns `false` from `requiresAuthentication` (or that use
/// `RequestBuilder.noAuthentication()`) are left without a token.
///
/// The token is only sent where it can't leak:
/// - never over plain `http`, except to `localhost` / `127.0.0.1` / `::1` for development;
/// - when `allowedHosts` is set, only to those hosts. Set it to your API's host so the token
///   never reaches a CDN, analytics service or other third party the same client calls.
///   `URLSessionNetworkClient.withAuth(baseURL:...)` sets it from the base URL.
public final class AuthInterceptor: RequestInterceptor, @unchecked Sendable {

    /// Internal header the client uses to mark requests that must not get a token.
    /// The client removes it before the request is sent.
    public static let skipAuthenticationHeader = "X-Skip-Authentication"

    /// Whether the client marked `request` as not using the access token.
    static func skipsAuthentication(_ request: URLRequest) -> Bool {
        request.value(forHTTPHeaderField: skipAuthenticationHeader) == "true"
    }

    /// Hosts that may receive the token over plain `http`, for local development.
    static let localHosts: Set<String> = ["localhost", "127.0.0.1", "::1"]

    /// Whether the access token may be attached to `request`.
    static func mayAttachToken(to request: URLRequest, allowedHosts: Set<String>?) -> Bool {
        guard !skipsAuthentication(request),
              let url = request.url,
              let host = url.host?.lowercased() else {
            return false
        }
        if let allowedHosts, !allowedHosts.contains(where: { $0.lowercased() == host }) {
            return false
        }
        return url.scheme?.lowercased() == "https" || localHosts.contains(host)
    }

    private let storage: TokenStorage
    private let allowedHosts: Set<String>?

    /// Initializes the interceptor with a token storage.
    /// - Parameters:
    ///   - storage: The token storage to read from. Defaults to the shared container.
    ///   - allowedHosts: If set, the token is only attached to requests for these hosts.
    ///     `nil` (the default) allows any host over HTTPS.
    public init(storage: TokenStorage = TokenStorageContainer.shared, allowedHosts: Set<String>? = nil) {
        self.storage = storage
        self.allowedHosts = allowedHosts
    }

    public func intercept(_ request: URLRequest) async throws -> URLRequest {
        var modifiedRequest = request

        if Self.mayAttachToken(to: request, allowedHosts: allowedHosts), let token = storage.currentToken {
            modifiedRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        return modifiedRequest
    }
}
