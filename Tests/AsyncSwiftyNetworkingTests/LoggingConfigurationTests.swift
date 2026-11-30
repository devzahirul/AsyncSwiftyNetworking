import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #2: per-endpoint logging settings must be honoured
/// even when the client only sees the endpoint as `any Endpoint`.
@Suite("Per-request logging configuration")
struct LoggingConfigurationTests {

    /// An endpoint that opts out of logging, the way the README tells users to.
    private struct SensitiveEndpoint: Endpoint {
        var path: String { "/login" }
        var method: HTTPMethod { .post }
        var loggingEnabled: Bool { false }
    }

    /// An endpoint that asks for a lower log level.
    private struct QuietEndpoint: Endpoint {
        var path: String { "/orders" }
        var method: HTTPMethod { .get }
        var logLevel: LogLevel { .basic }
    }

    /// The request as the interceptors (and so `LoggingInterceptor`) see it.
    private func sentRequest(for endpoint: Endpoint) async throws -> URLRequest {
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 1, name: "Test", email: nil))
        let recorder = MockRequestInterceptor()
        let client = URLSessionNetworkClient(session: session, requestInterceptors: [recorder])
        let _: TestUserResponse = try await client.request(endpoint, baseUrl: "https://api.test.com")
        return try #require(recorder.interceptedRequests.first)
    }

    // MARK: - Endpoint protocol

    @Test("An endpoint's loggingEnabled override is honoured through `any Endpoint`")
    func loggingOverrideThroughExistential() {
        let endpoint: any Endpoint = SensitiveEndpoint()
        #expect(endpoint.loggingEnabled == false)
    }

    @Test("An endpoint's logLevel override is honoured through `any Endpoint`")
    func logLevelOverrideThroughExistential() {
        let endpoint: any Endpoint = QuietEndpoint()
        #expect(endpoint.logLevel == .basic)
    }

    @Test("Endpoints that don't override anything keep the defaults")
    func defaultsAreUnchanged() {
        let endpoint: any Endpoint = TestEndpoint.getUsers
        #expect(endpoint.loggingEnabled == true)
        #expect(endpoint.logLevel == .verbose)
    }

    @Test("AuthEndpoint never allows logging")
    func authEndpointOptsOut() {
        let endpoint: any Endpoint = AuthEndpoint.login(request: LoginRequest(mobile: "1", password: "secret"))
        #expect(endpoint.loggingEnabled == false)
    }

    // MARK: - Client

    @Test("Client marks an opted-out endpoint's request as not loggable")
    func clientHonoursOptOut() async throws {
        let request = try await sentRequest(for: SensitiveEndpoint())
        #expect(request.value(forHTTPHeaderField: LoggingInterceptor.loggingEnabledHeader) == "false")
        #expect(request.value(forHTTPHeaderField: LoggingInterceptor.logLevelHeader) == nil)
    }

    @Test("Client passes an endpoint's log level to the logger")
    func clientHonoursLogLevel() async throws {
        let request = try await sentRequest(for: QuietEndpoint())
        #expect(request.value(forHTTPHeaderField: LoggingInterceptor.logLevelHeader) == "basic")
    }

    // MARK: - RequestBuilder

    @Test("RequestBuilder.noLogging() turns logging off")
    func builderNoLogging() async throws {
        let request = try await sentRequest(for: RequestBuilder.post("/login").noLogging())
        #expect(request.value(forHTTPHeaderField: LoggingInterceptor.loggingEnabledHeader) == "false")
    }

    @Test("RequestBuilder.logLevel(_:) sets the level")
    func builderLogLevel() async throws {
        let request = try await sentRequest(for: RequestBuilder.get("/orders").logLevel(.basic))
        #expect(request.value(forHTTPHeaderField: LoggingInterceptor.logLevelHeader) == "basic")
    }

    @Test("Logging settings survive later builder calls")
    func builderKeepsLoggingSettingsThroughChain() {
        let builder = RequestBuilder.post("/login")
            .noLogging()
            .logLevel(.basic)
            .header("X-Trace", "1")
            .query("a", "b")
            .body(Data("x".utf8))
            .timeout(5)

        #expect(builder.loggingEnabled == false)
        #expect(builder.logLevel == .basic)
        #expect(builder.headers?["X-Trace"] == "1")
        #expect(builder.queryItems == [URLQueryItem(name: "a", value: "b")])
        #expect(builder.body == Data("x".utf8))
        #expect(builder.timeoutInterval == 5)
        #expect(builder.headers?["Content-Type"] == "application/json")
    }

    // MARK: - Internal headers (issue #4)

    @Test("Internal logging headers are never sent to the server")
    func internalHeadersAreNotSent() async throws {
        for endpoint in [SensitiveEndpoint() as Endpoint, QuietEndpoint(), TestEndpoint.getUsers] {
            let session = MockURLSession()
            session.mockSuccess(TestUserResponse(id: 1, name: "Test", email: nil))
            let client = URLSessionNetworkClient(session: session)
            let _: TestUserResponse = try await client.request(endpoint, baseUrl: "https://api.test.com")

            let sent = try #require(session.capturedRequests.first)
            #expect(sent.value(forHTTPHeaderField: LoggingInterceptor.loggingEnabledHeader) == nil)
            #expect(sent.value(forHTTPHeaderField: LoggingInterceptor.logLevelHeader) == nil)
            #expect(sent.value(forHTTPHeaderField: "Accept") == "application/json")
        }
    }
}
