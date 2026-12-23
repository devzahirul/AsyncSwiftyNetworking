import SwiftUI
import Combine

/// Central Auth State - publishes auth changes
/// LoginViewModel → saves token → AuthState notifies → Views update
@MainActor
public final class AuthState: ObservableObject {

    public static let shared = AuthState()

    // MARK: - Published State

    @Published public private(set) var isLoggedIn = false
    @Published public private(set) var currentUser: (any Sendable)?

    // MARK: - Internal Publisher

    private let authSubject = PassthroughSubject<AuthEvent, Never>()

    /// Publisher for auth events
    public var authEvents: AnyPublisher<AuthEvent, Never> {
        authSubject.eraseToAnyPublisher()
    }

    // MARK: - Token Storage

    private var tokenStorage: TokenStorage? {
        DI.shared.tryResolve(TokenStorage.self)
    }

    private init() {
        // Check if already logged in
        checkAuthStatus()
    }

    // MARK: - Public Methods

    /// Called when login succeeds, for servers that only issue an access token. If yours also
    /// issues a refresh token, use `onLoginSuccess(tokens:user:)`.
    ///
    /// Check `isLoggedIn` after calling this to tell the user that signing in failed.
    public func onLoginSuccess<User: Sendable>(token: String, user: User? = nil) {
        onLoginSuccess(tokens: TokenPair(accessToken: token), user: user)
    }

    /// Called when login succeeds - saves the tokens and updates the auth state.
    ///
    /// The refresh token is saved if the registered `TokenStorage` is an `ExtendedTokenStorage`,
    /// such as `KeychainExtendedTokenStorage`. A refresh token from the previous session is
    /// never kept.
    ///
    /// If the storage can't save the tokens, nobody is signed in: `isLoggedIn` is `false`, and the
    /// previous session, if there was one, ends with a `.loggedOut` event.
    /// - Returns: Whether the user is signed in.
    @discardableResult
    public func onLoginSuccess(tokens: TokenPair, user: (any Sendable)? = nil) -> Bool {
        if let storage = tokenStorage {
            // A new login starts a new session: a token refresh still running for the previous
            // one must not overwrite this token.
            RefreshTokenInterceptor.endSession(for: storage)
            guard storage.startSession(with: tokens) else {
                // Don't leave the previous user's token behind: requests would still be sent as
                // them, and `checkAuthStatus()` would sign them back in.
                let endsSession = isLoggedIn
                clearSession()
                if endsSession {
                    authSubject.send(.loggedOut)
                }
                return false
            }
        }
        isLoggedIn = true
        currentUser = user
        authSubject.send(.loggedIn)
        return true
    }

    /// Called when logout - clears auth state
    public func logout() {
        endSession(with: .loggedOut)
    }

    /// Called when session expires (401)
    public func onSessionExpired() {
        endSession(with: .sessionExpired)
    }

    /// Ends the session the same way whatever the reason, and announces it.
    private func endSession(with event: AuthEvent) {
        clearSession()
        authSubject.send(event)
    }

    /// Leaves nothing from this user for the next one: tokens (including a refresh token),
    /// cached view models and the user.
    private func clearSession() {
        if let storage = tokenStorage {
            // Stop any token refresh first, so it can't save new tokens after they're cleared.
            RefreshTokenInterceptor.endSession(for: storage)
            storage.endSession()
        }
        isLoggedIn = false
        currentUser = nil
        DI.shared.clearViewModels()
    }

    /// Check current auth status. Reads the Keychain again rather than using cached tokens, so it
    /// notices a change made by another process, such as an app extension.
    public func checkAuthStatus() {
        let storage = tokenStorage
        (storage as? CachingTokenStorage)?.reload()
        isLoggedIn = storage?.currentToken != nil
    }

    // MARK: - Reset for Testing

    public func reset() {
        isLoggedIn = false
        currentUser = nil
    }
}

// MARK: - Auth Events

public enum AuthEvent: Sendable {
    case loggedIn
    case loggedOut
    case sessionExpired
}

// MARK: - AuthViewModel Protocol

/// Protocol for ViewModels that need auth state
@MainActor
public protocol AuthAwareViewModel: ObservableObject {
    var authState: AuthState { get }
    var isLoggedIn: Bool { get }
}

public extension AuthAwareViewModel {
    var authState: AuthState { AuthState.shared }
    var isLoggedIn: Bool { authState.isLoggedIn }
}

// MARK: - Updated Login ViewModel

/// Example: LoginViewModel that integrates with AuthState
@MainActor
open class AuthLoginViewModel<Request: Encodable, Response: HTTPResponseDecodable>: GenericMutationViewModel<Request, Response> {

    /// Override to extract the access token, if the server issues no refresh token.
    open func extractToken(from response: Response) -> String? {
        return nil
    }

    /// Override to extract the access and refresh tokens. By default, returns the access token
    /// from `extractToken(from:)`.
    open func extractTokens(from response: Response) -> TokenPair? {
        extractToken(from: response).map { TokenPair(accessToken: $0) }
    }

    /// Override to extract user from response
    open func extractUser(from response: Response) -> (any Sendable)? {
        return nil
    }

    /// Signs in with the extracted tokens. If they can't be saved, the mutation fails.
    open override func onSuccess(_ response: Response) async {
        if let tokens = extractTokens(from: response),
           !AuthState.shared.onLoginSuccess(tokens: tokens, user: extractUser(from: response)) {
            failLogin()
        }
    }
}
