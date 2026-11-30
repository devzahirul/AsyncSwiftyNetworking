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

    /// Called when token refresh fails permanently.
    /// Use this to trigger logout or re-authentication flow.
    func onRefreshFailure(_ error: Error) async
}

public extension TokenRefreshHandler {
    func refreshTokens() async throws -> TokenPair {
        TokenPair(accessToken: try await refreshToken())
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
/// Features:
/// - Automatic token refresh on 401 responses
/// - Thread-safe: Only one refresh at a time (other requests wait)
/// - A 401 for a token that has already been replaced retries with the new token
///   instead of refreshing again (important for servers that rotate refresh tokens)
/// - Proper error handling and logout callback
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

    // MARK: - RequestInterceptor

    public func intercept(_ request: URLRequest) async throws -> URLRequest {
        // Add fresh token to request (in case it was just refreshed)
        var modifiedRequest = request

        if AuthInterceptor.mayAttachToken(to: request, allowedHosts: allowedHosts), let token = tokenStorage.currentToken {
            modifiedRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        return modifiedRequest
    }

    // MARK: - ResponseInterceptor

    /// Handles a 401 without knowing which token the request carried, so it always
    /// refreshes (unless a refresh is already running). `URLSessionNetworkClient` calls
    /// `intercept(_:data:for:)` instead.
    public func intercept(_ response: HTTPURLResponse, data: Data) async throws -> Data {
        try await handle(response, data: data, sentToken: .unknown)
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
        return try await handle(response, data: data, sentToken: Self.sentToken(in: request))
    }

    // MARK: - Private Helpers

    private func handle(_ response: HTTPURLResponse, data: Data, sentToken: SentToken) async throws -> Data {
        // Only handle 401 Unauthorized
        guard response.statusCode == 401 else {
            return data
        }

        // The request carried no token and none is stored: there is nothing to refresh.
        if case .known(nil) = sentToken, tokenStorage.currentToken == nil {
            return data
        }

        // A 401 on a request made *by* the refresh handler (for example, the refresh endpoint
        // rejecting an expired refresh token) must not wait for the refresh it is part of:
        // that refresh would be waiting for this request, so neither would ever finish.
        if RefreshContext.isRefreshing {
            throw NetworkError.unauthorized
        }

        let handler = refreshHandler
        do {
            _ = try await coordinator.validToken(replacing: sentToken, storage: tokenStorage) {
                try await handler.refreshTokens()
            }
        } catch {
            // Refresh failed - notify handler and throw unauthorized
            await refreshHandler.onRefreshFailure(error)
            throw NetworkError.unauthorized
        }

        // Signal the client to retry; the request interceptor adds the new token.
        throw RefreshTokenError.tokenRefreshed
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

// MARK: - Sent Token

/// Which access token a failed request carried.
private enum SentToken: Sendable {
    /// The request isn't available, or it used a non-bearer `Authorization` header.
    case unknown
    /// The request carried this bearer token, or no token (`nil`).
    case known(String?)
}

// MARK: - Refresh Context

/// Marks work done inside a token refresh. Task-local values are inherited by the requests
/// the refresh handler makes, which lets the interceptor recognise them.
private enum RefreshContext {
    @TaskLocal static var isRefreshing = false
}

// MARK: - Refresh Coordinator Registry

/// Hands out one `RefreshCoordinator` per token storage instance.
/// Entries hold the storage weakly and are dropped once it is deallocated.
private final class RefreshCoordinatorRegistry: @unchecked Sendable {
    static let shared = RefreshCoordinatorRegistry()

    private final class Entry {
        weak var storage: AnyObject?
        let coordinator: RefreshCoordinator
        init(storage: AnyObject, coordinator: RefreshCoordinator) {
            self.storage = storage
            self.coordinator = coordinator
        }
    }

    private let lock = NSLock()
    private var entries: [ObjectIdentifier: Entry] = [:]

    func coordinator(for storage: TokenStorage) -> RefreshCoordinator {
        lock.lock()
        defer { lock.unlock() }
        entries = entries.filter { $0.value.storage != nil }
        let key = ObjectIdentifier(storage)
        if let entry = entries[key], entry.storage === storage {
            return entry.coordinator
        }
        let coordinator = RefreshCoordinator()
        entries[key] = Entry(storage: storage, coordinator: coordinator)
        return coordinator
    }
}

// MARK: - Refresh Coordinator

/// Actor that coordinates token refresh operations.
/// Ensures only one refresh happens at a time; other requests wait for it.
private actor RefreshCoordinator {

    private var refreshTask: Task<String, Error>?

    /// Returns a token to retry with after a request failed with 401.
    ///
    /// - If a refresh is already running, waits for it.
    /// - If the stored token is different from the one the request was sent with, the token
    ///   has already been refreshed: returns it without refreshing again.
    /// - Otherwise runs `refresh`, saves the new token, and returns it.
    ///
    /// The new token is saved before the refresh task finishes, so any 401 handled after
    /// that point sees the new token and doesn't start another refresh.
    func validToken(
        replacing sentToken: SentToken,
        storage: TokenStorage,
        refresh: @escaping @Sendable () async throws -> TokenPair
    ) async throws -> String {
        if let existingTask = refreshTask {
            return try await existingTask.value
        }

        if case .known(let sent) = sentToken,
           let current = storage.currentToken,
           current != sent {
            return current
        }

        let task = Task<String, Error> {
            // Requests the handler makes inherit this value, so a 401 on them fails fast.
            let tokens = try await RefreshContext.$isRefreshing.withValue(true) {
                try await refresh()
            }
            if let refreshToken = tokens.refreshToken, let extendedStorage = storage as? ExtendedTokenStorage {
                // The server rotated the refresh token: the old one may already be invalid.
                extendedStorage.save(accessToken: tokens.accessToken, refreshToken: refreshToken)
            } else {
                storage.save(tokens.accessToken)
            }
            return tokens.accessToken
        }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }
}

// MARK: - Refresh Token Error

/// Internal errors used by the refresh token mechanism.
public enum RefreshTokenError: Error {
    /// Token was successfully refreshed - request should be retried.
    case tokenRefreshed
    /// Refresh token has expired - user needs to re-authenticate.
    case refreshTokenExpired
    /// Too many refresh attempts.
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
