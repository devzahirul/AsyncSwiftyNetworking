import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #7: a 401 that arrives after a refresh has already replaced
/// the token must retry with the new token instead of starting another refresh.
@Suite("Token refresh under concurrent 401s")
struct RefreshConcurrencyTests {

    // MARK: - Thread-safe test doubles

    /// Token storage that is safe to use from concurrent requests.
    final class LockedTokenStorage: TokenStorage, @unchecked Sendable {
        private let lock = NSLock()
        private var token: String?
        init(_ token: String?) { self.token = token }
        var currentToken: String? { lock.lock(); defer { lock.unlock() }; return token }
        @discardableResult func save(_ token: String) -> Bool {
            lock.lock(); defer { lock.unlock() }
            self.token = token
            return true
        }
        func clear() { lock.lock(); defer { lock.unlock() }; token = nil }
    }

    /// Refresh handler that counts calls and takes a little time, like a real refresh.
    final class CountingRefreshHandler: TokenRefreshHandler, @unchecked Sendable {
        private let lock = NSLock()
        private var calls = 0
        private var failures = 0
        let newToken: String
        let delay: UInt64
        let shouldFail: Bool
        init(newToken: String, delayMilliseconds: UInt64 = 50, shouldFail: Bool = false) {
            self.newToken = newToken
            self.delay = delayMilliseconds * 1_000_000
            self.shouldFail = shouldFail
        }
        var refreshCount: Int { lock.lock(); defer { lock.unlock() }; return calls }
        var failureCount: Int { lock.lock(); defer { lock.unlock() }; return failures }
        func refreshToken() async throws -> String {
            lock.lock(); calls += 1; lock.unlock()
            try await Task.sleep(nanoseconds: delay)
            if shouldFail { throw RefreshTokenError.refreshTokenExpired }
            return newToken
        }
        func onRefreshFailure(_ error: Error) async { lock.lock(); failures += 1; lock.unlock() }
    }

    /// A server that accepts only `validToken`. Other tokens get a 401 after a per-path delay,
    /// so the 401s of concurrent requests can be made to arrive at different times.
    final class StubServer: URLSessionProtocol, @unchecked Sendable {
        let validToken: String
        let unauthorizedDelays: [String: UInt64]
        init(validToken: String, unauthorizedDelaysMilliseconds: [String: UInt64]) {
            self.validToken = validToken
            self.unauthorizedDelays = unauthorizedDelaysMilliseconds.mapValues { $0 * 1_000_000 }
        }
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            let url = request.url!
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer \(validToken)" {
                let body = Data(#"{"id": 1, "name": "Test"}"#.utf8)
                return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
            }
            try await Task.sleep(nanoseconds: unauthorizedDelays[url.path] ?? 0)
            return (Data("{}".utf8), HTTPURLResponse(url: url, statusCode: 401, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
    }

    private func makeClient(server: StubServer, storage: TokenStorage, handler: TokenRefreshHandler) -> URLSessionNetworkClient {
        let refresh = RefreshTokenInterceptor(tokenStorage: storage, refreshHandler: handler)
        return URLSessionNetworkClient(session: server, requestInterceptors: [refresh], responseInterceptors: [refresh])
    }

    // MARK: - Tests

    @Test("401s that arrive after the refresh finished reuse the new token instead of refreshing again")
    func staggeredUnauthorizedResponsesRefreshOnce() async throws {
        let storage = LockedTokenStorage("expired")
        let handler = CountingRefreshHandler(newToken: "fresh", delayMilliseconds: 50)
        // /a fails first and starts the refresh (done at ~60 ms). /b and /c were sent with the
        // expired token too, but their 401s only arrive after the refresh has finished.
        let server = StubServer(validToken: "fresh", unauthorizedDelaysMilliseconds: ["/a": 10, "/b": 150, "/c": 300])
        let client = makeClient(server: server, storage: storage, handler: handler)

        async let first: TestUserResponse = client.request(RequestBuilder.get("/a"), baseUrl: "https://api.test.com")
        async let second: TestUserResponse = client.request(RequestBuilder.get("/b"), baseUrl: "https://api.test.com")
        async let third: TestUserResponse = client.request(RequestBuilder.get("/c"), baseUrl: "https://api.test.com")
        let results = try await [first, second, third]

        #expect(results.map(\.id) == [1, 1, 1])
        #expect(handler.refreshCount == 1)
        #expect(storage.currentToken == "fresh")
    }

    @Test("401s that overlap the refresh wait for it instead of refreshing again")
    func overlappingUnauthorizedResponsesRefreshOnce() async throws {
        let storage = LockedTokenStorage("expired")
        let handler = CountingRefreshHandler(newToken: "fresh", delayMilliseconds: 100)
        let server = StubServer(validToken: "fresh", unauthorizedDelaysMilliseconds: ["/a": 5, "/b": 20, "/c": 40])
        let client = makeClient(server: server, storage: storage, handler: handler)

        async let first: TestUserResponse = client.request(RequestBuilder.get("/a"), baseUrl: "https://api.test.com")
        async let second: TestUserResponse = client.request(RequestBuilder.get("/b"), baseUrl: "https://api.test.com")
        async let third: TestUserResponse = client.request(RequestBuilder.get("/c"), baseUrl: "https://api.test.com")
        _ = try await [first, second, third]

        #expect(handler.refreshCount == 1)
    }

    @Test("A 401 for the token that is currently stored still triggers a refresh")
    func unauthorizedWithCurrentTokenRefreshes() async throws {
        let storage = LockedTokenStorage("expired")
        let handler = CountingRefreshHandler(newToken: "fresh", delayMilliseconds: 1)
        let server = StubServer(validToken: "fresh", unauthorizedDelaysMilliseconds: [:])
        let client = makeClient(server: server, storage: storage, handler: handler)

        let user: TestUserResponse = try await client.request(RequestBuilder.get("/a"), baseUrl: "https://api.test.com")

        #expect(user.id == 1)
        #expect(handler.refreshCount == 1)
    }

    @Test("A failed refresh reports unauthorized and calls onRefreshFailure")
    func failedRefreshReportsUnauthorized() async throws {
        let storage = LockedTokenStorage("expired")
        let handler = CountingRefreshHandler(newToken: "unused", delayMilliseconds: 1, shouldFail: true)
        let server = StubServer(validToken: "fresh", unauthorizedDelaysMilliseconds: [:])
        let client = makeClient(server: server, storage: storage, handler: handler)

        await #expect(throws: NetworkError.unauthorized) {
            let _: TestUserResponse = try await client.request(RequestBuilder.get("/a"), baseUrl: "https://api.test.com")
        }
        #expect(handler.failureCount == 1)
        #expect(storage.currentToken == "expired")
    }

