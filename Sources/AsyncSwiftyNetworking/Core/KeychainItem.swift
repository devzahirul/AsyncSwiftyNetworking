#if canImport(Security)
import Foundation
import Security

// MARK: - Keychain Item

/// One generic-password item in the Keychain. Doesn't cache; see `TokenCache`.
///
/// `lock` guards `storedFailureStatus`. The replaceable functions are only set by tests, before
/// the item is used from several threads.
final class KeychainItem: SecureItem, @unchecked Sendable {

    private let service: String
    private let account: String
    private let accessGroup: String?
    private let accessible: CFString
    private let lock = NSLock()
    private var storedFailureStatus: OSStatus?

    /// Reads a Keychain item: `SecItemCopyMatching`. Tests replace it to simulate failures a test
    /// can't cause for real, such as `errSecInteractionNotAllowed` while the device is locked.
    var copyMatching: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = SecItemCopyMatching
    /// Updates a Keychain item: `SecItemUpdate`. Replaceable in tests.
    var updateItem: (CFDictionary, CFDictionary) -> OSStatus = SecItemUpdate
    /// Adds a Keychain item: `SecItemAdd`. Replaceable in tests.
    var addItem: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = SecItemAdd

    init(
        service: String,
        account: String,
        accessGroup: String? = nil,
        accessible: CFString = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    ) {
        self.service = service
        self.account = account
        self.accessGroup = accessGroup
        self.accessible = accessible
    }

    /// The status of the most recent call if it failed, else `nil`.
    var lastFailureStatus: OSStatus? {
        lock.withLock { storedFailureStatus }
    }

    func read() -> SecureItemRead {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = copyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            record(errSecSuccess)
            return .missing
        }
        guard record(status) else { return .unavailable }
        return .found(result as? Data ?? Data())
    }

    func write(_ data: Data) -> Bool {
        // Update in place first, so the item is never missing between a delete and an add.
        // The accessibility class is set when the item is first added.
        let attributes: [String: Any] = [kSecValueData as String: data]
        var status = updateItem(baseQuery() as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var query = baseQuery()
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = accessible
            status = addItem(query as CFDictionary, nil)
            if status == errSecDuplicateItem {
                // Another process added the item between update and add.
                status = updateItem(baseQuery() as CFDictionary, attributes as CFDictionary)
            }
        }
        return record(status)
    }

    func delete() {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        record(status == errSecItemNotFound ? errSecSuccess : status)
    }

    // MARK: - Private Helpers

    private func baseQuery() -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        return query
    }

    /// Stores the failure status (or clears it on success). Returns whether `status` is success.
    @discardableResult
    private func record(_ status: OSStatus) -> Bool {
        lock.withLock {
            storedFailureStatus = status == errSecSuccess ? nil : status
            return status == errSecSuccess
        }
    }
}
#endif
