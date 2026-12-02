import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #63: a request that brings its own `Authorization` header keeps it,
/// and the user's session token is never sent in its place.
@Suite("Requests with their own Authorization header")
struct ExplicitAuthorizationTests {

    private struct PartnerEndpoint: Endpoint {
        var path: String { "/partner" }
        var method: HTTPMethod { .get }
        var headers: [String: String]? { ["authorization": "Basic cGFydG5lcjpzZWNyZXQ="] }
    }

    /// A session that answers every request with a user, recording what was sent.
    private func recordingSession() -> MockURLSession {
        let session = MockURLSession()
        session.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (Data(#"{"id": 1, "name": "Test"}"#.utf8), response)
        }
        return session
    }

    private func authorizedClient(_ session: MockURLSession, baseURL: URL? = nil) -> URLSessionNetworkClient {
        // `allowedHosts` left unset, as `withDefaultInterceptors` does: any HTTPS host may get the token.
        let auth = AuthInterceptor(storage: MemoryTokenStorage(accessToken: "session-token"))
        guard let baseURL else {
            return URLSessionNetworkClient(session: session, requestInterceptors: [auth])
        }
        return URLSessionNetworkClient(baseURL: baseURL, session: session, requestInterceptors: [auth])
    }

    @Test("authorize(_:) keeps its token instead of the session token")
    func authorizeKeepsItsToken() async throws {
        let session = recordingSession()
        let client = authorizedClient(session, baseURL: URL(string: "https://api.test.com")!)

        let _: TestUserResponse = try await client.request(RequestBuilder.get("/upload").authorize("one-time-upload-token"))

        #expect(session.capturedRequests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer one-time-upload-token")
    }

    @Test("An endpoint's own Authorization header is kept, whatever its case")
    func endpointHeaderIsKept() async throws {
        let session = recordingSession()
        let client = authorizedClient(session, baseURL: URL(string: "https://api.test.com")!)

        let _: TestUserResponse = try await client.request(PartnerEndpoint())

        #expect(session.capturedRequests.first?.value(forHTTPHeaderField: "Authorization") == "Basic cGFydG5lcjpzZWNyZXQ=")
    }

    @Test("The session token never reaches another host when the request has its own credentials")
    func sessionTokenNeverReachesThirdParty() async throws {
        let session = recordingSession()
        let client = authorizedClient(session)

        let _: TestUserResponse = try await client.request(
            RequestBuilder.get("/v1/items").authorize("partner-key", scheme: "Token"),
            baseUrl: "https://partner.example.com"
        )

        let sent = try #require(session.capturedRequests.first)
        #expect(sent.url?.host == "partner.example.com")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Token partner-key")
    }

    @Test("A 401 on a request with its own credentials doesn't refresh the session")
    func ownCredentialsDoNotTriggerRefresh() async {
        let storage = MemoryTokenStorage(accessToken: "session-token", refreshToken: "refresh")
        let handler = ScriptedRefreshHandler { _ in TokenPair(accessToken: "fresh") }
        let client = makeRefreshingClient(server: TokenCheckingServer(validTokens: ["fresh"]), storage: storage, handler: handler)

        let outcome: Result<TestUserResponse, Error>
        do {
            outcome = .success(try await client.request(RequestBuilder.get("/partner").authorize("wrong"), baseUrl: "https://api.test.com"))
        } catch {
            outcome = .failure(error)
        }

        #expect(outcome.isUnauthorized)
        #expect(handler.refreshCount == 0)
        #expect(storage.currentToken == "session-token")
    }

    @Test("Other requests still get the session token, and the internal marker is never sent")
    func otherRequestsAreUnchanged() async throws {
        let session = recordingSession()
        let client = authorizedClient(session, baseURL: URL(string: "https://api.test.com")!)

        let _: TestUserResponse = try await client.request(RequestBuilder.get("/me"))
        let _: TestUserResponse = try await client.request(RequestBuilder.get("/upload").authorize("one-time-upload-token"))

        #expect(session.capturedRequests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer session-token")
        #expect(session.capturedRequests.allSatisfy { $0.value(forHTTPHeaderField: AuthInterceptor.skipAuthenticationHeader) == nil })
    }
}
