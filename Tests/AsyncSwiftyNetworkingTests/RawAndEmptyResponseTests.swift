import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Tests for `send(_:)` (no result) and `data(_:)` (raw bytes), added for issue #56.
@Suite("send(_:) without a result, and data(_:)")
struct RawAndEmptyResponseTests {

    private func session(status: Int = 200, body: Data = Data(), contentType: String? = nil) -> MockURLSession {
        let session = MockURLSession()
        session.requestHandler = { request in
            let url = try #require(request.url)
            let headers = contentType.map { ["Content-Type": $0] }
            return (body, HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!)
        }
        return session
    }

    private func client(_ session: MockURLSession, interceptors: [RequestInterceptor] = []) -> URLSessionNetworkClient {
        URLSessionNetworkClient(baseURL: URL(string: "https://api.test.com")!, session: session, requestInterceptors: interceptors)
    }

    @Test("send(_:) accepts a 204 with no body")
    func sendAcceptsNoContent() async throws {
        try await client(session(status: 204)).send(.delete("/sessions/current"))
    }

    @Test("send(_:) ignores a body it doesn't need")
    func sendIgnoresTheBody() async throws {
        try await client(session(body: SendBodyTypesTests.json)).send(.post("/events"))
    }

    @Test("send(_:) still reports a failed status")
    func sendChecksTheStatus() async {
        await #expect(throws: NetworkError.serverError(statusCode: 500, message: nil, data: Data())) {
            try await client(session(status: 500)).send(.delete("/sessions/current"))
        }
    }

    @Test("data(_:) returns the raw bytes and the response")
    func dataReturnsRawBytes() async throws {
        let (body, response) = try await client(session(body: SendBodyTypesTests.pdf, contentType: "application/pdf"))
            .data(.get("/invoices/42.pdf"))

        #expect(body == SendBodyTypesTests.pdf)
        #expect(response.statusCode == 200)
        #expect(response.value(forHTTPHeaderField: "Content-Type") == "application/pdf")
    }

    @Test("data(_:) goes through interceptors and status checks")
    func dataUsesThePipeline() async {
        let recorded = session(status: 404)
        let auth = AuthInterceptor(storage: MemoryTokenStorage(accessToken: "token"))

        await #expect(throws: NetworkError.notFound) {
            _ = try await client(recorded, interceptors: [auth]).data(.get("/missing"))
        }
        #expect(recorded.capturedRequests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer token")
    }

    @Test("Both work with a per-call base URL")
    func perCallBaseURL() async throws {
        let client = URLSessionNetworkClient(session: session(body: SendBodyTypesTests.pdf))

        try await client.send(.delete("/x"), baseUrl: "https://api.test.com")
        let (body, _) = try await client.data(.get("/file"), baseUrl: "https://api.test.com")

        #expect(body == SendBodyTypesTests.pdf)
    }

    @Test("Without a base URL, they fail instead of guessing")
    func missingBaseURL() async {
        let client = URLSessionNetworkClient(session: session())

        await #expect(throws: NetworkError.invalidURL) { try await client.send(.delete("/x")) }
        await #expect(throws: NetworkError.invalidURL) { _ = try await client.data(.get("/x")) }
    }
}
