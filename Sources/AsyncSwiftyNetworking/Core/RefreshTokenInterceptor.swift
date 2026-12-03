import Foundation

// MARK: - Token Refresh Handler

/// Protocol for handling token refresh operations.
/// Implement this to provide your app-specific token refresh logic.
public protocol TokenRefreshHandler: Sendable {
    /// Refreshes the authentication token.
    /// - Returns: The new access token.
    /// - Throws: An error if refresh fails (e.g., refresh token expired, requires re-login).
    func refreshToken() async throws -> String

    /// Refreshes the tokens, including a new refresh token if the server rotates them.
    ///
    /// Implement this instead of `refreshToken()` when your server issues a new refresh token
    /// with every refresh. When the returned pair has a refresh token and the token storage is
    /// an `ExtendedTokenStorage`, both tokens are saved. The default implementation calls
    /// `refreshToken()` and returns only the access token.
    func refreshTokens() async throws -> TokenPair

    /// Whether `error`, thrown by a refresh, means the user has to sign in again.
    ///
    /// - `true`: the refresh token was rejected. `onRefreshFailure(_:)` is called once, and every
    ///   request waiting for the refresh fails with `NetworkError.unauthorized`. Later 401s fail
    ///   the same way, without calling the refresh endpoint again, until different tokens are
    ///   saved (for example, when the user signs in).
    /// - `false`: the refresh may work later, for example after a timeout or a 5xx. The waiting
    ///   requests fail with that error, the tokens are kept, and the next 401 tries again.
    ///
    /// The default implementation returns `false` for the errors that
    /// `RefreshTokenInterceptor.isTransientRefreshFailure(_:)` recognises, and `true` for
    /// everything else, including `NetworkError.unauthorized` and
    /// `RefreshTokenError.refreshTokenExpired`.
    func shouldEndSession(after error: Error) -> Bool

    /// Called once when a refresh is rejected (see `shouldEndSession(after:)`).
    ///
    /// Use it to sign the user out, for example with `AuthState.shared.onSessionExpired()`.
    /// Requests made from here through a client that uses the same interceptor fail at once on
    /// a 401, instead of starting another refresh.
    func onRefreshFailure(_ error: Error) async
}

public extension TokenRefreshHandler {
    func refreshTokens() async throws -> TokenPair {
        TokenPair(accessToken: try await refreshToken())
    }

    func shouldEndSession(after error: Error) -> Bool {
        !RefreshTokenInterceptor.isTransientRefreshFailure(error)
    }
}

/// The result of a token refresh.
public struct TokenPair: Sendable, Equatable {
    /// The new access token.
    public let accessToken: String
    /// The new refresh token, if the server rotated it.
    public let refreshToken: String?

    public init(accessToken: String, refreshToken: String? = nil) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
    }
}

// MARK: - Refresh Token Interceptor

/// An interceptor that automatically handles 401 Unauthorized responses
/// by refreshing the access token and retrying the request.
///
/// - One refresh at a time, shared by every client that uses the same token storage; other
///   requests that get a 401 meanwhile wait for it.
/// - A 401 for a token that has already been replaced retries with the new token instead of
///   refreshing again (important for servers that rotate refresh tokens).
/// - A rejected refresh calls `onRefreshFailure` once, and the same tokens aren't sent to the
///   refresh endpoint again. A refresh that fails for a reason that may go away, such as a
///   timeout, keeps the session (see `TokenRefreshHandler.shouldEndSession(after:)`).
/// - Logging out with `AuthState`, or calling `endSession(for:)`, discards a refresh that is
///   still running, so it can't sign the user back in.
/// - Refreshed tokens that can't be saved (for example, while the Keychain is locked) are kept
///   in memory and used until a later save succeeds.
///
/// Usage:
/// ```swift
/// let refreshInterceptor = RefreshTokenInterceptor(
///     tokenStorage: KeychainTokenStorage(),
///     refreshHandler: MyTokenRefreshHandler()
/// )
/// let client = URLSessionNetworkClient(
///     requestInterceptors: [AuthInterceptor(), refreshInterceptor],
///     responseInterceptors: [refreshInterceptor]
/// )
/// ```
/// Put it after `AuthInterceptor` in the request interceptors, so the token it attaches wins.
public final class RefreshTokenInterceptor: RequestInterceptor, ResponseInterceptor, @unchecked Sendable {

    // MARK: - Properties

    private let tokenStorage: TokenStorage
    private let refreshHandler: TokenRefreshHandler
    private let allowedHosts: Set<String>?

    /// Coordinates refreshes so only one runs at a time. Shared by every interceptor that uses
    /// the same token storage, so separate clients (for example, one per DI resolve) still
    /// refresh only once.
    private let coordinator: RefreshCoordinator

    /// Internal header the client puts on the one retry it makes after a refresh.
    /// The client removes it before the request is sent.
    public static let refreshRetryHeader = "X-Token-Refresh-Retry"

    /// Internal header with the session a request was sent in, so a 401 that arrives after the
    /// session ended never starts a refresh. The client removes it before the request is sent.
    static let sessionHeader = "X-Token-Session"

