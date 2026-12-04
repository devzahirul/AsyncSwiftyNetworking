import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Tests for the `RefreshCoordinator` branches that only ran when another login, refresh or
/// logout happened at just the wrong moment (#91). Each test puts the coordinator in that state
/// deterministically: the refresh handler and the token storage are where the coordinator hands
/// control out, so they make the change at exactly that point. No sleeps, no timing assumptions.
@Suite("RefreshCoordinator states reached under races")
struct RefreshCoordinatorStateTests {

    /// Token storage whose saves can be made to fail, and that can run code when it's read.
    final class ScriptedStorage: TokenStorage, @unchecked Sendable {
        private let lock = NSLock()
        private var token: String?
        private var saveSucceeds = true
        private var onRead: (@Sendable () -> Void)?

        init(token: String?) {
            self.token = token
        }

        var currentToken: String? {
            let hook = locked { () -> (@Sendable () -> Void)? in
                defer { onRead = nil }
                return onRead
            }
            hook?()
            return locked { token }
        }

        @discardableResult
        func save(_ token: String) -> Bool {
            locked {
                guard saveSucceeds else { return false }
                self.token = token
                return true
            }
        }

        func clear() {
            locked { token = nil }
        }

        /// Replaces the token directly, as a login elsewhere in the app would.
        func replace(with token: String?) {
            locked { self.token = token }
        }

        func failSaves(_ fail: Bool) {
            locked { saveSucceeds = !fail }
        }

        /// Runs `hook` once, during the next read of the token.
        func onNextRead(_ hook: @escaping @Sendable () -> Void) {
            locked { onRead = hook }
        }

        /// Runs `body` under the lock. A plain function, so it can be called from async code and
        /// works on iOS 15 (`NSLock.withLock` needs iOS 16).
        private func locked<T>(_ body: () -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return body()
        }
    }

    /// A refresh handler that runs `refresh` and counts its calls.
    final class ScriptedHandler: TokenRefreshHandler, @unchecked Sendable {
        private let lock = NSLock()
        private var calls = 0
        private let refresh: @Sendable (Int) async throws -> TokenPair
        private let endsSession: Bool

        init(endsSession: Bool = true, refresh: @escaping @Sendable (Int) async throws -> TokenPair) {
            self.refresh = refresh
            self.endsSession = endsSession
        }

        var callCount: Int {
            locked { calls }
        }

        func refreshToken() async throws -> String {
            try await refreshTokens().accessToken
        }

        func refreshTokens() async throws -> TokenPair {
            let call = locked { () -> Int in
                calls += 1
                return calls
            }
            return try await refresh(call)
        }

        func shouldEndSession(after error: Error) -> Bool {
            endsSession
        }

        func onRefreshFailure(_ error: Error) async {}

        /// Runs `body` under the lock. A plain function, so it can be called from async code and
        /// works on iOS 15 (`NSLock.withLock` needs iOS 16).
        private func locked<T>(_ body: () -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return body()
        }
    }

    private func isRetry(_ resolution: RefreshCoordinator.Resolution) -> Bool {
        if case .retry = resolution { return true }
        return false
    }

    /// A coordinator, its storage and its refresh handler.
    private struct Fixture {
        let coordinator: RefreshCoordinator
        let storage: ScriptedStorage
        let handler: ScriptedHandler
    }

    /// A coordinator holding refreshed tokens it couldn't save: "new" replaced "old".
    private func coordinatorWithUnsavedTokens() async -> Fixture {
        let coordinator = RefreshCoordinator()
        let storage = ScriptedStorage(token: "old")
        storage.failSaves(true)
        let handler = ScriptedHandler { call in TokenPair(accessToken: call == 1 ? "new" : "newer") }

        let resolution = await coordinator.resolveUnauthorized(
            sentToken: .known("old"), session: coordinator.session, storage: storage, handler: handler
        )
        #expect(isRetry(resolution))
        #expect(coordinator.accessToken(in: storage) == "new", "unsaved tokens are used meanwhile")
        #expect(storage.currentToken == "old")
        return Fixture(coordinator: coordinator, storage: storage, handler: handler)
    }

    // MARK: - Unsaved tokens

    @Test("Unsaved refreshed tokens are dropped when a new login replaces the stored ones")
    func unsavedTokensDroppedOnNewLogin() async {
        let fixture = await coordinatorWithUnsavedTokens()
        let coordinator = fixture.coordinator
        let storage = fixture.storage

        storage.replace(with: "second-login")

        #expect(coordinator.accessToken(in: storage) == "second-login")
        // Even once saving works again, the dropped tokens don't come back.
        storage.failSaves(false)
        #expect(coordinator.accessToken(in: storage) == "second-login")
    }

    @Test("Unsaved tokens are dropped after a logout that cleared the storage directly")
    func unsavedTokensDroppedOnLogout() async {
        let fixture = await coordinatorWithUnsavedTokens()
        let coordinator = fixture.coordinator
        let storage = fixture.storage

        storage.clear()

        #expect(coordinator.accessToken(in: storage) == nil)
    }

    @Test("A session that ends while the token is read leaves the stored token in use")
    func sessionEndsDuringRead() async {
        let fixture = await coordinatorWithUnsavedTokens()
        let coordinator = fixture.coordinator
        let storage = fixture.storage

        // The coordinator reads the storage between its two locked checks; end the session
        // exactly then, as a logout on another thread could.
        storage.onNextRead { coordinator.endSession() }

        #expect(coordinator.accessToken(in: storage) == "old")
        #expect(coordinator.accessToken(in: storage) == "old", "the unsaved tokens are gone")
    }

