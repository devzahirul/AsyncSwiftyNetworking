import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #5: the access token must not reach hosts it wasn't meant for.
@Suite("Where the access token is sent")
struct TokenScopeTests {

    private func authorization(for urlString: String, allowedHosts: Set<String>? = nil) async throws -> String? {
        let storage = MockTokenStorage()
        storage.mockToken = "secret"
        let interceptor = AuthInterceptor(storage: storage, allowedHosts: allowedHosts)
        let request = try await interceptor.intercept(URLRequest(url: try #require(URL(string: urlString))))
        return request.value(forHTTPHeaderField: "Authorization")
    }

    @Test("The token is sent over HTTPS")
    func httpsGetsToken() async throws {
        #expect(try await authorization(for: "https://api.test.com/me") == "Bearer secret")
    }

    @Test("The token is never sent over plain HTTP to a remote host")
    func plainHTTPGetsNoToken() async throws {
        #expect(try await authorization(for: "http://api.test.com/me") == nil)
    }

    @Test("Plain HTTP to localhost still gets the token, for development", arguments: [
        "http://localhost:8080/me", "http://127.0.0.1/me", "http://[::1]:3000/me"
    ])
    func localhostGetsToken(url: String) async throws {
        #expect(try await authorization(for: url) == "Bearer secret")
    }

    @Test("With allowedHosts, only those hosts get the token")
    func allowedHostsAreEnforced() async throws {
        let hosts: Set<String> = ["api.test.com"]
        #expect(try await authorization(for: "https://api.test.com/me", allowedHosts: hosts) == "Bearer secret")
        #expect(try await authorization(for: "https://API.test.com/me", allowedHosts: hosts) == "Bearer secret")
        #expect(try await authorization(for: "https://cdn.example.com/a.png", allowedHosts: hosts) == nil)
        #expect(try await authorization(for: "https://api.test.com.evil.com/me", allowedHosts: hosts) == nil)
    }

    @Test("RefreshTokenInterceptor follows the same rules")
    func refreshInterceptorIsScoped() async throws {
        let storage = MockTokenStorage()
        storage.mockToken = "secret"
        let interceptor = RefreshTokenInterceptor(
            tokenStorage: storage,
            refreshHandler: MockTokenRefreshHandler(),
            allowedHosts: ["api.test.com"]
        )
        let own = try await interceptor.intercept(URLRequest(url: URL(string: "https://api.test.com/me")!))
        let other = try await interceptor.intercept(URLRequest(url: URL(string: "https://cdn.example.com/x")!))
        #expect(own.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(other.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("withAuth sends the token to its base URL's host only")
    func clientScopedToBaseURLHost() async throws {
        let storage = MockTokenStorage()
        storage.mockToken = "secret"
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 1, name: "Test", email: nil))
        let client = URLSessionNetworkClient.withAuth(
            baseURL: "https://api.test.com/v1",
            tokenStorage: storage,
            refreshHandler: MockTokenRefreshHandler(),
            session: session
        )

        let _: TestUserResponse = try await client.request(TestEndpoint.getUsers, baseUrl: "https://api.test.com/v1")
        let _: TestUserResponse = try await client.request(TestEndpoint.getUsers, baseUrl: "https://partner.example.com")

        let sent = session.capturedRequests
        #expect(sent.count == 2)
        #expect(sent.first?.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(sent.last?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("withAuth fails closed when baseURL has no valid host", arguments: ["/relative", ""])
    func invalidBaseURLSendsNoToken(baseURL: String) async throws {
        let storage = MockTokenStorage()
        storage.mockToken = "secret"
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 1, name: "Test", email: nil))
        let client = URLSessionNetworkClient.withAuth(
            baseURL: baseURL,
            tokenStorage: storage,
            refreshHandler: MockTokenRefreshHandler(),
            session: session
        )

        let _: TestUserResponse = try await client.request(TestEndpoint.getUsers, baseUrl: "https://api.test.com")

        #expect(session.capturedRequests.first?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("withAuth accepts a custom NetworkConfiguration")
    func withAuthUsesCustomConfiguration() async {
        let session = MockURLSession()
        session.mockNetworkFailure(URLError(.timedOut))
        let client = URLSessionNetworkClient.withAuth(
            baseURL: "https://api.test.com",
            tokenStorage: MockTokenStorage(),
            refreshHandler: MockTokenRefreshHandler(),
            configuration: NetworkConfiguration(retryPolicy: .fixed(maxRetries: 1, delay: 0)),
            session: session
        )

        let _: TestUserResponse? = try? await client.request(.get("/me"))

        #expect(session.capturedRequests.count == 2)
    }
}