    // MARK: - Initialization

    /// Creates a new RefreshTokenInterceptor.
    ///
    /// After a successful refresh the client retries the failed request once.
    /// - Parameters:
    ///   - tokenStorage: Storage for saving the refreshed token.
    ///   - refreshHandler: Handler that performs the actual token refresh.
    ///   - allowedHosts: If set, the token is only attached to requests for these hosts.
    ///     `nil` (the default) allows any host over HTTPS. See `AuthInterceptor`.
    public init(
        tokenStorage: TokenStorage = TokenStorageContainer.shared,
        refreshHandler: TokenRefreshHandler,
        allowedHosts: Set<String>? = nil
    ) {
        self.tokenStorage = tokenStorage
        self.refreshHandler = refreshHandler
        self.allowedHosts = allowedHosts
        self.coordinator = RefreshCoordinatorRegistry.shared.coordinator(for: tokenStorage)
    }

    /// Creates a new RefreshTokenInterceptor.
    @available(
        *, deprecated,
        message: "maxRetryAttempts never had an effect; the client retries a request once after a refresh. Remove it."
    )
    public convenience init(
        tokenStorage: TokenStorage = TokenStorageContainer.shared,
        refreshHandler: TokenRefreshHandler,
        maxRetryAttempts: Int,
        allowedHosts: Set<String>? = nil
    ) {
        self.init(tokenStorage: tokenStorage, refreshHandler: refreshHandler, allowedHosts: allowedHosts)
    }

    // MARK: - Sessions

    /// Ends the session for `storage`, as part of a logout or before saving a new login's tokens.
    ///
    /// A refresh that is running for that storage is cancelled, and its tokens are discarded
    /// instead of saved, so a logout can't be undone by a refresh that finishes afterwards.
    /// Requests sent before the call that get a 401 later fail with `NetworkError.unauthorized`,
    /// instead of starting a refresh or being retried with another session's token.
    ///
    /// `AuthState` calls this for you. If you clear or replace tokens yourself, call it first.
    /// - Parameter storage: The token storage your `RefreshTokenInterceptor` uses.
    public static func endSession(for storage: TokenStorage) {
        RefreshCoordinatorRegistry.shared.existingCoordinator(for: storage)?.endSession()
    }

    /// Whether a refresh failure may go away on its own, so the session should be kept.
    ///
    /// Transient failures:
    /// - transport errors (`URLError`), except a server asking for credentials;
    /// - `CancellationError`;
    /// - `NetworkError.timeout`, `.noConnection`, `.cancelled`, `.sslError`, `.rateLimited`,
    ///   `.retryExhausted` and `.underlying`;
    /// - `NetworkError.serverError` with a 5xx, 408 or 429 status.
    ///
    /// Everything else means the refresh was rejected, including `NetworkError.unauthorized`,
    /// other 4xx errors, `.decodingError`, `RefreshTokenError.refreshTokenExpired` and errors of
    /// your own types.
    ///
    /// `TokenRefreshHandler.shouldEndSession(after:)` uses it by default. Call it from your own
    /// implementation to classify extra error types and keep these rules for the rest.
    public static func isTransientRefreshFailure(_ error: Error) -> Bool {
        switch error {
        case is CancellationError:
            return true
        case let urlError as URLError:
            return urlError.code != .userAuthenticationRequired && urlError.code != .userCancelledAuthentication
        case let networkError as NetworkError:
            return isTransient(networkError)
        default:
            return false
        }
    }

    private static func isTransient(_ error: NetworkError) -> Bool {
        switch error {
        case .timeout, .noConnection, .cancelled, .sslError, .rateLimited, .retryExhausted, .underlying:
            return true
        case .serverError(let statusCode, _, _):
            return statusCode >= 500 || statusCode == 408 || statusCode == 429
        case .unauthorized, .notFound, .invalidURL, .noData, .decodingError, .unknown:
            return false
        }
    }

    // MARK: - RequestInterceptor

