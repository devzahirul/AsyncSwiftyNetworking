import Foundation
@testable import AsyncSwiftyNetworking

/// A secure item in memory that counts reads and can refuse reads and writes, like a locked
/// Keychain. Change it directly to act as another process.
final class MemorySecureItem: SecureItem, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    private var reads = 0
    private var locked = false
    private var refusesWrites = false

    init(_ text: String? = nil) {
        data = text.map { Data($0.utf8) }
    }

    var readCount: Int { lock.withLock { reads } }
    var text: String? { lock.withLock { data.flatMap { String(data: $0, encoding: .utf8) } } }

    var isUnavailable: Bool {
        get { lock.withLock { locked } }
        set { lock.withLock { locked = newValue } }
    }

    var failWrites: Bool {
        get { lock.withLock { refusesWrites } }
        set { lock.withLock { refusesWrites = newValue } }
    }

    func read() -> SecureItemRead {
        lock.withLock {
            reads += 1
            if locked { return .unavailable }
            return data.map { .found($0) } ?? .missing
        }
    }

    func write(_ data: Data) -> Bool {
        lock.withLock {
            guard !refusesWrites else { return false }
            self.data = data
            return true
        }
    }

    func delete() {
        lock.withLock { data = nil }
    }
}

extension KeychainExtendedTokenStorage {
    /// A storage whose items are in memory.
    convenience init(
        item: MemorySecureItem,
        legacyAccess: MemorySecureItem = MemorySecureItem(),
        legacyRefresh: MemorySecureItem = MemorySecureItem()
    ) {
        self.init(pairItem: item, legacyAccessItem: legacyAccess, legacyRefreshItem: legacyRefresh)
    }
}
