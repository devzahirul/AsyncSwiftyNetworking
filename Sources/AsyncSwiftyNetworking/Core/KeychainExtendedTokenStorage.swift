import Foundation

// MARK: - Keychain Extended Token Storage

/// Extended keychain storage that stores both access and refresh tokens.
///
/// - Both tokens are in one Keychain item, so saving replaces both or neither (#62).
/// - Tokens saved by version 2.1 and earlier, which used an item for each, are moved to the new
///   item the first time they're read. Read them through this class only: afterwards the old
///   items are gone.
/// - Like `KeychainTokenStorage`, it reads the Keychain once and then keeps the tokens in memory.
///   Call `reload()` if another process may have changed them.
public final class KeychainExtendedTokenStorage: ExtendedTokenStorage, CachingTokenStorage, @unchecked Sendable {

    private let pairItem: any SecureItem
    private let legacyAccessItem: any SecureItem
    private let legacyRefreshItem: any SecureItem
    private let cache: TokenCache
    /// The caches of `KeychainTokenStorage` instances that read the old items directly.
    private let legacyCaches: [TokenCache]

    public convenience init(
        service: String = Bundle.main.bundleIdentifier ?? "com.app.auth",
        accessTokenAccount: String = "access_token",
        refreshTokenAccount: String = "refresh_token"
    ) {
        let pairAccount = Self.pairAccount(access: accessTokenAccount, refresh: refreshTokenAccount)
        self.init(
            pairItem: KeychainItem(service: service, account: pairAccount),
            legacyAccessItem: KeychainItem(service: service, account: accessTokenAccount),
            legacyRefreshItem: KeychainItem(service: service, account: refreshTokenAccount),
            cache: TokenCacheRegistry.shared.cache(service: service, account: pairAccount),
            legacyCaches: [accessTokenAccount, refreshTokenAccount].map {
                TokenCacheRegistry.shared.cache(service: service, account: $0)
            }
        )
    }

    init(
        pairItem: any SecureItem,
        legacyAccessItem: any SecureItem,
        legacyRefreshItem: any SecureItem,
        cache: TokenCache = TokenCache(),
        legacyCaches: [TokenCache] = []
    ) {
        self.pairItem = pairItem
        self.legacyAccessItem = legacyAccessItem
        self.legacyRefreshItem = legacyRefreshItem
        self.cache = cache
        self.legacyCaches = legacyCaches
    }

    /// The account of the item with both tokens. The length keeps different pairs of names apart.
    static func pairAccount(access: String, refresh: String) -> String {
        "token_pair.\(access.utf8.count).\(access).\(refresh)"
    }

    var tokenItem: TokenItem {
        TokenItem(cache: cache, accessGroup: nil)
    }

    public var currentToken: String? {
        cache.tokens(in: nil, load: load).accessToken
    }

    public var refreshToken: String? {
        cache.tokens(in: nil, load: load).refreshToken
    }

    /// Saves the access token and keeps the refresh token. Fails if the Keychain can't be read,
    /// because the refresh token would be lost.
    @discardableResult
    public func save(_ token: String) -> Bool {
        cache.update(in: nil) {
            guard case .loaded(let stored) = load() else { return nil }
            return replace(with: StoredTokens(accessToken: token, refreshToken: stored.refreshToken))
        }
    }

    /// Saves both tokens. If it fails, the previous pair is unchanged.
    @discardableResult
    public func save(accessToken: String, refreshToken: String) -> Bool {
        cache.update(in: nil) {
            replace(with: StoredTokens(accessToken: accessToken, refreshToken: refreshToken))
        }
    }

    /// Clears the access token only, as `TokenStorage.clear()` requires.
    /// Use `clearAll()` to end a session.
    ///
    /// If the Keychain won't let the refresh token be kept without it, both are cleared.
    public func clear() {
        _ = cache.update(in: nil) {
            if case .loaded(var tokens) = load() {
                tokens.accessToken = nil
                if !tokens.isEmpty, let kept = replace(with: tokens) {
                    return kept
                }
            }
            return deleteEverything()
        }
    }

    public func clearAll() {
        _ = cache.update(in: nil, deleteEverything)
    }

    /// Makes the next read go to the Keychain. See `KeychainTokenStorage.reload()`.
    public func reload() {
        cache.invalidate()
    }

    // MARK: - Private Helpers (called by `cache`, one at a time)

    private func load() -> TokenCache.Load {
        switch pairItem.read() {
        case .found(let data):
            // Unreadable data counts as signed out, and the next save replaces it.
            return .loaded((try? JSONDecoder().decode(StoredTokens.self, from: data)) ?? StoredTokens())
        case .unavailable:
            return .unavailable
        case .missing:
            return migrate()
        }
    }

    /// Moves tokens saved by version 2.1 and earlier to the new item.
    private func migrate() -> TokenCache.Load {
        let access = legacyAccessItem.read()
        let refresh = legacyRefreshItem.read()
        guard access != .unavailable, refresh != .unavailable else { return .unavailable }

        let tokens = StoredTokens(accessToken: Self.text(access), refreshToken: Self.text(refresh))
        if !tokens.isEmpty {
            // If this fails, the old items are still there for the next launch.
            _ = replace(with: tokens)
        }
        return .loaded(tokens)
    }

    /// Writes the new item, then removes the old ones. Returns `nil` if nothing changed.
    private func replace(with tokens: StoredTokens) -> StoredTokens? {
        guard let data = try? JSONEncoder().encode(tokens), pairItem.write(data) else { return nil }
        deleteLegacyItems()
        return tokens
    }

    private func deleteEverything() -> StoredTokens {
        // The old items first: once the new one is gone, they would be migrated again.
        deleteLegacyItems()
        pairItem.delete()
        return StoredTokens()
    }

    private func deleteLegacyItems() {
        legacyAccessItem.delete()
        legacyRefreshItem.delete()
        legacyCaches.forEach { $0.invalidate() }
    }

    private static func text(_ read: SecureItemRead) -> String? {
        guard case .found(let data) = read else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
