import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #54: what a failed token refresh does to the session.
@Suite("Token refresh failures")
struct RefreshFailureTests {

    // MARK: - Rejected refreshes

    @Test("A rejected refresh calls onRefreshFailure once, however many requests wait for it")
    func rejectedRefreshReportsOnce() async {
        let storage = MemoryTokenStorage(accessToken: "expired")
        let handler = ScriptedRefreshHandler { _ in
            try await Task.sleep(nanoseconds: 50_000_000)
            throw RefreshTokenError.refreshTokenExpired
        }
        let client = makeRefreshingClient(server: TokenCheckingServer(validTokens: ["fresh"]), storage: storage, handler: handler)

        async let first = client.outcome(of: "/a")
        async let second = client.outcome(of: "/b")
        async let third = client.outcome(of: "/c")
        let outcomes = await [first, second, third]
        let unauthorizedCount = outcomes.filter(\.isUnauthorized).count

        #expect(unauthorizedCount == 3)
        #expect(handler.refreshCount == 1)
        #expect(handler.failureCount == 1)
    }

    @Test("Rejected tokens aren't sent to the refresh endpoint again until new ones are saved")
    func rejectedTokensAreNotRetried() async {
        let storage = MemoryTokenStorage(accessToken: "expired")
        let handler = ScriptedRefreshHandler { _ in throw NetworkError.unauthorized }
        let client = makeRefreshingClient(server: TokenCheckingServer(validTokens: ["fresh"]), storage: storage, handler: handler)

        for path in ["/a", "/b", "/c", "/d"] {
            #expect(await client.outcome(of: path).isUnauthorized)
        }
        #expect(handler.refreshCount == 1)
        #expect(handler.failureCount == 1)

        // Signing in again saves new tokens, and requests work again.
        storage.save("fresh")
        #expect(await client.outcome(of: "/e").isSuccess)
        #expect(handler.refreshCount == 1)
    }

    // MARK: - Temporary failures

    @Test("A timeout during the refresh keeps the session and fails the request with the timeout")
    func timeoutKeepsSession() async {
        let storage = MemoryTokenStorage(accessToken: "expired", refreshToken: "refresh")
        let handler = ScriptedRefreshHandler { _ in throw URLError(.timedOut) }
        let client = makeRefreshingClient(server: TokenCheckingServer(validTokens: ["fresh"]), storage: storage, handler: handler)

        let outcome = await client.outcome(of: "/a")

        #expect(outcome.networkError == .timeout)
        #expect(handler.failureCount == 0)
        #expect(storage.currentToken == "expired")
        #expect(storage.refreshToken == "refresh")
    }

    @Test("A 5xx from the refresh endpoint keeps the session and fails the request with it")
    func serverErrorKeepsSession() async {
        let storage = MemoryTokenStorage(accessToken: "expired", refreshToken: "refresh")
        let handler = ScriptedRefreshHandler { _ in throw NetworkError.serverError(statusCode: 503) }
        let client = makeRefreshingClient(server: TokenCheckingServer(validTokens: ["fresh"]), storage: storage, handler: handler)

        let outcome = await client.outcome(of: "/a")

        #expect(outcome.networkError == .serverError(statusCode: 503))
        #expect(handler.failureCount == 0)
        #expect(storage.currentToken == "expired")
    }

    @Test("After a temporary failure, the next 401 refreshes again")
    func temporaryFailureTriesAgain() async {
        let storage = MemoryTokenStorage(accessToken: "expired")
        let handler = ScriptedRefreshHandler { call in
            if call == 1 { throw URLError(.notConnectedToInternet) }
            return TokenPair(accessToken: "fresh")
        }
        let client = makeRefreshingClient(server: TokenCheckingServer(validTokens: ["fresh"]), storage: storage, handler: handler)

        #expect(await client.outcome(of: "/a").networkError == .noConnection)
        #expect(await client.outcome(of: "/b").isSuccess)
        #expect(handler.refreshCount == 2)
        #expect(handler.failureCount == 0)
        #expect(storage.currentToken == "fresh")
    }

    @Test("A handler decides which of its own errors end the session")
    func handlerClassifiesItsErrors() async {
        struct MaintenanceError: Error {}
        let storage = MemoryTokenStorage(accessToken: "expired")
        let handler = ScriptedRefreshHandler(
            endsSession: { !($0 is MaintenanceError) },
            refresh: { _ in throw MaintenanceError() }
        )
        let client = makeRefreshingClient(server: TokenCheckingServer(validTokens: ["fresh"]), storage: storage, handler: handler)

        let outcome = await client.outcome(of: "/a")

        guard case .failure(let error) = outcome else {
            Issue.record("expected the refresh error, got \(outcome)")
            return
        }
        #expect(error is MaintenanceError)
        #expect(handler.failureCount == 0)
    }

