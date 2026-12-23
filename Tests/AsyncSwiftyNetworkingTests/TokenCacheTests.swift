import Testing
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import AsyncSwiftyNetworking

/// Tests for issue #61: requests don't read the Keychain each time, and never act on a stale
/// token for longer than one 401.
@Suite("Token cache")
struct TokenCacheTests {

    private static func pair(_ access: String, _ refresh: String) -> String {
        #"{"accessToken":"\#(access)","refreshToken":"\#(refresh)"}"#
    }

    private func client(
        _ server: TokenCheckingServer, _ storage: TokenStorage, _ handler: TokenRefreshHandler
    ) -> URLSessionNetworkClient {
        .withAuth(baseURL: "https://api.test.com", tokenStorage: storage, refreshHandler: handler, session: server)
    }

    private let neverRefreshes = ScriptedRefreshHandler { _ in throw RefreshTokenError.refreshTokenExpired }

    // MARK: - Reads

    @Test("Any number of parallel requests read the Keychain once")
    func oneReadForManyRequests() async {
        let item = MemorySecureItem(Self.pair("good", "r1"))
        let server = TokenCheckingServer(validTokens: ["good"])
        let client = client(server, KeychainExtendedTokenStorage(item: item), neverRefreshes)

        await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<50 { group.addTask { await client.outcome(of: "/feed").isSuccess } }
            for await succeeded in group { #expect(succeeded) }
        }

        #expect(server.tokens(sentTo: "/feed").count == 50)
        #expect(item.readCount == 1)
    }