    // MARK: - Refresh endpoint rejected (issue #9)

    /// A refresh handler that calls the refresh endpoint through the same client, the way an
    /// app using one DI-provided client would.
    final class SameClientRefreshHandler: TokenRefreshHandler, @unchecked Sendable {
        private let lock = NSLock()
        private var storedClient: URLSessionNetworkClient?
        private var failures = 0
        var client: URLSessionNetworkClient? {
            get { lock.lock(); defer { lock.unlock() }; return storedClient }
            set { lock.lock(); defer { lock.unlock() }; storedClient = newValue }
        }
        var failureCount: Int { lock.lock(); defer { lock.unlock() }; return failures }
        func refreshToken() async throws -> String {
            let client = try #require(client)
            let refreshed: TestUserResponse = try await client.request(
                RequestBuilder.post("/refresh"), baseUrl: "https://api.test.com"
            )
            return "token-\(refreshed.id)"
        }
        func onRefreshFailure(_ error: Error) async { lock.lock(); failures += 1; lock.unlock() }
    }

    /// Records how a detached request ended, readable from the test.
    final class Outcome: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: String?
        var value: String? { lock.lock(); defer { lock.unlock() }; return stored }
        func set(_ value: String) { lock.lock(); stored = value; lock.unlock() }
    }

    @Test("A 401 from the refresh call itself fails instead of waiting on its own refresh")
    func unauthorizedRefreshCallDoesNotDeadlock() async throws {
        let storage = LockedTokenStorage("expired")
        let handler = SameClientRefreshHandler()
        // Every request is rejected, including the refresh call.
        let server = StubServer(validToken: "nothing-is-valid", unauthorizedDelaysMilliseconds: [:])
        let client = makeClient(server: server, storage: storage, handler: handler)
        handler.client = client

        // Run the request in its own task so a deadlock fails this test instead of hanging the run.
        let outcome = Outcome()
        Task {
            do {
                let _: TestUserResponse = try await client.request(RequestBuilder.get("/a"), baseUrl: "https://api.test.com")
                outcome.set("succeeded")
            } catch let error as NetworkError where error == .unauthorized {
                outcome.set("unauthorized")
            } catch {
                outcome.set("other error: \(error)")
            }
        }
        let deadline = Date().addingTimeInterval(10)
        while outcome.value == nil && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        #expect(outcome.value == "unauthorized", "request still hanging means the refresh deadlocked")
        #expect(handler.failureCount == 1)
    }

    // MARK: - Separate clients, one storage (issue #8)

    @Test("Separate clients that share a token storage refresh only once")
    func separateClientsShareOneRefresh() async throws {
        let storage = LockedTokenStorage("expired")
        let handler = CountingRefreshHandler(newToken: "fresh", delayMilliseconds: 100)
        let server = StubServer(validToken: "fresh", unauthorizedDelaysMilliseconds: ["/a": 5, "/b": 20, "/c": 40])
        // A new client (and interceptor) per call site, as `di.register` (a factory) creates.
        let clientA = makeClient(server: server, storage: storage, handler: handler)
        let clientB = makeClient(server: server, storage: storage, handler: handler)
        let clientC = makeClient(server: server, storage: storage, handler: handler)

        async let first: TestUserResponse = clientA.request(RequestBuilder.get("/a"), baseUrl: "https://api.test.com")
        async let second: TestUserResponse = clientB.request(RequestBuilder.get("/b"), baseUrl: "https://api.test.com")
        async let third: TestUserResponse = clientC.request(RequestBuilder.get("/c"), baseUrl: "https://api.test.com")
        _ = try await [first, second, third]

        #expect(handler.refreshCount == 1)
    }

    @Test("Clients with different token storages refresh independently")
    func differentStoragesRefreshIndependently() async throws {
        let handler = CountingRefreshHandler(newToken: "fresh", delayMilliseconds: 100)
        let server = StubServer(validToken: "fresh", unauthorizedDelaysMilliseconds: ["/a": 5, "/b": 5])
        let clientA = makeClient(server: server, storage: LockedTokenStorage("expired"), handler: handler)
        let clientB = makeClient(server: server, storage: LockedTokenStorage("expired"), handler: handler)

        async let first: TestUserResponse = clientA.request(RequestBuilder.get("/a"), baseUrl: "https://api.test.com")
        async let second: TestUserResponse = clientB.request(RequestBuilder.get("/b"), baseUrl: "https://api.test.com")
        _ = try await [first, second]

        #expect(handler.refreshCount == 2)
    }
}
