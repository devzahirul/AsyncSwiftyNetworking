import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issues #15 (empty bodies) and #16 (snake_case keys).
@Suite("Response decoding")
struct ResponseDecodingTests {

    private func session(status: Int, body: String) -> MockURLSession {
        let session = MockURLSession()
        session.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (Data(body.utf8), response)
        }
        return session
    }

    private func client(status: Int, body: String) -> URLSessionNetworkClient {
        .quick(baseURL: "https://api.test.com", session: session(status: status, body: body))
    }

    // MARK: - #15: requests without a response body

    @Test("requestVoid succeeds on 204 No Content", arguments: [204, 205])
    func requestVoidAcceptsNoContent(status: Int) async throws {
        try await client(status: status, body: "").requestVoid(RequestBuilder.delete("/users/1"))
    }

    @Test("requestVoid succeeds on 200 with an empty body")
    func requestVoidAcceptsEmptyOK() async throws {
        try await client(status: 200, body: "").requestVoid(RequestBuilder.put("/users/1"))
    }

    @Test("requestVoid ignores a body it doesn't need")
    func requestVoidIgnoresBody() async throws {
        try await client(status: 200, body: #"{"ok": true}"#).requestVoid(RequestBuilder.post("/ping"))
    }

    @Test("requestVoid still reports HTTP errors")
    func requestVoidReportsErrors() async throws {
        await #expect(throws: NetworkError.notFound) {
            try await client(status: 404, body: "").requestVoid(RequestBuilder.delete("/users/1"))
        }
    }

    @Test("requestData returns the raw body")
    func requestDataReturnsRawBytes() async throws {
        let data = try await client(status: 200, body: "plain text").requestData(RequestBuilder.get("/file"))
        #expect(data == Data("plain text".utf8))
    }

    // MARK: - #16: snake_case keys

    @Test("Paginated responses decode with the client's default snake_case decoder")
    func paginatedResponseThroughClient() async throws {
        let body = #"{"data": [{"id": 1, "name": "Ann"}], "page": 2, "total_pages": 5, "total": 41}"#
        let page: PaginatedResponse<TestUserResponse> = try await client(status: 200, body: body)
            .requestPaginated(RequestBuilder.get("/users"), pagination: PaginationParams(page: 2))

        #expect(page.data.map(\.name) == ["Ann"])
        #expect(page.page == 2)
        #expect(page.totalPages == 5)
        #expect(page.totalItems == 41)
        #expect(page.hasNextPage)
    }

    @Test("Paginated responses decode with a plain JSONDecoder, in snake_case or camelCase")
    func paginatedResponseWithPlainDecoder() throws {
        let snake = #"{"data": [], "page": 1, "total_pages": 3, "total": 30}"#
        let camel = #"{"data": [], "page": 1, "totalPages": 3, "totalItems": 30}"#
        for json in [snake, camel] {
            let page = try JSONDecoder().decode(PaginatedResponse<Int>.self, from: Data(json.utf8))
            #expect(page.totalPages == 3)
            #expect(page.totalItems == 30)
        }
    }

    @Test("A missing pagination field is still a decoding error")
    func paginatedResponseMissingField() {
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(PaginatedResponse<Int>.self, from: Data(#"{"data": [], "page": 1}"#.utf8))
        }
    }

    @Test("AuthResponse decodes with the client's default snake_case decoder")
    func authResponseWithDefaultDecoder() throws {
        let json = #"{"access_token": "abc", "user_id": "42", "email": "a@b.c"}"#
        let response = try URLSessionNetworkClient.defaultDecoder.decode(AuthResponse.self, from: Data(json.utf8))
        #expect(response.token == "abc")
        #expect(response.userId == "42")
        #expect(response.userEmail == "a@b.c")
    }
}