    @Test("Being signed out is remembered too")
    func missingTokenIsCached() {
        let item = MemorySecureItem()
        let storage = KeychainExtendedTokenStorage(item: item)

        for _ in 0..<10 { #expect(storage.currentToken == nil) }

        #expect(item.readCount == 1)
    }

    @Test("A client with authentication reads a storage that doesn't cache once per request")
    func oneReadPerRequest() async {
        let storage = CountingTokenStorage()
        let client = client(TokenCheckingServer(validTokens: ["good"]), storage, neverRefreshes)

        _ = await client.outcome(of: "/feed")

        #expect(storage.readCount == 1)
        #expect(client.hasAuthInterceptor)
        #expect(client.hasRefreshInterceptor)
    }

    // MARK: - While the Keychain is unavailable

    @Test("An unavailable Keychain gives the last known token, and is asked again next time")
    func unavailableIsNotCached() {
        let item = MemorySecureItem(Self.pair("a1", "r1"))
        let storage = KeychainExtendedTokenStorage(item: item)
        #expect(storage.currentToken == "a1")

        item.isUnavailable = true
        storage.reload()
        #expect(storage.currentToken == "a1")
        #expect(storage.currentToken == "a1")
        #expect(item.readCount == 3)

        _ = item.write(Data(Self.pair("a2", "r2").utf8))
        item.isUnavailable = false
        #expect(storage.currentToken == "a2")
    }

    // MARK: - Changes made by another process

    @Test("A token another process refreshed is picked up after a 401, without refreshing again")
    func refreshedElsewhere() async {
        let item = MemorySecureItem(Self.pair("expired", "used"))
        let server = TokenCheckingServer(validTokens: ["fresh"])
        let handler = neverRefreshes
        let storage = KeychainExtendedTokenStorage(item: item)
        let client = client(server, storage, handler)
        #expect(storage.currentToken == "expired")

        _ = item.write(Data(Self.pair("fresh", "rotated").utf8))

        #expect(await client.outcome(of: "/a").isSuccess)
        #expect(server.tokens(sentTo: "/a") == ["expired", "fresh"])
        #expect(handler.refreshCount == 0, "the cached refresh token was already used by the other process")
        #expect(storage.refreshToken == "rotated")
    }

    @Test("A logout in another process is noticed at the next 401, without refreshing")
    func signedOutElsewhere() async {
        let item = MemorySecureItem(Self.pair("expired", "r1"))
        let handler = neverRefreshes
        let storage = KeychainExtendedTokenStorage(item: item)
        let client = client(TokenCheckingServer(validTokens: []), storage, handler)
        #expect(storage.currentToken == "expired")

        item.delete()

        #expect(await client.outcome(of: "/a").isUnauthorized)
        #expect(handler.refreshCount == 0)
        #expect(storage.currentToken == nil)
    }

    @Test("Tokens another process saves during a refresh aren't overwritten by it")
    func replacedDuringRefresh() async {
        let item = MemorySecureItem(Self.pair("expired", "r1"))
        let handler = ScriptedRefreshHandler { _ in
            _ = item.write(Data(Self.pair("theirs", "their-refresh").utf8))
            return TokenPair(accessToken: "ours", refreshToken: "our-refresh")
        }
        let storage = KeychainExtendedTokenStorage(item: item)
        let client = client(TokenCheckingServer(validTokens: ["theirs", "ours"]), storage, handler)

        #expect(await client.outcome(of: "/a").isSuccess)
        #expect(storage.currentToken == "theirs")
        #expect(storage.refreshToken == "their-refresh")
    }

    // MARK: - The cache itself

    private static func tokens(_ access: String) -> StoredTokens { StoredTokens(accessToken: access) }

    @Test("Items in an access group are read every time, and don't mix with the default group")
    func accessGroups() {
        let cache = TokenCache()
        #expect(cache.tokens(in: nil) { .loaded(Self.tokens("default")) } == Self.tokens("default"))
        #expect(cache.tokens(in: "group") { .loaded(Self.tokens("g1")) } == Self.tokens("g1"))
        #expect(cache.tokens(in: "group") { .loaded(Self.tokens("g2")) } == Self.tokens("g2"))
        #expect(cache.tokens(in: "group") { .unavailable } == Self.tokens("g2"))
        #expect(cache.tokens(in: nil) { .loaded(Self.tokens("unexpected")) } == Self.tokens("default"))
    }

    @Test("A save in an access group makes the default group read again: it may match the same item")
    func savingInAGroupInvalidatesTheDefault() {
        let cache = TokenCache()
        _ = cache.tokens(in: nil) { .loaded(Self.tokens("old")) }

        #expect(cache.update(in: "group") { Self.tokens("new") })

        #expect(cache.tokens(in: nil) { .loaded(Self.tokens("new")) } == Self.tokens("new"))
    }

    @Test("Threads that miss the cache together load once")
    func concurrentMisses() {
        let cache = TokenCache()
        let item = MemorySecureItem("x")
        let threads = 8
        let arrived = DispatchSemaphore(value: 0)
        let finished = DispatchGroup()

        for _ in 0..<threads {
            finished.enter()
            Thread.detachNewThread {
                arrived.signal()
                _ = cache.tokens(in: nil) {
                    // Hold the first read until every thread is about to ask for the token.
                    if item.readCount == 0 {
                        for _ in 0..<threads { _ = arrived.wait(timeout: .now() + 10) }
                    }
                    _ = item.read()
                    return .loaded(Self.tokens("a"))
                }
                finished.leave()
            }
        }

        #expect(finished.wait(timeout: .now() + 20) == .success)
        #expect(item.readCount == 1)
    }

    @Test("Cached reads don't wait for a save in progress")
    func readsDuringASave() {
        let cache = TokenCache()
        _ = cache.tokens(in: nil) { .loaded(Self.tokens("old")) }
        let read = LockedBox<StoredTokens>()

        // A read that waited for the save would deadlock here, so it runs on another thread and
        // the save gives up after a while.
        let done = DispatchSemaphore(value: 0)
        let saved = cache.update(in: nil) {
            Thread.detachNewThread {
                read.set(cache.tokens(in: nil) { .loaded(Self.tokens("unexpected")) })
                done.signal()
            }
            return done.wait(timeout: .now() + 10) == .success ? Self.tokens("new") : nil
        }

        #expect(saved)
        #expect(read.value == Self.tokens("old"))
    }

    @Test("Storages for one Keychain item share a cache; others don't")
    func registry() {
        let registry = TokenCacheRegistry()
        let first = registry.cache(service: "s", account: "a")

        #expect(registry.cache(service: "s", account: "a") === first)
        #expect(registry.cache(service: "s", account: "b") !== first)
        #expect(registry.cache(service: "t", account: "a") !== first)
    }
}

/// A storage of the app's own that counts reads and doesn't cache.
private final class CountingTokenStorage: TokenStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var reads = 0

    var readCount: Int { lock.withLock { reads } }
    var currentToken: String? {
        lock.withLock { reads += 1 }
        return "good"
    }
    func save(_ token: String) -> Bool { true }
    func clear() {}
}
