#if canImport(Security)
import Foundation
import Security

// MARK: - Keychain Token Storage

/// A secure implementation of `TokenStorage` using the iOS Keychain.
/// Thread-safe implementation using a serial queue for synchronization.
/// Recommended for production use with sensitive tokens.
///
/// - Saving updates the existing item in place, so readers never see the token missing.
/// - When the Keychain is temporarily unavailable (for example, a locked device, or a
///   background launch before the first unlock), `currentToken` returns the last token this
///   instance read or saved, instead of `nil`, which would look like a logout.
///   `lastFailureStatus` reports the underlying `OSStatus`.
/// - Note: Only available on Apple platforms (iOS, macOS, tvOS, watchOS, visionOS).
public final class KeychainTokenStorage: TokenStorage, @unchecked Sendable {

    private let service: String
    private let account: String
    private let accessGroup: String?
    private let accessible: CFString
    private let queue = DispatchQueue(label: "com.asyncswiftynetworking.keychain", qos: .userInitiated)

    /// The last token read from or written to the Keychain by this instance. Guarded by `queue`.
    private var lastKnownToken: String?
    /// The status of the most recent Keychain call that failed, if any. Guarded by `queue`.
    private var storedFailureStatus: OSStatus?

    /// Reads a Keychain item: `SecItemCopyMatching`. Tests replace it to simulate failures a test
    /// can't cause for real, such as `errSecInteractionNotAllowed` while the device is locked.
    var copyMatching: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = SecItemCopyMatching
    /// Updates a Keychain item: `SecItemUpdate`. Replaceable in tests.
    var updateItem: (CFDictionary, CFDictionary) -> OSStatus = SecItemUpdate
    /// Adds a Keychain item: `SecItemAdd`. Replaceable in tests.
    var addItem: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = SecItemAdd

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
        self.service = service
        self.account = account
        self.accessGroup = accessGroup
        self.accessible = accessible
    }

    /// The `OSStatus` of the most recent Keychain call that failed, or `nil` if the most recent
    /// call succeeded. `errSecInteractionNotAllowed` means the Keychain is locked right now.
    public var lastFailureStatus: OSStatus? {
        queue.sync { storedFailureStatus }
    }

    public var currentToken: String? {
        queue.sync {
            readToken()
        }
    }

    @discardableResult
    public func save(_ token: String) -> Bool {
        queue.sync {
            let data = Data(token.utf8)

            // Update in place first, so the token is never missing between a delete and an add.
            // The accessibility class is set when the item is first added.
            let attributes: [String: Any] = [kSecValueData as String: data]
            var status = updateItem(baseQuery() as CFDictionary, attributes as CFDictionary)
            if status == errSecItemNotFound {
                var query = baseQuery()
                query[kSecValueData as String] = data
                query[kSecAttrAccessible as String] = accessible
                status = addItem(query as CFDictionary, nil)
                if status == errSecDuplicateItem {
                    // Another instance or extension added the item between update and add.
                    status = updateItem(baseQuery() as CFDictionary, attributes as CFDictionary)
                }
            }

            guard record(status) else { return false }
            lastKnownToken = token
            return true
        }
    }

    public func clear() {
        queue.sync {
            let status = SecItemDelete(baseQuery() as CFDictionary)
            _ = record(status == errSecItemNotFound ? errSecSuccess : status)
            // Forget the cached token even if the delete failed, so a cleared session never
            // reappears through the locked-device fallback in `readToken()`.
            lastKnownToken = nil
        }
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
    private func record(_ status: OSStatus) -> Bool {
        storedFailureStatus = status == errSecSuccess ? nil : status
        return status == errSecSuccess
    }

    private func readToken() -> String? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = copyMatching(query as CFDictionary, &result)

        switch status {
        case errSecSuccess:
            storedFailureStatus = nil
            guard let data = result as? Data, let token = String(data: data, encoding: .utf8) else {
                return nil
            }
            lastKnownToken = token
            return token
        case errSecItemNotFound:
            storedFailureStatus = nil
            lastKnownToken = nil
            return nil
        default:
            // The item may exist but can't be read right now (for example
            // errSecInteractionNotAllowed while the device is locked). Don't report a logout.
            storedFailureStatus = status
            return lastKnownToken
        }
    }
}
#endif
