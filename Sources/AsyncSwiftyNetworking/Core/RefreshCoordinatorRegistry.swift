import Foundation

// MARK: - Refresh Coordinator Registry

/// Hands out one `RefreshCoordinator` per place tokens are stored: a Keychain item, however many
/// storage objects use it (#125), or else a storage object.
/// Entries hold that place weakly and are dropped once nothing uses it. `lock` guards `entries`.
final class RefreshCoordinatorRegistry: @unchecked Sendable {
    static let shared = RefreshCoordinatorRegistry()

    private struct Key: Hashable {
        let owner: ObjectIdentifier
        let accessGroup: String?
    }

    /// Where a storage keeps its tokens.
    private struct Location {
        /// The cache that every storage object for a Keychain item shares, or the storage itself.
        let owner: AnyObject
        let key: Key

        init(of storage: TokenStorage) {
            let item = (storage as? CachingTokenStorage)?.tokenItem
            owner = item?.cache ?? storage
            key = Key(owner: ObjectIdentifier(owner), accessGroup: item?.accessGroup)
        }
    }

    private final class Entry {
        weak var owner: AnyObject?
        let coordinator: RefreshCoordinator
        init(owner: AnyObject, coordinator: RefreshCoordinator) {
            self.owner = owner
            self.coordinator = coordinator
        }
    }

    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]

    func coordinator(for storage: TokenStorage) -> RefreshCoordinator {
        let location = Location(of: storage)
        lock.lock()
        defer { lock.unlock() }
        entries = entries.filter { $0.value.owner != nil }
        if let entry = entries[location.key] {
            return entry.coordinator
        }
        let coordinator = RefreshCoordinator()
        entries[location.key] = Entry(owner: location.owner, coordinator: coordinator)
        return coordinator
    }

    /// The coordinator for `storage`, if an interceptor has created one.
    func existingCoordinator(for storage: TokenStorage) -> RefreshCoordinator? {
        let location = Location(of: storage)
        lock.lock()
        defer { lock.unlock() }
        // A new object can have the address of one that is gone.
        guard let entry = entries[location.key], entry.owner === location.owner else {
            return nil
        }
        return entry.coordinator
    }
}
