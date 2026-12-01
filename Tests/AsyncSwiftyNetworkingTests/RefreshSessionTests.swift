import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #55: a session that ends while a token refresh is running
/// must stay ended.
@Suite("Ending a session during a token refresh")
struct RefreshSessionTests {

    /// A refresh that waits until the test releases it, ignoring cancellation.
    private func gatedHandler(started: TestSignal, release: TestSignal, tokens: TokenPair) -> ScriptedRefreshHandler {
        ScriptedRefreshHandler { _ in
            started.fire()
            await release.wait()
            return tokens
        }
    }

    @Test("Logging out while a refresh runs discards the refreshed tokens")
    func logoutDuringRefresh() async {
        let storage = MemoryTokenStorage(accessToken: "expired", refreshToken: "old-refresh")
        let started = TestSignal()
        let release = TestSignal()
        let handler = gatedHandler(started: started, release: release, tokens: TokenPair(accessToken: "fresh", refreshToken: "rotated"))
        let client = makeRefreshingClient(server: TokenCheckingServer(validTokens: ["fresh"]), storage: storage, handler: handler)

        async let outcome = client.outcome(of: "/a")
        await started.wait()
        // What `AuthState.logout()` does.
        RefreshTokenInterceptor.endSession(for: storage)
        storage.clearAll()
        release.fire()
        let result = await outcome

        #expect(result.isUnauthorized)
        #expect(storage.currentToken == nil)
        #expect(storage.refreshToken == nil)
        #expect(handler.failureCount == 0, "a logout isn't a refresh failure")
    }

    @Test("Clearing the storage directly while a refresh runs also discards the refreshed tokens")
    func clearingStorageDuringRefresh() async {
        let storage = MemoryTokenStorage(accessToken: "expired", refreshToken: "old-refresh")
        let started = TestSignal()
        let release = TestSignal()
        let handler = gatedHandler(started: started, release: release, tokens: TokenPair(accessToken: "fresh", refreshToken: "rotated"))
        let client = makeRefreshingClient(server: TokenCheckingServer(validTokens: ["fresh"]), storage: storage, handler: handler)

        async let outcome = client.outcome(of: "/a")
        await started.wait()
        storage.clearAll()
        release.fire()
        let result = await outcome

        #expect(result.isUnauthorized)
        #expect(storage.currentToken == nil)
        #expect(storage.refreshToken == nil)
    }

    @Test("Logging out cancels a refresh that is still running")
    func logoutCancelsRefresh() async {
        let storage = MemoryTokenStorage(accessToken: "expired", refreshToken: "old-refresh")
        let started = TestSignal()
        let handler = ScriptedRefreshHandler { _ in
            started.fire()
            try await Task.sleep(nanoseconds: 30_000_000_000)
            return TokenPair(accessToken: "fresh", refreshToken: "rotated")
        }
        let client = makeRefreshingClient(server: TokenCheckingServer(validTokens: ["fresh"]), storage: storage, handler: handler)

        async let outcome = client.outcome(of: "/a")
        await started.wait()
        let loggedOutAt = Date()
        RefreshTokenInterceptor.endSession(for: storage)
        storage.clearAll()
        let result = await outcome

        #expect(result.isUnauthorized)
        #expect(Date().timeIntervalSince(loggedOutAt) < 10, "the refresh call should be cancelled, not waited for")
        #expect(handler.failureCount == 0)
        #expect(storage.currentToken == nil)
    }

    @Test("A new login during a refresh isn't overwritten, and the old request isn't retried with it")
    func newLoginDuringRefresh() async {
        let storage = MemoryTokenStorage(accessToken: "expired-a", refreshToken: "refresh-a")
        let server = TokenCheckingServer(validTokens: ["fresh-a", "token-b"])
        let started = TestSignal()
        let release = TestSignal()
        let handler = gatedHandler(started: started, release: release, tokens: TokenPair(accessToken: "fresh-a", refreshToken: "rotated-a"))
        let client = makeRefreshingClient(server: server, storage: storage, handler: handler)

        async let outcome = client.outcome(of: "/a")
        await started.wait()
        // User A logs out and user B signs in.
        RefreshTokenInterceptor.endSession(for: storage)
        storage.clearAll()
        storage.save(accessToken: "token-b", refreshToken: "refresh-b")
        release.fire()
        let result = await outcome

        #expect(result.isUnauthorized)
        #expect(storage.currentToken == "token-b")
        #expect(storage.refreshToken == "refresh-b")
        #expect(server.tokens(sentTo: "/a") == ["expired-a"], "user A's request must not be retried with user B's token")
    }

    @Test("A 401 that arrives after the session ended doesn't start a refresh", arguments: [true, false])
    func unauthorizedAfterSessionEnded(callsEndSession: Bool) async {
        let storage = MemoryTokenStorage(accessToken: "token-a", refreshToken: "refresh-a")
        let arrived = TestSignal()
        let release = TestSignal()
        // The server holds back its 401 until the test has logged out.
        let server = TokenCheckingServer(validTokens: []) { _ in
            arrived.fire()
            await release.wait()
        }
        let handler = ScriptedRefreshHandler { _ in TokenPair(accessToken: "fresh", refreshToken: "rotated") }
        let client = makeRefreshingClient(server: server, storage: storage, handler: handler)

        async let outcome = client.outcome(of: "/a")
        await arrived.wait()
        if callsEndSession {
            RefreshTokenInterceptor.endSession(for: storage)
        }
        storage.clearAll()
        release.fire()
        let result = await outcome

        #expect(result.isUnauthorized)
        #expect(handler.refreshCount == 0)
        #expect(storage.currentToken == nil)
    }

    @Test("After a logout, the next session refreshes on its own while the old refresh finishes")
    func nextSessionRefreshesIndependently() async throws {
        let storage = MemoryTokenStorage(accessToken: "expired-a", refreshToken: "refresh-a")
        let started = TestSignal()
        let release = TestSignal()
        let handler = ScriptedRefreshHandler { call in
            guard call == 1 else { return TokenPair(accessToken: "fresh-b", refreshToken: "rotated-b") }
            // User A's refresh: held until the test releases it.
            started.fire()
            await release.wait()
            return TokenPair(accessToken: "fresh-a", refreshToken: "rotated-a")
        }
        let client = makeRefreshingClient(server: TokenCheckingServer(validTokens: ["fresh-b"]), storage: storage, handler: handler)

        async let outcomeA = client.outcome(of: "/a")
        await started.wait()
        RefreshTokenInterceptor.endSession(for: storage)
        storage.clearAll()
        // User B signs in with a token that has already expired.
        storage.save(accessToken: "expired-b", refreshToken: "refresh-b")

        // If B's refresh waited for A's, it would never finish: A's is held until B's is done.
        let outcomeB = LockedBox<Result<TestUserResponse, Error>>()
        Task { outcomeB.set(await client.outcome(of: "/b")) }
        let resultB = try await waitForValue(in: outcomeB)
        #expect(resultB?.isSuccess == true, "user B's refresh must not wait for user A's")
        #expect(storage.currentToken == "fresh-b")

        release.fire()
        let resultA = await outcomeA
        #expect(resultA.isUnauthorized)
        #expect(storage.currentToken == "fresh-b", "user A's refresh must not overwrite user B's tokens")
        #expect(storage.refreshToken == "rotated-b")
        #expect(handler.refreshCount == 2)
    }
}
