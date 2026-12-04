import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for #93: header names are case-insensitive in HTTP, so a header set in one
/// spelling must replace any other spelling of it, and the value sent must not depend on
/// dictionary order.
@Suite("Header names differing only in case")
struct HeaderCaseTests {

    private let baseURL = URL(string: "https://api.test.com")!

    private func send(_ endpoint: Endpoint) async throws -> URLRequest {
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 1, name: "Test", email: nil))
        let client = URLSessionNetworkClient(baseURL: baseURL, session: session)
        let _: TestUserResponse = try await client.request(endpoint, baseUrl: baseURL.absoluteString)
        return try #require(session.capturedRequests.first)
    }

    private func names(_ builder: RequestBuilder, matching name: String) -> [String] {
        (builder.headers ?? [:]).keys.filter { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    @Test("A lowercase header replaces the default Content-Type instead of competing with it")
    func lowercaseReplacesDefault() async throws {
        let builder = RequestBuilder.post("/x").header("content-type", "application/xml")

        #expect(names(builder, matching: "Content-Type") == ["content-type"])
        // Sent many times, because which of two competing spellings won depended on hashing.
        for _ in 0..<50 {
            let sent = try await send(RequestBuilder.post("/x").header("content-type", "application/xml"))
            #expect(sent.value(forHTTPHeaderField: "Content-Type") == "application/xml")
        }
    }

    @Test("The last spelling set wins, as with URLRequest")
    func lastSpellingWins() async throws {
        let builder = RequestBuilder.post("/x")
            .header("content-type", "application/json")
            .formURLEncoded()
            .header("X-Request-ID", "1")
            .header("x-request-id", "2")

        #expect(names(builder, matching: "Content-Type") == ["Content-Type"])
        #expect(builder.headers?["Content-Type"] == "application/x-www-form-urlencoded")
        #expect(names(builder, matching: "X-Request-ID") == ["x-request-id"])
        for _ in 0..<50 {
            let sent = try await send(builder)
            #expect(sent.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
            #expect(sent.value(forHTTPHeaderField: "X-Request-ID") == "2")
        }
    }

    @Test("headers(_:) replaces other spellings too")
    func headersReplacesOtherSpellings() {
        let builder = RequestBuilder.get("/x").headers(["accept": "text/csv", "x-trace": "a"])

        #expect(names(builder, matching: "Accept") == ["accept"])
        #expect(builder.headers?["accept"] == "text/csv")
    }

    @Test("headers(_:) given two spellings of one name keeps one of them, the same every time")
    func headersWithBothSpellingsIsDeterministic() {
        let results = Set((0..<50).map { _ in
            RequestBuilder.get("/x").headers(["X-Mode": "upper", "x-mode": "lower"]).headers?
                .filter { $0.key.caseInsensitiveCompare("X-Mode") == .orderedSame }
        })

        #expect(results.count == 1)
        #expect(results.first??.count == 1)
    }

    private struct BothSpellings: Endpoint {
        var path: String { "/x" }
        var method: HTTPMethod { .get }
        var headers: [String: String]? { ["Accept": "application/json", "accept": "text/csv"] }
    }

    @Test("An endpoint whose headers have two spellings of one name sends the same value every time")
    func customEndpointIsDeterministic() async throws {
        var sent = Set<String>()
        for _ in 0..<50 {
            sent.insert(try await send(BothSpellings()).value(forHTTPHeaderField: "Accept") ?? "nil")
        }
        // Headers are applied in sorted order, so the spelling that sorts last wins.
        #expect(sent == ["text/csv"])
    }

    @Test("A lowercase authorization header still counts as the endpoint's own credentials")
    func lowercaseAuthorizationIsOwnCredentials() async throws {
        let sent = try await send(RequestBuilder.get("/x").header("authorization", "Basic abc"))
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Basic abc")
    }
}