    // MARK: - Tokens that can't be saved

    @Test("Refreshed tokens that can't be saved are used now and saved later")
    func unsavedTokensAreKept() async {
        let storage = MemoryTokenStorage(accessToken: "expired", refreshToken: "old-refresh")
        storage.failSaves = true
        let handler = ScriptedRefreshHandler { _ in TokenPair(accessToken: "fresh", refreshToken: "rotated") }
        let client = makeRefreshingClient(server: TokenCheckingServer(validTokens: ["fresh"]), storage: storage, handler: handler)

        #expect(await client.outcome(of: "/a").isSuccess, "the retry uses the refreshed token although it wasn't saved")
        #expect(handler.failureCount == 0)
        #expect(storage.currentToken == "expired")

        #expect(await client.outcome(of: "/b").isSuccess)
        #expect(handler.refreshCount == 1, "the unsaved token is reused, not refreshed again")

        storage.failSaves = false
        #expect(await client.outcome(of: "/c").isSuccess)
        #expect(storage.currentToken == "fresh")
        #expect(storage.refreshToken == "rotated", "the rotated refresh token must not be lost")
    }

    // MARK: - Handling the failure

    @Test("onRefreshFailure can call the server and end the session without deadlocking")
    func failureHandlerCanEndSession() async throws {
        let storage = MemoryTokenStorage(accessToken: "expired", refreshToken: "refresh")
        let logoutClient = LockedBox<URLSessionNetworkClient>()
        let logoutOutcome = LockedBox<Result<TestUserResponse, Error>>()
        let handler = ScriptedRefreshHandler(
            onFailure: {
                // What an app's logout does: tell the server, then end the session.
                if let client = logoutClient.value {
                    logoutOutcome.set(await client.outcome(of: "/logout"))
                }
                RefreshTokenInterceptor.endSession(for: storage)
                storage.clearAll()
            },
            refresh: { _ in throw NetworkError.unauthorized }
        )
        let client = makeRefreshingClient(server: TokenCheckingServer(validTokens: ["fresh"]), storage: storage, handler: handler)
        logoutClient.set(client)

        let outcome = LockedBox<Result<TestUserResponse, Error>>()
        Task { outcome.set(await client.outcome(of: "/a")) }

        let result = try await waitForValue(in: outcome)
        #expect(result?.isUnauthorized == true, "still waiting means onRefreshFailure deadlocked the refresh")
        #expect(logoutOutcome.value?.isUnauthorized == true, "the logout call's 401 must fail at once")
        #expect(handler.failureCount == 1)
        #expect(storage.currentToken == nil)
    }

    // MARK: - Default rules

    struct ClassificationCase: Sendable, CustomTestStringConvertible {
        let error: any Error
        let isTransient: Bool
        var testDescription: String { "\(error) is \(isTransient ? "transient" : "a rejection")" }
    }

    static let classificationCases: [ClassificationCase] = [
        ClassificationCase(error: URLError(.timedOut), isTransient: true),
        ClassificationCase(error: URLError(.cannotConnectToHost), isTransient: true),
        ClassificationCase(error: URLError(.notConnectedToInternet), isTransient: true),
        ClassificationCase(error: URLError(.userAuthenticationRequired), isTransient: false),
        ClassificationCase(error: CancellationError(), isTransient: true),
        ClassificationCase(error: NetworkError.timeout, isTransient: true),
        ClassificationCase(error: NetworkError.noConnection, isTransient: true),
        ClassificationCase(error: NetworkError.serverError(statusCode: 503), isTransient: true),
        ClassificationCase(error: NetworkError.serverError(statusCode: 408), isTransient: true),
        ClassificationCase(error: NetworkError.rateLimited(retryAfter: 5), isTransient: true),
        ClassificationCase(error: NetworkError.unauthorized, isTransient: false),
        ClassificationCase(error: NetworkError.serverError(statusCode: 400), isTransient: false),
        ClassificationCase(error: NetworkError.decodingError("unexpected body"), isTransient: false),
        ClassificationCase(error: RefreshTokenError.refreshTokenExpired, isTransient: false),
        ClassificationCase(error: NSError(domain: "App", code: 1), isTransient: false)
    ]

    @Test("Temporary failures and rejections are told apart", arguments: classificationCases)
    func classification(_ testCase: ClassificationCase) {
        #expect(RefreshTokenInterceptor.isTransientRefreshFailure(testCase.error) == testCase.isTransient)
    }
}
