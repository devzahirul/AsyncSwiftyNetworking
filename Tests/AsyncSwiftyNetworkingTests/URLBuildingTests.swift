import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #18: how base URLs, paths and query items combine.
@Suite("URL building")
struct URLBuildingTests {

    struct Case: CustomTestStringConvertible, Sendable {
        let baseURL: String
        let endpoint: RequestBuilder
        let expected: String
        var testDescription: String { "\(baseURL) + \(endpoint.path) -> \(expected)" }
    }

    private func sentURL(_ endpoint: Endpoint, baseURL: String) async throws -> String {
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 1, name: "Test", email: nil))
        let client = URLSessionNetworkClient(session: session)
        let _: TestUserResponse = try await client.request(endpoint, baseUrl: baseURL)
        return try #require(session.capturedRequests.first?.url?.absoluteString)
    }

    static let cases: [Case] = [
        // Slashes between base path and endpoint path
        Case(baseURL: "https://api.test.com", endpoint: .get("/users"), expected: "https://api.test.com/users"),
        Case(baseURL: "https://api.test.com/v1/", endpoint: .get("/users"), expected: "https://api.test.com/v1/users"),
        Case(baseURL: "https://api.test.com/v1", endpoint: .get("users"), expected: "https://api.test.com/v1/users"),
        Case(baseURL: "https://api.test.com/v1/", endpoint: .get("users"), expected: "https://api.test.com/v1/users"),
        // No query items means no "?"
        Case(baseURL: "https://api.test.com", endpoint: .get("/users"), expected: "https://api.test.com/users"),
        // The base URL's query is kept and comes first
        Case(baseURL: "https://api.test.com?api_key=k", endpoint: .get("/movies").query("page", "2"),
             expected: "https://api.test.com/movies?api_key=k&page=2"),
        Case(baseURL: "https://api.test.com/v1?api_key=k", endpoint: .get("/movies"),
             expected: "https://api.test.com/v1/movies?api_key=k"),
        // A query written into the path becomes query items
        Case(baseURL: "https://api.test.com", endpoint: .get("/search?q=swift"),
             expected: "https://api.test.com/search?q=swift"),
        Case(baseURL: "https://api.test.com", endpoint: .get("/search?q=swift").query("page", "2"),
             expected: "https://api.test.com/search?q=swift&page=2"),
        // "+" must be encoded, or servers read it as a space
        Case(baseURL: "https://api.test.com", endpoint: .get("/search").query("q", "C++"),
             expected: "https://api.test.com/search?q=C%2B%2B"),
        Case(baseURL: "https://api.test.com", endpoint: .get("/users").query("phone", "+8801700000000"),
             expected: "https://api.test.com/users?phone=%2B8801700000000"),
        Case(baseURL: "https://api.test.com", endpoint: .get("/search").query("q", "hello world"),
             expected: "https://api.test.com/search?q=hello%20world"),
    ]

    @Test("Base URL, path and query items combine correctly", arguments: cases)
    func combines(_ testCase: Case) async throws {
        #expect(try await sentURL(testCase.endpoint, baseURL: testCase.baseURL) == testCase.expected)
    }

    @Test("Pagination parameters are appended without breaking the encoding")
    func paginationKeepsEncoding() async throws {
        let session = MockURLSession()
        session.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (Data(#"{"data": [], "page": 1, "total_pages": 1, "total": 0}"#.utf8), response)
        }
        let client = URLSessionNetworkClient(session: session)
        let _: PaginatedResponse<TestUserResponse> = try await client.requestPaginated(
            RequestBuilder.get("/search").query("q", "C++"),
            baseUrl: "https://api.test.com/v1/",
            pagination: PaginationParams(page: 3, pageSize: 10)
        )
        let url = try #require(session.capturedRequests.first?.url?.absoluteString)
        #expect(url == "https://api.test.com/v1/search?q=C%2B%2B&page=3&per_page=10")
    }
}
