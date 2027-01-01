import Foundation

// MARK: - Stored Tokens

/// The tokens a Keychain item holds. `KeychainTokenStorage` uses only `accessToken`.
struct StoredTokens: Codable, Equatable, Sendable {
    var accessToken: String?
    var refreshToken: String?

    var isEmpty: Bool { accessToken == nil && refreshToken == nil }
}

// MARK: - Secure Item

/// The result of reading a secure item.
enum SecureItemRead: Equatable, Sendable {
    case found(Data)
    case missing
    /// The item may exist but can't be read right now, for example while the device is locked.
    case unavailable
}

/// One item in secure storage. `KeychainItem` is the real one; tests use one in memory.
protocol SecureItem: Sendable {
    func read() -> SecureItemRead
    /// Replaces the whole value, or leaves the old one unchanged and returns `false`.
    func write(_ data: Data) -> Bool
    func delete()
}

// MARK: - Caching Token Storage

/// The Keychain item a storage uses. Storages with the same cache and access group use one item.
struct TokenItem {
    let cache: TokenCache
    let accessGroup: String?
}

/// A storage that remembers what it read, and can be told to read again.
protocol CachingTokenStorage: TokenStorage {
    /// The item the tokens are in, which other storage objects may use too.
    var tokenItem: TokenItem { get }

    /// Forgets the cached tokens, so the next read goes to the underlying storage.
    func reload()
}

// MARK: - Token Cache

/// Remembers the tokens of one Keychain item, so reading them isn't a round trip to `securityd`
/// on every request (#61). Every storage instance in the process that uses the item shares one
/// cache, so a save through one is seen by the others.
///
/// Other processes can change an item too, so:
/// - `invalidate()` makes the next read go to the Keychain. `RefreshCoordinator` calls it before
///   it refreshes, so a stale token costs one 401, never a refresh with a stale refresh token.
/// - Items with an explicit access group, which are shared on purpose, are always read again.
///
/// `ioLock` keeps Keychain calls for the item in order and is held during them. `stateLock`
/// guards `entries` and is only held for a moment, so cached reads never wait for the Keychain.
/// Take `ioLock` first.
final class TokenCache: @unchecked Sendable {

    enum Load {
        case loaded(StoredTokens)
        case unavailable
    }

    private struct Entry {
        /// The last tokens read or saved. Used while the Keychain is unavailable.
        let tokens: StoredTokens
        /// Whether `tokens` can be returned without asking the Keychain.
        let isCurrent: Bool
    }

    private let ioLock = NSLock()
    private let stateLock = NSLock()
    /// By access group: the same service and account in another group is a different item.
    private var entries: [String?: Entry] = [:]

    /// The tokens for the item in `group`, from memory if they're cached.
    func tokens(in group: String?, load: () -> Load) -> StoredTokens {
        if let cached = currentTokens(in: group) {
            return cached
        }
        return ioLock.withLock {
            // Another thread may have read the item while this one waited.
            currentTokens(in: group) ?? read(group, load)
        }
    }

    /// Call with `ioLock` held.
    private func read(_ group: String?, _ load: () -> Load) -> StoredTokens {
        switch load() {
        case .loaded(let tokens):
            set(tokens, in: group)
            return tokens
        case .unavailable:
            // Don't report a logout, and don't cache: the next read tries again.
            return stateLock.withLock { entries[group]?.tokens ?? StoredTokens() }
        }
    }

    /// Changes the item. `change` returns the tokens it now holds, or `nil` if it's unchanged.
    /// - Returns: Whether the item changed.
    func update(in group: String?, _ change: () -> StoredTokens?) -> Bool {
        ioLock.withLock {
            guard let tokens = change() else { return false }
            // A query without an access group can match an item that has one.
            stateLock.withLock { forgetCurrent() }
            set(tokens, in: group)
            return true
        }
    }

    /// Makes the next read go to the Keychain. Waits for a read in progress, whose result may
    /// already be out of date.
    func invalidate() {
        ioLock.withLock {
            stateLock.withLock { forgetCurrent() }
        }
    }

    /// Call with `stateLock` held.
    private func forgetCurrent() {
        entries = entries.mapValues { Entry(tokens: $0.tokens, isCurrent: false) }
    }

    private func currentTokens(in group: String?) -> StoredTokens? {
        stateLock.withLock {
            guard let entry = entries[group], entry.isCurrent else { return nil }
            return entry.tokens
        }
    }

    private func set(_ tokens: StoredTokens, in group: String?) {
        stateLock.withLock {
            entries[group] = Entry(tokens: tokens, isCurrent: group == nil)
        }
    }
}

// MARK: - Shared Caches

/// Hands out one `TokenCache` per Keychain service and account, for as long as a storage uses it.
/// `lock` guards `caches`.
final class TokenCacheRegistry: @unchecked Sendable {
    static let shared = TokenCacheRegistry()

    private struct Key: Hashable {
        let service: String
        let account: String
    }

    private struct WeakCache {
        weak var cache: TokenCache?
    }

    private let lock = NSLock()
    private var caches: [Key: WeakCache] = [:]

    func cache(service: String, account: String) -> TokenCache {
        lock.withLock {
            let key = Key(service: service, account: account)
            if let cache = caches[key]?.cache {
                return cache
            }
            caches = caches.filter { $0.value.cache != nil }
            let cache = TokenCache()
            caches[key] = WeakCache(cache: cache)
            return cache
        }
    }
}
