import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Tests for issue #23: `send` decodes any `Decodable`, without `HTTPResponseDecodable`.
@Suite("Decoding any Decodable with send")
struct SendDecodableTests {

    /// A plain model with no `statusCode` property and no protocol conformance beyond Decodable.
    private struct User: Decodable, Equatable {
        let id: Int
        let fullName: String
    }

    private func client(status: Int = 200, body: String) -> URLSessionNetworkClient {
        let session = MockURLSession()
        session.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (Data(body.utf8), response)
        }
        return URLSessionNetworkClient(baseURL: URL(string: "https://api.test.com")!, session: session)
    }

    @Test("A plain Decodable model, using the default snake_case decoding")
    func plainModel() async throws {
        let user: User = try await client(body: #"{"id": 1, "full_name": "Ann Lee"}"#).send(RequestBuilder.get("/me"))
        #expect(user == User(id: 1, fullName: "Ann Lee"))
    }

    @Test("A top-level array, without the ArrayResponse wrapper")
    func array() async throws {
        let users = try await client(body: #"[{"id": 1, "full_name": "A"}, {"id": 2, "full_name": "B"}]"#)
            .send(RequestBuilder.get("/users"), as: [User].self)
        #expect(users.map(\.id) == [1, 2])
    }

    @Test("Scalar values")
    func scalars() async throws {
        let count: Int = try await client(body: "42").send(RequestBuilder.get("/count"))
        let name: String = try await client(body: #""ok""#).send(RequestBuilder.get("/status"))
        #expect(count == 42)
        #expect(name == "ok")
    }

    @Test("An explicit base URL")
    func explicitBaseURL() async throws {
        let session = MockURLSession()
        session.requestHandler = { request in
            (Data("[]".utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let client = URLSessionNetworkClient(session: session)
        let users: [User] = try await client.send(RequestBuilder.get("/users"), baseUrl: "https://other.test.com")
        #expect(users.isEmpty)
        #expect(session.capturedRequests.first?.url?.host == "other.test.com")
    }

    @Test("HTTP errors and bad bodies are reported as before")
    func errors() async throws {
        await #expect(throws: NetworkError.notFound) {
            let _: User = try await client(status: 404, body: "").send(RequestBuilder.get("/me"))
        }
        do {
            let _: User = try await client(body: "not json").send(RequestBuilder.get("/me"))
            Issue.record("Expected a decoding error")
        } catch NetworkError.decodingError {
            // Expected
        }
    }
}
