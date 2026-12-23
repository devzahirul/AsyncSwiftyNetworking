import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Tests for issue #62: both tokens are replaced together or not at all.
@Suite("Token pair storage")
struct TokenPairStorageTests {

    private let item = MemorySecureItem()
    private let oldAccess = MemorySecureItem()
    private let oldRefresh = MemorySecureItem()

    /// A new instance with no cache, as after a relaunch.
    private func launch() -> KeychainExtendedTokenStorage {
        KeychainExtendedTokenStorage(item: item, legacyAccess: oldAccess, legacyRefresh: oldRefresh)
    }

    private func expect(
        _ storage: KeychainExtendedTokenStorage, access: String?, refresh: String?, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(storage.currentToken == access, sourceLocation: sourceLocation)
        #expect(storage.refreshToken == refresh, sourceLocation: sourceLocation)
    }

    @Test("A failed save leaves the previous pair unchanged, now and after a relaunch")
    func failedSaveKeepsThePair() {
        let storage = launch()
        #expect(storage.save(accessToken: "a1", refreshToken: "r1"))
        item.failWrites = true

        #expect(!storage.save(accessToken: "a2", refreshToken: "r2"))
        #expect(!storage.save("a3"))

        expect(storage, access: "a1", refresh: "r1")
        expect(launch(), access: "a1", refresh: "r1")
    }

    @Test("Saving only an access token keeps the refresh token")
    func saveAccessKeepsRefresh() {
        launch().save(accessToken: "a1", refreshToken: "r1")

        #expect(launch().save("a2"))

        expect(launch(), access: "a2", refresh: "r1")
    }

    @Test("Saving only an access token fails while the item can't be read, instead of losing the refresh token")
    func saveAccessWhileLocked() {
        launch().save(accessToken: "a1", refreshToken: "r1")
        item.isUnavailable = true

        #expect(!launch().save("a2"))

        item.isUnavailable = false
        expect(launch(), access: "a1", refresh: "r1")
    }

    @Test("clear() keeps the refresh token; clearAll() removes everything")
    func clearing() {
        let storage = launch()
        storage.save(accessToken: "a1", refreshToken: "r1")

        storage.clear()
        expect(storage, access: nil, refresh: "r1")
        expect(launch(), access: nil, refresh: "r1")

        storage.clearAll()
        expect(storage, access: nil, refresh: nil)
        #expect(item.text == nil)
    }

    @Test("clear() removes the item when there's no refresh token to keep")
    func clearWithoutRefreshToken() {
        let storage = launch()
        storage.save("a1")

        storage.clear()

        #expect(item.text == nil)
    }

    @Test("A cleared access token doesn't survive because the item couldn't be rewritten", arguments: [true, false])
    func clearWhileRefused(unavailable: Bool) {
        let storage = launch()
        storage.save(accessToken: "a1", refreshToken: "r1")
        if unavailable { item.isUnavailable = true } else { item.failWrites = true }

        storage.clear()

        #expect(storage.currentToken == nil)
        item.isUnavailable = false
        #expect(launch().currentToken == nil)
    }

    @Test("Data that isn't a token pair reads as signed out, and can be replaced")
    func unreadableItem() {
        _ = item.write(Data("not json".utf8))
        let storage = launch()

        expect(storage, access: nil, refresh: nil)
        #expect(storage.save(accessToken: "a1", refreshToken: "r1"))
        expect(launch(), access: "a1", refresh: "r1")
    }

    // MARK: - Tokens saved by version 2.1

    private func saveAsVersion21(access: String?, refresh: String?) {
        if let access { _ = oldAccess.write(Data(access.utf8)) }
        if let refresh { _ = oldRefresh.write(Data(refresh.utf8)) }
    }

    @Test("The old items are moved to the new one, and removed")
    func migration() {
        saveAsVersion21(access: "a1", refresh: "r1")

        expect(launch(), access: "a1", refresh: "r1")

        #expect(oldAccess.text == nil)
        #expect(oldRefresh.text == nil)
        expect(launch(), access: "a1", refresh: "r1")
    }

    @Test("An old session with only an access token is moved too")
    func migrationWithoutRefreshToken() {
        saveAsVersion21(access: "a1", refresh: nil)

        expect(launch(), access: "a1", refresh: nil)
        expect(launch(), access: "a1", refresh: nil)
    }

    @Test("If the new item can't be written, the old ones stay and the user stays signed in")
    func failedMigration() {
        saveAsVersion21(access: "a1", refresh: "r1")
        item.failWrites = true

        expect(launch(), access: "a1", refresh: "r1")

        #expect(oldAccess.text == "a1")
        #expect(oldRefresh.text == "r1")
        item.failWrites = false
        expect(launch(), access: "a1", refresh: "r1")
        #expect(oldAccess.text == nil)
    }

    @Test("Half of an old session isn't moved while the other half can't be read")
    func migrationWhileLocked() {
        saveAsVersion21(access: "a1", refresh: "r1")
        oldRefresh.isUnavailable = true
        let storage = launch()

        #expect(storage.currentToken == nil)
        #expect(item.text == nil)

        oldRefresh.isUnavailable = false
        expect(storage, access: "a1", refresh: "r1")
    }

    @Test("After an interrupted migration the new item wins, and clearAll() removes the old ones")
    func interruptedMigration() {
        launch().save(accessToken: "new", refreshToken: "new-refresh")
        saveAsVersion21(access: "old", refresh: "old-refresh")

        expect(launch(), access: "new", refresh: "new-refresh")
        launch().clearAll()

        expect(launch(), access: nil, refresh: nil)
    }

    @Test("Different account names never share an item")
    func pairAccounts() {
        let first = KeychainExtendedTokenStorage.pairAccount(access: "a.b", refresh: "c")
        let second = KeychainExtendedTokenStorage.pairAccount(access: "a", refresh: "b.c")
        #expect(first != second)
    }
}