    public func intercept(_ request: URLRequest) async throws -> URLRequest {
        var modifiedRequest = request
        modifiedRequest.setValue(String(coordinator.session), forHTTPHeaderField: Self.sessionHeader)

        // The current token, in case it was just refreshed.
        if AuthInterceptor.mayAttachToken(to: request, allowedHosts: allowedHosts),
           let token = coordinator.accessToken(in: tokenStorage) {
            modifiedRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        return modifiedRequest
    }

    // MARK: - ResponseInterceptor

    /// Handles a 401 without knowing which token the request carried, so it always
    /// refreshes (unless a refresh is already running). `URLSessionNetworkClient` calls
    /// `intercept(_:data:for:)` instead.
    public func intercept(_ response: HTTPURLResponse, data: Data) async throws -> Data {
        try await handle(response, data: data, sentToken: .unknown, session: nil)
    }

    /// Handles a 401 knowing which token the request carried. If the stored token has
    /// changed since the request was sent, another request already refreshed it, so this
    /// one is retried with the new token without refreshing again.
    public func intercept(_ response: HTTPURLResponse, data: Data, for request: URLRequest) async throws -> Data {
        // A 401 from an endpoint that doesn't use the access token (login, signup, refresh)
        // means the credentials were wrong; refreshing the token can't fix that.
        if response.statusCode == 401, AuthInterceptor.skipsAuthentication(request) {
            return data
        }
        // The request was already retried with a freshly refreshed token and still got 401.
        // Another refresh can't help, so report it instead of refreshing again.
        if response.statusCode == 401, request.value(forHTTPHeaderField: Self.refreshRetryHeader) == "true" {
            return data
        }
        return try await handle(
            response,
            data: data,
            sentToken: Self.sentToken(in: request),
            session: request.value(forHTTPHeaderField: Self.sessionHeader).flatMap(UInt64.init)
        )
    }

    // MARK: - Private Helpers

    private func handle(_ response: HTTPURLResponse, data: Data, sentToken: SentToken, session: UInt64?) async throws -> Data {
        // Only handle 401 Unauthorized
        guard response.statusCode == 401 else {
            return data
        }

        // A 401 on a request made *by* the refresh handler (for example, the refresh endpoint
        // rejecting an expired refresh token) must not wait for the refresh it is part of:
        // that refresh would be waiting for this request, so neither would ever finish.
        if RefreshContext.isRefreshing {
            throw NetworkError.unauthorized
        }

        let resolution = await coordinator.resolveUnauthorized(
            sentToken: sentToken,
            session: session,
            storage: tokenStorage,
            handler: refreshHandler
        )
        switch resolution {
        case .retry:
            // Signal the client to retry; the request interceptor adds the current token.
            throw RefreshTokenError.tokenRefreshed
        case .noSession:
            // There's no session to refresh, so the 401 stands.
            return data
        case .sessionExpired:
            throw NetworkError.unauthorized
        case .failed(let error):
            throw error
        }
    }

    /// The bearer token a request was sent with.
    private static func sentToken(in request: URLRequest) -> SentToken {
        guard let value = request.value(forHTTPHeaderField: "Authorization") else {
            return .known(nil)
        }
        let prefix = "bearer "
        guard value.count > prefix.count, value.lowercased().hasPrefix(prefix) else {
            return .unknown
        }
        return .known(String(value.dropFirst(prefix.count)))
    }
}

// MARK: - Refresh Token Error

/// Internal errors used by the refresh token mechanism.
public enum RefreshTokenError: Error {
    /// Token was successfully refreshed - request should be retried.
    case tokenRefreshed
    /// The refresh token has expired or was revoked, so the user needs to sign in again.
    /// Throw it from a `TokenRefreshHandler` to end the session.
    case refreshTokenExpired
    /// Too many refresh attempts.
    ///
    /// Never thrown: the client retries a request once after a refresh and then reports
    /// `NetworkError.unauthorized`. It will be removed in 3.0 (#50).
    @available(*, deprecated, message: "Never thrown; it will be removed in 3.0.")
    case maxRetriesExceeded
}

// MARK: - Extended Token Storage

/// Extended token storage protocol that supports refresh tokens.
public protocol ExtendedTokenStorage: TokenStorage {
    /// The current refresh token, if any.
    var refreshToken: String? { get }

    /// Saves both access and refresh tokens.
    @discardableResult
    func save(accessToken: String, refreshToken: String) -> Bool

    /// Clears all tokens.
    func clearAll()
}

// MARK: - Keychain Extended Token Storage

/// Extended keychain storage that stores both access and refresh tokens.
public final class KeychainExtendedTokenStorage: ExtendedTokenStorage, @unchecked Sendable {

    private let accessTokenStorage: KeychainTokenStorage
    private let refreshTokenStorage: KeychainTokenStorage

    public init(
        service: String = Bundle.main.bundleIdentifier ?? "com.app.auth",
        accessTokenAccount: String = "access_token",
        refreshTokenAccount: String = "refresh_token"
    ) {
        self.accessTokenStorage = KeychainTokenStorage(service: service, account: accessTokenAccount)
        self.refreshTokenStorage = KeychainTokenStorage(service: service, account: refreshTokenAccount)
    }

    public var currentToken: String? {
        accessTokenStorage.currentToken
    }

    public var refreshToken: String? {
        refreshTokenStorage.currentToken
    }

    @discardableResult
    public func save(_ token: String) -> Bool {
        accessTokenStorage.save(token)
    }

    @discardableResult
    public func save(accessToken: String, refreshToken: String) -> Bool {
        let accessSaved = accessTokenStorage.save(accessToken)
        let refreshSaved = refreshTokenStorage.save(refreshToken)
        return accessSaved && refreshSaved
    }

    /// Clears the access token only, as `TokenStorage.clear()` requires.
    /// Use `clearAll()` to end a session.
    public func clear() {
        accessTokenStorage.clear()
    }

    public func clearAll() {
        accessTokenStorage.clear()
        refreshTokenStorage.clear()
    }
}
