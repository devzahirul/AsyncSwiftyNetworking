import Foundation

// MARK: - Refresh Coordinator Registry

/// Hands out one `RefreshCoordinator` per token storage instance.
/// Entries hold the storage weakly and are dropped once it is deallocated.
final class RefreshCoordinatorRegistry: @unchecked Sendable {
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

    /// The coordinator for `storage`, if an interceptor has created one.
    func existingCoordinator(for storage: TokenStorage) -> RefreshCoordinator? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[ObjectIdentifier(storage)], entry.storage === storage else {
            return nil
        }
        return entry.coordinator
    }
}
