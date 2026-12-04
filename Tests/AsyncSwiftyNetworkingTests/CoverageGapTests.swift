import Testing
import Foundation
#if canImport(Combine)
import Combine
#endif
@testable import AsyncSwiftyNetworking

/// Tests for behaviour the coverage gate (#92) showed no test checked.
@Suite("Behaviour without earlier tests")
struct CoverageGapTests {

    private let baseURL = URL(string: "https://api.test.com")!

    // MARK: - Requests

    @Test("An empty endpoint path requests the base URL itself")
    func emptyPathUsesBaseURL() async throws {
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 1, name: "Test", email: nil))
        let client = URLSessionNetworkClient(baseURL: baseURL, session: session)

        let _: TestUserResponse = try await client.request(RequestBuilder.get(""))

        #expect(session.capturedRequests.first?.url?.absoluteString == "https://api.test.com")
    }

    @Test("A response that isn't HTTP is reported as unknown")
    func nonHTTPResponse() async {
        let session = MockURLSession()
        session.requestHandler = { request in
            (Data("{}".utf8), URLResponse(url: try #require(request.url), mimeType: nil, expectedContentLength: 2, textEncodingName: nil))
        }
        let client = URLSessionNetworkClient(baseURL: baseURL, session: session)

        await #expect(throws: NetworkError.unknown) {
            let _: TestUserResponse = try await client.request(RequestBuilder.get("/me"))
        }
    }

    @Test("Pagination items follow the endpoint's own query items")
    func paginationQueryOrder() async throws {
        let session = MockURLSession()
        session.requestHandler = { request in
            let body = #"{"data": [], "page": 2, "total_pages": 2, "total": 0}"#
            return (Data(body.utf8), HTTPURLResponse(url: try #require(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let client = URLSessionNetworkClient(session: session)

        let _: PaginatedResponse<TestUserResponse> = try await client.requestPaginated(
            RequestBuilder.get("/users?sort=name").query("q", "a+b"),
            baseUrl: "https://api.test.com/v1?key=k",
            pagination: PaginationParams(page: 2, pageSize: 5)
        )

        #expect(session.capturedRequests.first?.url?.absoluteString
            == "https://api.test.com/v1/users?key=k&sort=name&q=a%2Bb&page=2&per_page=5")
    }

    @Test("Errors other than network errors aren't retried")
    func otherErrorsNotRetried() {
        struct AppError: Error {}
        #expect(!RetryPolicy.exponentialBackoff(maxRetries: 3, baseDelay: 1).shouldRetry(for: AppError()))
    }

    /// A client that only implements what `NetworkClient` requires without a default.
    private struct MinimalClient: NetworkClient {
        func request<T: HTTPResponseDecodable>(_ endpoint: Endpoint, baseUrl: String) async throws -> T {
            throw NetworkError.unknown
        }

        func requestPaginated<T: Decodable>(
            _ endpoint: Endpoint, baseUrl: String, pagination: PaginationParams
        ) async throws -> PaginatedResponse<T> {
            throw NetworkError.unknown
        }

        func upload<T: HTTPResponseDecodable>(_ endpoint: Endpoint, baseUrl: String, formData: MultipartFormData) async throws -> T {
            throw NetworkError.unknown
        }
    }

    @Test("requestWithMetadata's default implementation says it isn't supported")
    func defaultRequestWithMetadata() async {
        await #expect(throws: NetworkError.underlying("Not implemented for this client type")) {
            let _: NetworkResult<TestUserResponse> = try await MinimalClient().requestWithMetadata(
                RequestBuilder.get("/me"), baseUrl: "https://api.test.com"
            )
        }
    }

    // MARK: - Error bodies

    private func message(_ json: String) throws -> String? {
        try JSONDecoder().decode(APIErrorResponse.self, from: Data(json.utf8)).combinedMessage
    }

    @Test("Field errors are listed by field, in name order, skipping empty ones")
    func fieldErrors() throws {
        let json = #"{"message": "Invalid", "errors": {"name": ["is required"], "email": ["is taken", "is invalid"], "age": []}}"#
        #expect(try message(json) == "Invalid\nemail: is taken is invalid\nname: is required")
    }

    @Test("Details are listed by key, with a value when there is one")
    func details() throws {
        #expect(try message(#"{"details": {"retry": "later", "trace": ""}}"#) == "retry: later\ntrace")
    }

    @Test("A body with nothing to show has no message")
    func emptyBody() throws {
        #expect(try message(#"{"message": "", "errors": {}, "details": {}}"#) == nil)
    }

    // MARK: - Coding keys

    @Test("FlexibleCodingKey accepts any string key and no integer key")
    func flexibleCodingKey() {
        #expect(FlexibleCodingKey(stringValue: "total_pages")?.stringValue == "total_pages")
        #expect(FlexibleCodingKey(intValue: 0) == nil)
    }

    // MARK: - DI container

    private struct FixedToken: TokenProvider {
        let accessToken: String?
    }

    @Test("A token provider can be set and read")
    func tokenProvider() {
        let container = DI()
        #expect(container.tokenProvider == nil)

        container.tokenProvider = FixedToken(accessToken: "abc")

        #expect(container.tokenProvider?.accessToken == "abc")
    }

    private final class ScreenModel: ObservableObject {}

    @Test("clearViewModel(key:) removes one cached view model")
    func clearOneViewModel() {
        let container = DI()
        let first = container.viewModel(key: "profile") { ScreenModel() }
        let other = container.viewModel(key: "settings") { ScreenModel() }

        container.clearViewModel(key: "profile")

        #expect(container.viewModel(key: "profile") { ScreenModel() } !== first)
        #expect(container.viewModel(key: "settings") { ScreenModel() } === other)
    }

    @Test("clearViewModels(withPrefix:) removes the view models whose key starts with it")
    func clearViewModelsByPrefix() {
        let container = DI()
        let profile1 = container.viewModel(key: "profile.1") { ScreenModel() }
        let profile2 = container.viewModel(key: "profile.2") { ScreenModel() }
        let settings = container.viewModel(key: "settings") { ScreenModel() }

        container.clearViewModels(withPrefix: "profile.")

        #expect(container.viewModel(key: "profile.1") { ScreenModel() } !== profile1)
        #expect(container.viewModel(key: "profile.2") { ScreenModel() } !== profile2)
        #expect(container.viewModel(key: "settings") { ScreenModel() } === settings)
    }
}
