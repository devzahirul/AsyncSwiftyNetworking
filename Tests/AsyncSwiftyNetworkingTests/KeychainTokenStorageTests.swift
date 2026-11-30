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
#endif
