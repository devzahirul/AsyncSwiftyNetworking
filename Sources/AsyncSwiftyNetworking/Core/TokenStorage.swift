import Foundation

// MARK: - Token Storage Protocol

/// Protocol for abstracting token storage.
/// Allows swapping implementations (UserDefaults, Keychain, InMemory for tests).
/// Must be `Sendable` for safe concurrent access.
public protocol TokenStorage: AnyObject, Sendable {
    /// The current auth token, if any.
    var currentToken: String? { get }

    /// Saves a token.
    /// - Parameter token: The token to save.
    /// - Returns: Whether the save was successful.
    @discardableResult
    func save(_ token: String) -> Bool

    /// Clears the stored token.
    func clear()
}

// MARK: - New Sessions

extension TokenStorage {
    /// Saves the tokens of a new login. Never leaves the previous user's refresh token next to the
    /// new access token: a refresh would then continue as the previous user.
    func startSession(with tokens: TokenPair) -> Bool {
        guard let extended = self as? ExtendedTokenStorage else {
            return save(tokens.accessToken)
        }
        if let refreshToken = tokens.refreshToken {
            return extended.save(accessToken: tokens.accessToken, refreshToken: refreshToken)
        }
        // If this access token is already stored, the app saved the pair itself before announcing
        // the login, so the refresh token belongs to it.
        if extended.currentToken != tokens.accessToken {
            extended.clearAll()
        }
        return extended.save(tokens.accessToken)
    }

    /// Clears every token, including a refresh token.
    func endSession() {
        if let extended = self as? ExtendedTokenStorage {
            extended.clearAll()
        } else {
            clear()
        }
    }
}

// MARK: - Token Storage Container

/// A container that provides access to the current token storage.
/// Use this as a service locator for the active storage implementation.
/// - Important: For production apps, prefer dependency injection over this container.
public final class TokenStorageContainer: @unchecked Sendable {
    private static let lock = NSLock()
    private static var _shared: TokenStorage = KeychainTokenStorage()

    public static var shared: TokenStorage {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _shared
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _shared = newValue
        }
    }
}
