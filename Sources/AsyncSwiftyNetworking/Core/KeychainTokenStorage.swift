#if canImport(Security)
import Foundation
import Security

// MARK: - Keychain Token Storage

/// A secure implementation of `TokenStorage` using the iOS Keychain.
/// Thread-safe. Recommended for production use with sensitive tokens.
///
/// - Saving updates the existing item in place, so readers never see the token missing.
/// - The token is read from the Keychain once and then kept in memory, so requests don't wait for
///   the Keychain. Instances for the same service and account share it. Call `reload()` if another
///   process, such as an app extension, may have changed the item.
/// - With an `accessGroup`, the item is shared with other processes on purpose, so every read goes
///   to the Keychain.
/// - When the Keychain is temporarily unavailable (for example, a locked device, or a
///   background launch before the first unlock), `currentToken` returns the last token that was
///   read or saved, instead of `nil`, which would look like a logout.
///   `lastFailureStatus` reports the underlying `OSStatus`.
/// - Note: Only available on Apple platforms (iOS, macOS, tvOS, watchOS, visionOS).
public final class KeychainTokenStorage: TokenStorage, CachingTokenStorage, @unchecked Sendable {

    /// The Keychain item. Tests replace its functions to simulate failures.
    let item: KeychainItem
    private let accessGroup: String?
    private let cache: TokenCache

    /// Creates a new KeychainTokenStorage instance.
    /// - Parameters:
    ///   - service: The service name for the keychain item. Defaults to bundle identifier.
    ///   - account: The account name for the keychain item. Defaults to "auth_token".
    ///   - accessGroup: Optional access group for keychain sharing between apps.
    ///   - accessible: When the item can be read. Defaults to after the first unlock, this
    ///     device only.
    public init(
        service: String = Bundle.main.bundleIdentifier ?? "com.app.auth",
        account: String = "auth_token",
        accessGroup: String? = nil,
        accessible: CFString = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    ) {
        self.item = KeychainItem(service: service, account: account, accessGroup: accessGroup, accessible: accessible)
        self.accessGroup = accessGroup
        self.cache = TokenCacheRegistry.shared.cache(service: service, account: account)
    }

    var tokenItem: TokenItem {
        TokenItem(cache: cache, accessGroup: accessGroup)
    }

    /// The `OSStatus` of this instance's most recent Keychain call if it failed, or `nil` if it
    /// succeeded. `errSecInteractionNotAllowed` means the Keychain was locked.
    public var lastFailureStatus: OSStatus? {
        item.lastFailureStatus
    }

    public var currentToken: String? {
        cache.tokens(in: accessGroup) {
            switch item.read() {
            case .found(let data):
                return .loaded(StoredTokens(accessToken: String(data: data, encoding: .utf8)))
            case .missing:
                return .loaded(StoredTokens())
            case .unavailable:
                return .unavailable
            }
        }.accessToken
    }

    @discardableResult
    public func save(_ token: String) -> Bool {
        cache.update(in: accessGroup) {
            item.write(Data(token.utf8)) ? StoredTokens(accessToken: token) : nil
        }
    }

    public func clear() {
        _ = cache.update(in: accessGroup) {
            item.delete()
            // Forget the token even if the delete failed, so a cleared session doesn't reappear.
            return StoredTokens()
        }
    }

    /// Makes the next read of `currentToken` go to the Keychain.
    ///
    /// Call it when another process may have changed the item, for example when the app becomes
    /// active after its extension signed the user out. You don't need it before a token refresh:
    /// `RefreshTokenInterceptor` reads the Keychain again before it refreshes.
    public func reload() {
        cache.invalidate()
    }
}
#endif
