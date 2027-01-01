import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #125: storage objects for one Keychain item share its tokens, so
/// they must share refreshes and sessions too.
@Suite("Refreshing through several storage objects")
struct SharedItemRefreshTests {

    /// Two storage objects for one item, as two parts of an app would create.
    private struct Pair {
        let first: KeychainExtendedTokenStorage
        let second: KeychainExtendedTokenStorage

        init() {
            let item = MemorySecureItem()
            let cache = TokenCache()
            func storage() -> KeychainExtendedTokenStorage {
                KeychainExtendedTokenStorage(
                    pairItem: item, legacyAccessItem: MemorySecureItem(), legacyRefreshItem: MemorySecureItem(), cache: cache
                )
            }
            first = storage()
            second = storage()
            first.save(accessToken: "expired", refreshToken: "refresh")
        }
    }

    private let server = TokenCheckingServer(validTokens: ["fresh"])

    @Test("Storage objects for one item use one coordinator; other items have their own")
    func oneCoordinatorPerItem() {
        let pair = Pair()
        let registry = RefreshCoordinatorRegistry()

        let coordinator = registry.coordinator(for: pair.first)

        #expect(registry.coordinator(for: pair.second) === coordinator)
        #expect(registry.existingCoordinator(for: pair.second) === coordinator)
        #expect(registry.coordinator(for: Pair().first) !== coordinator)
    }

    @Test("The coordinator outlives the storage object it was created for, while another uses the item")
    func coordinatorLivesAsLongAsTheItem() {
        let registry = RefreshCoordinatorRegistry()
        let survivor: KeychainExtendedTokenStorage
        let coordinator: RefreshCoordinator
        do {
            let pair = Pair()
            survivor = pair.second
            coordinator = registry.coordinator(for: pair.first)
        }

        #expect(registry.coordinator(for: survivor) === coordinator)
    }

    @Test("Tokens rejected through one storage object aren't sent again through another")
    func rejectionIsShared() async {
        let pair = Pair()
        let handler = ScriptedRefreshHandler { _ in throw NetworkError.unauthorized }

        for storage in [pair.first, pair.second] {
            let client = makeRefreshingClient(server: server, storage: storage, handler: handler)
            #expect(await client.outcome(of: "/a").isUnauthorized)
        }

        #expect(handler.refreshCount == 1)
        #expect(handler.failureCount == 1)
    }

    @Test("Ending the session through one storage object discards a refresh started through another")
    func endSessionIsShared() async {
        let pair = Pair()
        let handler = ScriptedRefreshHandler { _ in
            RefreshTokenInterceptor.endSession(for: pair.second)
            return TokenPair(accessToken: "fresh", refreshToken: "rotated")
        }
        let client = makeRefreshingClient(server: server, storage: pair.first, handler: handler)

        #expect(await client.outcome(of: "/a").isUnauthorized)
        #expect(pair.first.currentToken == "expired", "the refresh must not sign the user back in")
    }

    #if canImport(Security)
    @Test("The same account in another access group is another item")
    func accessGroupsAreSeparate() {
        let service = "test.keychain.\(UUID().uuidString)"
        let registry = RefreshCoordinatorRegistry()
        let storages = ["A", "A", "B", nil].map { KeychainTokenStorage(service: service, accessGroup: $0) }

        let coordinators = storages.map { registry.coordinator(for: $0) }

        #expect(coordinators[0] === coordinators[1])
        #expect(Set(coordinators.map(ObjectIdentifier.init)).count == 3)
    }
    #endif
}
