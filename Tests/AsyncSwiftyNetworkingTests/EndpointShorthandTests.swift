import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// The README's `.get("/path")` style must compile wherever an `Endpoint` is expected.
@Suite("Endpoint shorthand")
struct EndpointShorthandTests {

    private struct Item: Decodable { let id: Int }

    private func client(_ session: MockURLSession) -> URLSessionNetworkClient {
        session.requestHandler = { request in
            (Data(#"{"id": 1}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        return URLSessionNetworkClient(baseURL: URL(string: "https://api.test.com")!, session: session)
    }

    @Test("Each HTTP method works as shorthand with send")
    func methodsWithSend() async throws {
        let session = MockURLSession()
        let client = client(session)

        let _: Item = try await client.send(.get("/items"))
        let _: Item = try await client.send(.post("/items").body(["name": "a"]))
        let _: Item = try await client.send(.put("/items/1"))
        let _: Item = try await client.send(.patch("/items/1"))
        let _: Item = try await client.send(.delete("/items/1"))

        #expect(session.capturedRequests.map(\.httpMethod) == ["GET", "POST", "PUT", "PATCH", "DELETE"])
    }

    @Test("Shorthand chains with builder methods and works with request and requestVoid")
    func chainsAndOtherAPIs() async throws {
        let session = MockURLSession()
        let client = client(session)

        let _: TestUserResponse? = try? await client.request(.get("/me").query("expand", "team"))
        try await client.requestVoid(.delete("/sessions/current"))

        #expect(session.capturedRequests.first?.url?.absoluteString == "https://api.test.com/me?expand=team")
        #expect(session.capturedRequests.last?.httpMethod == "DELETE")
    }

    @Test("RequestBuilder's own factories still work")
    func explicitFactories() {
        #expect(RequestBuilder.get("/a").method == .get)
        #expect(RequestBuilder.post("/a").method == .post)
    }
}
