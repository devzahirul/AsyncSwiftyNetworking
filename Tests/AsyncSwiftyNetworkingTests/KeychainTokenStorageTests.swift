#if canImport(Security)
import Testing
import Foundation
import Security
@testable import AsyncSwiftyNetworking

/// Tests for issue #13 against the real Keychain. They run on the macOS and the
/// app-hosted iOS Simulator CI jobs.
@Suite("KeychainTokenStorage", .serialized)
struct KeychainTokenStorageTests {

    /// A storage with its own service name, so tests never share Keychain items.
    private func makeStorage(account: String = "auth_token") -> KeychainTokenStorage {
        let storage = KeychainTokenStorage(service: "test.keychain.\(UUID().uuidString)", account: account)
        storage.clear()
        return storage
    }

    @Test("A saved token can be read back")
    func saveAndRead() {
        let storage = makeStorage()
        defer { storage.clear() }

        #expect(storage.save("first"))
        #expect(storage.currentToken == "first")
        #expect(storage.lastFailureStatus == nil)
    }

    @Test("Saving again replaces the token in place")
    func saveOverwrites() {
        let storage = makeStorage()
        defer { storage.clear() }

        #expect(storage.save("first"))
        #expect(storage.save("second"))
        #expect(storage.currentToken == "second")
    }

    @Test("Another instance for the same item sees the update")
    func updateIsVisibleToOtherInstances() {
        let service = "test.keychain.\(UUID().uuidString)"
        let writer = KeychainTokenStorage(service: service)
        let reader = KeychainTokenStorage(service: service)
        defer { writer.clear() }

        #expect(writer.save("first"))
        #expect(reader.currentToken == "first")
        #expect(writer.save("second"))
        #expect(reader.currentToken == "second")
    }

    @Test("Clearing removes the token, and clearing again is harmless")
    func clear() {
        let storage = makeStorage()

        #expect(storage.save("token"))
        storage.clear()
        #expect(storage.currentToken == nil)
        storage.clear()
        #expect(storage.currentToken == nil)
        #expect(storage.lastFailureStatus == nil)
    }

    @Test("Different accounts are stored separately")
    func accountsAreIndependent() {
        let service = "test.keychain.\(UUID().uuidString)"
        let access = KeychainTokenStorage(service: service, account: "access")
        let refresh = KeychainTokenStorage(service: service, account: "refresh")
        defer { access.clear(); refresh.clear() }

        #expect(access.save("a"))
        #expect(refresh.save("r"))
        access.clear()
        #expect(access.currentToken == nil)
        #expect(refresh.currentToken == "r")
    }
}
/// Keychain failures a test can't cause for real, simulated through `copyMatching` (#103).
@Suite("KeychainTokenStorage read failures", .serialized)
struct KeychainReadFailureTests {

    private func makeStorage(accessGroup: String? = nil) -> KeychainTokenStorage {
        let storage = KeychainTokenStorage(service: "test.keychain.\(UUID().uuidString)", accessGroup: accessGroup)
        storage.clear()
        return storage
    }

    @Test("While the device is locked, the last known token is kept instead of reporting a logout")
    func lockedDeviceKeepsTheLastToken() {
        let storage = makeStorage()
        defer { storage.clear() }
        #expect(storage.save("abc"))

        storage.copyMatching = { _, _ in errSecInteractionNotAllowed }

        #expect(storage.currentToken == "abc")
        #expect(storage.lastFailureStatus == errSecInteractionNotAllowed)
        storage.clear()
        #expect(storage.currentToken == nil, "a cleared session never comes back through the fallback")
    }

    @Test("An item that isn't UTF-8 text reads as no token")
    func nonTextItem() {
        let storage = makeStorage()
        storage.copyMatching = { _, result in
            result?.pointee = Data([0xFF, 0xFE, 0xFD]) as CFData
            return errSecSuccess
        }

        #expect(storage.currentToken == nil)
        #expect(storage.lastFailureStatus == nil)
    }

    @Test("The access group is part of every Keychain query")
    func accessGroupInQuery() {
        let storage = makeStorage(accessGroup: "TEAMID.com.example.shared")
        let seen = LockedBox<String>()
        storage.copyMatching = { query, _ in
            seen.set((query as NSDictionary)[kSecAttrAccessGroup as String] as? String ?? "none")
            return errSecItemNotFound
        }

        #expect(storage.currentToken == nil)
        #expect(seen.value == "TEAMID.com.example.shared")
    }

    @Test("save retries update once when add hits errSecDuplicateItem")
    func saveRetriesAfterDuplicateItemRace() {
        let storage = makeStorage()
        let updates = LockedBox<Int>()
        updates.set(0)
        storage.updateItem = { _, _ in
            let count = (updates.value ?? 0) + 1
            updates.set(count)
            return count == 1 ? errSecItemNotFound : errSecSuccess
        }
        storage.addItem = { _, _ in errSecDuplicateItem }

        #expect(storage.save("raced-token"))
        #expect(updates.value == 2)
        #expect(storage.lastFailureStatus == nil)
    }

    @Test("save returns false and records status when the Keychain rejects the write")
    func saveFailureRecordsStatus() {
        let storage = makeStorage()
        storage.updateItem = { _, _ in errSecInteractionNotAllowed }

        #expect(!storage.save("token"))
        #expect(storage.lastFailureStatus == errSecInteractionNotAllowed)
    }
}

/// Tests for `KeychainExtendedTokenStorage`, which keeps the access and refresh tokens as two
/// Keychain items (#92).
@Suite("KeychainExtendedTokenStorage", .serialized)
struct KeychainExtendedTokenStorageTests {

    private func makeStorage() -> KeychainExtendedTokenStorage {
        let storage = KeychainExtendedTokenStorage(service: "test.keychain.extended.\(UUID().uuidString)")
        storage.clearAll()
        return storage
    }

    @Test("Both tokens are saved and read back")
    func saveBoth() {
        let storage = makeStorage()
        defer { storage.clearAll() }

        #expect(storage.save(accessToken: "access", refreshToken: "refresh"))
        #expect(storage.currentToken == "access")
        #expect(storage.refreshToken == "refresh")
    }

    @Test("save(_:) replaces only the access token")
    func saveAccessOnly() {
        let storage = makeStorage()
        defer { storage.clearAll() }
        storage.save(accessToken: "access", refreshToken: "refresh")

        #expect(storage.save("access-2"))
        #expect(storage.currentToken == "access-2")
        #expect(storage.refreshToken == "refresh")
    }

    @Test("clear() removes only the access token; clearAll() removes both")
    func clearing() {
        let storage = makeStorage()
        defer { storage.clearAll() }
        storage.save(accessToken: "access", refreshToken: "refresh")

        storage.clear()
        #expect(storage.currentToken == nil)
        #expect(storage.refreshToken == "refresh", "TokenStorage.clear() must keep the refresh token")

        storage.clearAll()
        #expect(storage.refreshToken == nil)
    }

    @Test("The default service is the app's bundle identifier")
    func defaultService() {
        let storage = KeychainExtendedTokenStorage(
            accessTokenAccount: "access-\(UUID().uuidString)", refreshTokenAccount: "refresh-\(UUID().uuidString)"
        )
        defer { storage.clearAll() }

        #expect(storage.save(accessToken: "a", refreshToken: "r"))
        #expect(storage.currentToken == "a")
    }
}

#endif
