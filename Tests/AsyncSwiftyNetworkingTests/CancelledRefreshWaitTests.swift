import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #126: cancelling a request that waits for a token refresh.
@Suite("Cancelling a request that waits for a refresh")
struct CancelledRefreshWaitTests {

    @Test("The request ends at once; the refresh goes on, and its tokens are saved")
    func cancelledRequestStopsWaiting() async throws {
        let storage = MemoryTokenStorage(accessToken: "expired", refreshToken: "refresh")
        let started = TestSignal()
        let mayFinish = TestSignal()
        let refreshWasCancelled = LockedBox<Bool>()
        let handler = ScriptedRefreshHandler { _ in
            started.fire()
            await mayFinish.wait()
            refreshWasCancelled.set(Task.isCancelled)
            return TokenPair(accessToken: "fresh", refreshToken: "rotated")
        }
        let server = TokenCheckingServer(validTokens: ["fresh"])
        let client = makeRefreshingClient(server: server, storage: storage, handler: handler)

        let outcome = LockedBox<Result<TestUserResponse, Error>>()
        let request = Task { outcome.set(await client.outcome(of: "/cancelled")) }
        await started.wait()
        request.cancel()

        // The refresh can't finish yet, so only the cancellation can end the request.
        let result = try await waitForValue(in: outcome)
        mayFinish.fire()

        guard case .failure(let error)? = result else {
            Issue.record("expected the cancelled request to end, got \(String(describing: result))")
            return
        }
        #expect(error is CancellationError)

        // The server already replaced the refresh token, so losing the result would sign out the user.
        #expect(await client.outcome(of: "/next").isSuccess)
        #expect(refreshWasCancelled.value == false)
        #expect(handler.refreshCount == 1)
        #expect(handler.failureCount == 0)
        #expect(storage.refreshToken == "rotated")
        #expect(server.tokens(sentTo: "/cancelled") == ["expired"], "a cancelled request isn't retried")
    }

    @Test("Other requests that wait for the same refresh aren't affected")
    func otherWaitersContinue() async throws {
        let coordinator = RefreshCoordinator()
        let storage = MemoryTokenStorage(accessToken: "expired")
        let started = TestSignal()
        let mayFinish = TestSignal()
        let handler = ScriptedRefreshHandler { _ in
            started.fire()
            await mayFinish.wait()
            return TokenPair(accessToken: "fresh")
        }
        @Sendable func wait() async -> RefreshCoordinator.Resolution {
            await coordinator.resolveUnauthorized(
                sentToken: .known("expired"), session: coordinator.session, storage: storage, handler: handler
            )
        }

        let other = Task { await wait() }
        await started.wait()
        let resolution = LockedBox<RefreshCoordinator.Resolution>()
        let cancelled = Task { resolution.set(await wait()) }
        cancelled.cancel()

        let result = try await waitForValue(in: resolution)
        mayFinish.fire()
        guard case .cancelled? = result else {
            Issue.record("the cancelled waiter must stop before the refresh finishes")
            return
        }
        guard case .retry = await other.value else {
            Issue.record("the other request must be retried")
            return
        }
        #expect(handler.refreshCount == 1)
    }
}