    @Test("A 401 on a request sent with unsaved tokens refreshes again")
    func unauthorizedWithUnsavedTokensRefreshes() async {
        let fixture = await coordinatorWithUnsavedTokens()
        let coordinator = fixture.coordinator
        let storage = fixture.storage
        let handler = fixture.handler

        let resolution = await coordinator.resolveUnauthorized(
            sentToken: .known("new"), session: coordinator.session, storage: storage, handler: handler
        )

        #expect(isRetry(resolution))
        #expect(handler.callCount == 2, "the unsaved token was the current one, so it's refreshed")
        #expect(coordinator.accessToken(in: storage) == "newer")
    }

    @Test("A 401 on a request sent with the token the unsaved ones replaced just retries")
    func unauthorizedWithReplacedTokenRetries() async {
        let fixture = await coordinatorWithUnsavedTokens()
        let coordinator = fixture.coordinator
        let storage = fixture.storage
        let handler = fixture.handler

        let resolution = await coordinator.resolveUnauthorized(
            sentToken: .known("old"), session: coordinator.session, storage: storage, handler: handler
        )

        #expect(isRetry(resolution))
        #expect(handler.callCount == 1, "already refreshed: retry with the unsaved token")
    }

    // MARK: - Changes during a refresh

    @Test("Tokens another login saved during the refresh are kept, and the request retries")
    func loginDuringRefreshWins() async {
        let coordinator = RefreshCoordinator()
        let storage = ScriptedStorage(token: "old")
        // While the refresh is in flight, the user logs in again on another screen.
        let handler = ScriptedHandler { _ in
            storage.replace(with: "second-login")
            return TokenPair(accessToken: "refreshed")
        }

        let resolution = await coordinator.resolveUnauthorized(
            sentToken: .known("old"), session: coordinator.session, storage: storage, handler: handler
        )

        #expect(isRetry(resolution))
        #expect(storage.currentToken == "second-login", "the refreshed tokens mustn't overwrite the new login")
        #expect(coordinator.accessToken(in: storage) == "second-login")
    }

    @Test("A refresh cancelled by the system fails the request as cancelled, keeping the session")
    func cancelledRefresh() async throws {
        let coordinator = RefreshCoordinator()
        let storage = ScriptedStorage(token: "old")
        let handler = ScriptedHandler(endsSession: false) { _ in throw CancellationError() }

        let resolution = await coordinator.resolveUnauthorized(
            sentToken: .known("old"), session: coordinator.session, storage: storage, handler: handler
        )

        guard case .failed(let error) = resolution else {
            Issue.record("expected .failed, got \(resolution)")
            return
        }
        #expect(error as? NetworkError == .cancelled)
        #expect(storage.currentToken == "old")
    }

    // MARK: - Registry and interceptor edges

    @Test("Ending the session of a storage no client has used does nothing")
    func endSessionForUnusedStorage() {
        let storage = MockTokenStorage()
        storage.mockToken = "kept"

        RefreshTokenInterceptor.endSession(for: storage)

        #expect(RefreshCoordinatorRegistry.shared.existingCoordinator(for: storage) == nil)
        #expect(storage.currentToken == "kept")
    }

    @available(*, deprecated, message: "Checks the deprecated initializer, which still works until 3.0.")
    @Test("The deprecated maxRetryAttempts initializer behaves like the current one")
    func deprecatedInitializer() async throws {
        let storage = ScriptedStorage(token: "abc")
        let interceptor = RefreshTokenInterceptor(
            tokenStorage: storage,
            refreshHandler: ScriptedHandler { _ in TokenPair(accessToken: "new") },
            maxRetryAttempts: 5,
            allowedHosts: ["api.test.com"]
        )

        let own = try await interceptor.intercept(URLRequest(url: URL(string: "https://api.test.com/me")!))
        let other = try await interceptor.intercept(URLRequest(url: URL(string: "https://cdn.example.com/x")!))

        #expect(own.value(forHTTPHeaderField: "Authorization") == "Bearer abc")
        #expect(other.value(forHTTPHeaderField: "Authorization") == nil, "allowedHosts is passed on")
    }

    /// Replaces the Authorization header with a non-bearer scheme, after the client's own
    /// check for explicit credentials, as an app's custom interceptor might.
    private struct TokenSchemeInterceptor: RequestInterceptor {
        func intercept(_ request: URLRequest) async throws -> URLRequest {
            var request = request
            request.setValue("Token abc", forHTTPHeaderField: "Authorization")
            return request
        }
    }

    @Test("A 401 on a request with a non-bearer Authorization header still refreshes once")
    func nonBearerAuthorization() async throws {
        let storage = ScriptedStorage(token: "old")
        let handler = ScriptedHandler { _ in TokenPair(accessToken: "new") }
        let refresh = RefreshTokenInterceptor(tokenStorage: storage, refreshHandler: handler)
        let session = MockURLSession()
        let statuses = LockedBox<[Int]>()
        statuses.set([401, 200])
        session.requestHandler = { request in
            let url = try #require(request.url)
            let status = statuses.value?.first ?? 200
            statuses.set(Array((statuses.value ?? []).dropFirst()))
            let body = status == 200 ? #"{"id": 1, "name": "Test"}"# : "{}"
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        let client = URLSessionNetworkClient(
            baseURL: URL(string: "https://api.test.com")!,
            session: session,
            requestInterceptors: [refresh, TokenSchemeInterceptor()],
            responseInterceptors: [refresh]
        )

        let user: TestUserResponse = try await client.request(RequestBuilder.get("/me"))

        #expect(user.id == 1)
        #expect(handler.callCount == 1)
        #expect(session.capturedRequests.count == 2)
        #expect(storage.currentToken == "new")
    }
}
