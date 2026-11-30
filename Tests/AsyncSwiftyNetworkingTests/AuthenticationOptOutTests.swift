import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #10: a 401 that isn't about the access token (a wrong password
/// at login, or a request sent without any token) must not start a token refresh.
@Suite("Authentication opt-out")
struct AuthenticationOptOutTests {

    private struct LoginEndpoint: Endpoint {
        var path: String { "/login" }
        var method: HTTPMethod { .post }
        var requiresAuthentication: Bool { false }
    }

    /// Records every request the server sees and answers each one with `status`.
    final class Server: URLSessionProtocol, @unchecked Sendable {
        private let lock = NSLock()
        private var requests: [URLRequest] = []
        let status: Int
        init(status: Int) { self.status = status }
        var received: [URLRequest] { lock.lock(); defer { lock.unlock() }; return requests }
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            lock.lock(); requests.append(request); lock.unlock()
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (Data(#"{"id": 1, "name": "Test"}"#.utf8), response)
        }
    }

    private func makeClient(
        server: Server,
        token: String?,
        handler: RefreshConcurrencyTests.CountingRefreshHandler
    ) -> URLSessionNetworkClient {
        let storage = RefreshConcurrencyTests.LockedTokenStorage(token)
        let auth = AuthInterceptor(storage: storage)
        let refresh = RefreshTokenInterceptor(tokenStorage: storage, refreshHandler: handler)
        return URLSessionNetworkClient(session: server, requestInterceptors: [auth, refresh], responseInterceptors: [refresh])
    }

    @Test("A 401 from an endpoint that doesn't use the token is reported without refreshing")
    func optedOutEndpointDoesNotRefresh() async throws {
        let server = Server(status: 401)
        let handler = RefreshConcurrencyTests.CountingRefreshHandler(newToken: "fresh", delayMilliseconds: 1)
        let client = makeClient(server: server, token: "valid-session", handler: handler)

        await #expect(throws: NetworkError.unauthorized) {
            let _: TestUserResponse = try await client.request(LoginEndpoint(), baseUrl: "https://api.test.com")
        }
        #expect(handler.refreshCount == 0)
        #expect(handler.failureCount == 0, "a wrong password must not end the user's session")
        #expect(server.received.count == 1)
    }

    @Test("RequestBuilder.noAuthentication() behaves the same")
    func builderOptOutDoesNotRefresh() async throws {
        let server = Server(status: 401)
        let handler = RefreshConcurrencyTests.CountingRefreshHandler(newToken: "fresh", delayMilliseconds: 1)
        let client = makeClient(server: server, token: "valid-session", handler: handler)

        await #expect(throws: NetworkError.unauthorized) {
            let _: TestUserResponse = try await client.request(
                RequestBuilder.post("/login").noAuthentication(), baseUrl: "https://api.test.com"
            )
        }
        #expect(handler.refreshCount == 0)
    }

    @Test("Opted-out requests carry no bearer token and no internal header")
    func optedOutRequestHasNoToken() async throws {
        let server = Server(status: 200)
        let handler = RefreshConcurrencyTests.CountingRefreshHandler(newToken: "fresh", delayMilliseconds: 1)
        let client = makeClient(server: server, token: "valid-session", handler: handler)

        let _: TestUserResponse = try await client.request(LoginEndpoint(), baseUrl: "https://api.test.com")

        let sent = try #require(server.received.first)
        #expect(sent.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(sent.value(forHTTPHeaderField: AuthInterceptor.skipAuthenticationHeader) == nil)
    }

    @Test("A 401 for a request sent without any token, with none stored, doesn't refresh")
    func noTokenDoesNotRefresh() async throws {
        let server = Server(status: 401)
        let handler = RefreshConcurrencyTests.CountingRefreshHandler(newToken: "fresh", delayMilliseconds: 1)
        let client = makeClient(server: server, token: nil, handler: handler)

        await #expect(throws: NetworkError.unauthorized) {
            let _: TestUserResponse = try await client.request(RequestBuilder.get("/me"), baseUrl: "https://api.test.com")
        }
        #expect(handler.refreshCount == 0)
    }

    @Test("Normal requests still get the token, and a 401 on them still refreshes")
    func normalRequestsStillRefresh() async throws {
        let server = Server(status: 401)
        let handler = RefreshConcurrencyTests.CountingRefreshHandler(newToken: "fresh", delayMilliseconds: 1)
        let client = makeClient(server: server, token: "expired", handler: handler)

        await #expect(throws: NetworkError.unauthorized) {
            let _: TestUserResponse = try await client.request(RequestBuilder.get("/me"), baseUrl: "https://api.test.com")
        }
        #expect(handler.refreshCount >= 1)
        #expect(server.received.first?.value(forHTTPHeaderField: "Authorization") == "Bearer expired")
    }

    @Test("requiresAuthentication is honoured through `any Endpoint`")
    func requirementIsDynamicallyDispatched() {
        let endpoint: any Endpoint = LoginEndpoint()
        #expect(endpoint.requiresAuthentication == false)
        #expect((TestEndpoint.getUsers as any Endpoint).requiresAuthentication == true)
    }
}
