import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Tests for public APIs that no test ran before (issue #87). Each checks what is sent and what
/// the caller gets back, not just that the code runs.
@Suite("Public APIs without earlier tests")
struct PublicAPICoverageTests {

    private let baseURL = URL(string: "https://api.test.com")!

    private func session(status: Int = 200, body: String = #"{"id": 1, "name": "Test"}"#) -> MockURLSession {
        let session = MockURLSession()
        session.requestHandler = { request in
            let url = try #require(request.url)
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (Data(body.utf8), response)
        }
        return session
    }

    // MARK: - Multipart upload

    @Test("upload sends the multipart body with its boundary and decodes the reply")
    func uploadSendsMultipartBody() async throws {
        let session = session()
        let client = URLSessionNetworkClient(baseURL: baseURL, session: session)
        let form = MultipartFormData(boundary: "test-boundary")
        form.addTextField(name: "caption", value: "Hello")
        form.addFile(.init(data: Data("PNGDATA".utf8), name: "photo", fileName: "a.png", mimeType: "image/png"))

        let user: TestUserResponse = try await client.upload(.post("/photos"), formData: form)

        #expect(user.id == 1)
        let sent = try #require(session.capturedRequests.first)
        #expect(sent.httpMethod == "POST")
        #expect(sent.url?.absoluteString == "https://api.test.com/photos")
        #expect(sent.value(forHTTPHeaderField: "Content-Type") == "multipart/form-data; boundary=test-boundary")
        let bodyData = try #require(sent.httpBody)
        let body = try #require(String(bytes: bodyData, encoding: .utf8))
        #expect(body.contains("--test-boundary\r\n"))
        #expect(body.contains(#"name="caption""#) && body.contains("Hello"))
        #expect(body.contains(#"filename="a.png""#) && body.contains("Content-Type: image/png") && body.contains("PNGDATA"))
        #expect(body.hasSuffix("--test-boundary--\r\n"))
    }

    @Test("upload's multipart Content-Type replaces one the endpoint set, since the boundary must match")
    func uploadContentTypeWinsOverEndpointHeader() async throws {
        let session = session()
        let client = URLSessionNetworkClient(baseURL: baseURL, session: session)
        let form = MultipartFormData(boundary: "b")

        let _: TestUserResponse = try await client.upload(.post("/photos").header("Content-Type", "application/json"), formData: form)

        #expect(session.capturedRequests.first?.value(forHTTPHeaderField: "Content-Type") == "multipart/form-data; boundary=b")
    }

    @Test("upload reports the server's error status")
    func uploadReportsServerError() async {
        let client = URLSessionNetworkClient(baseURL: baseURL, session: session(status: 422, body: "{}"))

        do {
            let _: TestUserResponse = try await client.upload(.post("/photos"), formData: MultipartFormData())
            Issue.record("expected the 422 to be thrown")
        } catch let NetworkError.serverError(statusCode, _, _) {
            #expect(statusCode == 422)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    // MARK: - Calls that need a base URL

    @Test("Calls that use the client's base URL fail with invalidURL when it has none")
    func callsWithoutBaseURLThrowInvalidURL() async {
        let session = session()
        let client = URLSessionNetworkClient(session: session)

        await #expect(throws: NetworkError.invalidURL) {
            let _: PaginatedResponse<TestUserResponse> = try await client.requestPaginated(.get("/users"), pagination: PaginationParams())
        }
        await #expect(throws: NetworkError.invalidURL) {
            let _: TestUserResponse = try await client.upload(.post("/photos"), formData: MultipartFormData())
        }
        await #expect(throws: NetworkError.invalidURL) {
            try await client.requestVoid(.delete("/users/1"))
        }
        await #expect(throws: NetworkError.invalidURL) {
            _ = try await client.requestData(.get("/file"))
        }
        #expect(session.capturedRequests.isEmpty, "nothing should be sent without a base URL")
    }

    @Test("A base URL that can't be parsed fails with invalidURL before anything is sent")
    func unparsableBaseURL() async {
        let session = session()
        let client = URLSessionNetworkClient(session: session)

        await #expect(throws: NetworkError.invalidURL) {
            let _: NetworkResult<TestUserResponse> = try await client.requestWithMetadata(.get("/me"), baseUrl: "https://exa mple.com")
        }
        #expect(session.capturedRequests.isEmpty)
    }

    @Test("A path starting with // under a base URL without a host fails with invalidURL")
    func doubleSlashPathWithoutHost() async {
        let session = session()
        let client = URLSessionNetworkClient(session: session)

        await #expect(throws: NetworkError.invalidURL) {
            let _: TestUserResponse = try await client.request(.get("//other.example/x"), baseUrl: "app:")
        }
        #expect(session.capturedRequests.isEmpty)
    }

    // MARK: - Token refresh retry limit

    /// Reports every response as "the token was refreshed, retry", as a broken refresh setup might.
    private struct AlwaysRefreshedInterceptor: ResponseInterceptor {
        func intercept(_ response: HTTPURLResponse, data: Data) async throws -> Data {
            throw RefreshTokenError.tokenRefreshed
        }
    }

    @Test("A request is retried once after a token refresh, never in a loop")
    func refreshRetryIsLimited() async {
        let session = session()
        let client = URLSessionNetworkClient(baseURL: baseURL, session: session, responseInterceptors: [AlwaysRefreshedInterceptor()])

        await #expect(throws: NetworkError.unauthorized) {
            let _: TestUserResponse = try await client.request(RequestBuilder.get("/me"))
        }
        #expect(session.capturedRequests.count == 2, "the original request and one retry")
        #expect(session.capturedRequests.allSatisfy { $0.value(forHTTPHeaderField: RefreshTokenInterceptor.refreshRetryHeader) == nil },
                "the internal retry marker must not be sent")
    }

    // MARK: - RequestBuilder modifiers, as sent

    @Test("headers(_:) adds several headers, keeping earlier ones and replacing a repeated name")
    func headersMergesAndReplaces() async throws {
        let session = session()
        let client = URLSessionNetworkClient(baseURL: baseURL, session: session)
        let endpoint = RequestBuilder.get("/me")
            .header("X-Trace", "1")
            .header("X-Client", "old")
            .headers(["X-Client": "new", "X-Feature": "beta"])

        let _: TestUserResponse = try await client.request(endpoint)

        let sent = try #require(session.capturedRequests.first)
        #expect(sent.value(forHTTPHeaderField: "X-Trace") == "1")
        #expect(sent.value(forHTTPHeaderField: "X-Client") == "new")
        #expect(sent.value(forHTTPHeaderField: "X-Feature") == "beta")
    }

    @Test("acceptLanguage and formURLEncoded set their headers")
    func convenienceHeaders() async throws {
        let session = session()
        let client = URLSessionNetworkClient(baseURL: baseURL, session: session)

        let _: TestUserResponse = try await client.request(
            RequestBuilder.post("/search").acceptLanguage("bn-BD").formURLEncoded().body(Data("q=swift".utf8))
        )

        let sent = try #require(session.capturedRequests.first)
        #expect(sent.value(forHTTPHeaderField: "Accept-Language") == "bn-BD")
        #expect(sent.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(sent.httpBody == Data("q=swift".utf8))
    }

    private struct Signup: Encodable {
        let firstName: String
        let createdAt: Date
    }

    @Test("encoder(_:) set before body(_:) encodes the body")
    func customEncoderIsUsed() throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = .sortedKeys
        let value = Signup(firstName: "Ada", createdAt: Date(timeIntervalSince1970: 100))

        let endpoint = RequestBuilder.post("/signup").encoder(encoder).body(value)

        // Setting the encoder after body(_:) has no effect yet: see issue #95.
        let bodyData = try #require(endpoint.body)
        let json = try #require(String(bytes: bodyData, encoding: .utf8))
        #expect(json == #"{"created_at":100,"first_name":"Ada"}"#)
    }

    // MARK: - requestResult

    private struct InterceptorFailure: LocalizedError {
        var errorDescription: String? { "The device is locked." }
    }

    private struct FailingInterceptor: RequestInterceptor {
        func intercept(_ request: URLRequest) async throws -> URLRequest {
            throw InterceptorFailure()
        }
    }

    @Test("requestResult turns an error that isn't a NetworkError into .underlying, with its message")
    func requestResultWrapsOtherErrors() async {
        let client = URLSessionNetworkClient(baseURL: baseURL, session: session(), requestInterceptors: [FailingInterceptor()])

        let result: Result<TestUserResponse, NetworkError> = await client.requestResult(RequestBuilder.get("/me"))

        #expect(result == .failure(.underlying("The device is locked.")))
    }

    // MARK: - Factories

    @Test("withAuth adds a logging interceptor only when asked")
    func withAuthLoggingOption() {
        let storage = MockTokenStorage()
        let refresh = MockTokenRefreshHandler()

        let logged = URLSessionNetworkClient.withAuth(
            baseURL: "https://api.test.com", tokenStorage: storage, refreshHandler: refresh, logging: true
        )
        let quiet = URLSessionNetworkClient.withAuth(
            baseURL: "https://api.test.com", tokenStorage: storage, refreshHandler: refresh
        )

        #expect(logged.requestInterceptors.contains { $0 is LoggingInterceptor })
        #expect(logged.responseInterceptors.contains { $0 is LoggingInterceptor })
        #expect(!quiet.requestInterceptors.contains { $0 is LoggingInterceptor })
        #expect(!quiet.responseInterceptors.contains { $0 is LoggingInterceptor })
    }
}

// MARK: - NetworkError, every case

@Suite("NetworkError descriptions and classification")
struct NetworkErrorCoverageTests {

    /// A non-deprecated case, with the values its properties should have.
    struct Expected: Sendable {
        let error: NetworkError
        let userMessage: String
        let isClientError: Bool

        init(_ error: NetworkError, _ userMessage: String, _ isClientError: Bool) {
            self.error = error
            self.userMessage = userMessage
            self.isClientError = isClientError
        }
    }

    static let cases: [Expected] = [
        Expected(.invalidURL, "The request could not be completed. Please try again.", false),
        Expected(.decodingError("x"), "We couldn't process the server's response. Please contact support.", false),
        Expected(.serverError(statusCode: 400), "Something went wrong. Please try again.", true),
        Expected(.serverError(statusCode: 422, message: ""), "Something went wrong. Please try again.", true),
        Expected(.serverError(statusCode: 409, message: "Email already used"), "Email already used", true),
        Expected(.serverError(statusCode: 503), "The server is temporarily unavailable. Please try again later.", false),
        Expected(.underlying("x"), "An unexpected error occurred. Please try again.", false),
        Expected(.unknown, "An unknown error occurred. Please try again.", false),
        Expected(.timeout, "The request timed out. Please check your connection and try again.", false),
        Expected(.noConnection, "No internet connection. Please check your network settings.", false),
        Expected(.cancelled, "The request was cancelled.", false),
        Expected(.sslError, "A secure connection could not be established. Please contact support.", false),
        Expected(.rateLimited(retryAfter: 30), "Too many requests. Please wait 30 seconds.", true),
        Expected(.rateLimited(retryAfter: nil), "Too many requests. Please wait a moment before trying again.", true),
        Expected(.unauthorized, "Your session has expired. Please sign in again.", true),
        Expected(.notFound, "The requested item could not be found.", true)
    ]

    @Test("userMessage is the expected text for every case", arguments: cases.indices)
    func userMessages(_ index: Int) {
        let entry = Self.cases[index]
        #expect(entry.error.userMessage == entry.userMessage)
    }

    @Test("isClientError is true only for 4xx responses", arguments: cases.indices)
    func clientErrors(_ index: Int) {
        let entry = Self.cases[index]
        #expect(entry.error.isClientError == entry.isClientError, "\(entry.error)")
    }

    @Test("errorDescription matches localizedDescription for LocalizedError bridging", arguments: cases.indices)
    func errorDescriptionMatchesLocalizedDescription(_ index: Int) {
        let error = Self.cases[index].error
        #expect(error.errorDescription == error.localizedDescription)
        #expect(!error.description.isEmpty)
    }

    @Test("localizedDescription is user-readable, without the type-name prefix", arguments: cases.indices)
    func localizedDescriptions(_ index: Int) {
        let error = Self.cases[index].error
        #expect(!error.localizedDescription.isEmpty, "an empty server message counts as none (#94)")
        #expect(!error.localizedDescription.hasPrefix("NetworkError."))
    }

    @Test("Specific descriptions")
    func specificDescriptions() {
        #expect(NetworkError.unknown.description == "NetworkError.unknown: An unknown error occurred.")
        #expect(NetworkError.unknown.localizedDescription == "An unknown error occurred.")
        #expect(NetworkError.serverError(statusCode: 500).localizedDescription == "Server returned an error with status code: 500")
        #expect(NetworkError.rateLimited(retryAfter: 5).localizedDescription == "Rate limited. Please retry after 5 seconds.")
        #expect(NetworkError.rateLimited(retryAfter: nil).localizedDescription == "Rate limited. Please try again later.")
    }

    @Test("isServerError is true only for 5xx responses")
    func serverErrors() {
        #expect(NetworkError.serverError(statusCode: 500).isServerError)
        #expect(NetworkError.serverError(statusCode: 599).isServerError)
        #expect(!NetworkError.serverError(statusCode: 404).isServerError)
        #expect(!NetworkError.timeout.isServerError)
        #expect(!NetworkError.unauthorized.isServerError)
    }

    @Test("VoidResponse decodes from any JSON, so it can be used with any decoder")
    func voidResponseDecodes() throws {
        let decoded = try JSONDecoder().decode(VoidResponse.self, from: Data(#"{"anything": [1, 2]}"#.utf8))
        #expect(decoded.statusCode == nil)
    }

    @Test("Recovery actions have the expected button titles")
    func recoveryButtonTitles() {
        #expect(NetworkError.decodingError("x").recoveryAction.buttonTitle == "Contact Support")
        #expect(NetworkError.serverError(statusCode: 503).recoveryAction == .retry)
        #expect(NetworkError.rateLimited(retryAfter: nil).recoveryAction == .retry)
        #expect(NetworkError.notFound.recoveryAction.buttonTitle == nil)
    }

    @available(*, deprecated, message: "Checks the deprecated cases, which still exist until 3.0.")
    @Test("The deprecated cases still describe themselves")
    func deprecatedCases() {
        #expect(NetworkError.noData.userMessage == "No data was received. Please try again.")
        #expect(NetworkError.noData.description == "NetworkError.noData: No data was returned from the server.")
        #expect(!NetworkError.noData.isClientError)
        let exhausted = NetworkError.retryExhausted(attempts: 3)
        #expect(exhausted.userMessage == "The request failed after multiple attempts. Please try again later.")
        #expect(exhausted.description == "NetworkError.retryExhausted: Request failed after 3 retry attempts.")
        #expect(exhausted.localizedDescription == "Request failed after 3 retry attempts.")
        #expect(exhausted.recoveryAction == .retry)
    }
}

// MARK: - Log redaction edge cases

@Suite("Log redaction: bodies and URLs it can't parse")
struct LogRedactorEdgeCaseTests {

    private let redactor = LogRedactor(
        redactedHeaders: [], redactedQueryItems: [], redactedBodyKeys: [],
        detectsSensitiveNames: true, maxBodyLength: 2000
    )

    @Test("Binary bodies aren't logged")
    func binaryBody() {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0xFF, 0xFE, 0x00, 0xC3])
        #expect(redactor.bodyText(png, contentType: "image/png") == "(8 bytes of binary data, not logged)")
    }

    @Test("Bodies over the parsing limit aren't logged, whatever they contain")
    func oversizedBody() {
        let size = LogRedactor.maxParsedBodyBytes + 1
        let json = Data(#"{"password":""#.utf8) + Data(repeating: UInt8(ascii: "a"), count: size)
        #expect(redactor.bodyText(json, contentType: "application/json") == "(\(json.count) bytes, too large to log)")
    }

    @Test("A JSON body that's a single value is logged as that value")
    func jsonFragment() {
        #expect(redactor.bodyText(Data(#""ok""#.utf8), contentType: "application/json") == "ok")
        #expect(redactor.bodyText(Data("42".utf8), contentType: "application/json") == "42")
    }

    @Test("Multipart bodies aren't logged")
    func multipartBody() {
        let text = redactor.bodyText(Data("--b\r\n".utf8), contentType: "multipart/form-data; boundary=b")
        #expect(text == "(5 bytes of multipart form data, not logged)")
    }

    @Test("A URL without a host is logged privately, with tokens removed")
    func urlWithoutHost() throws {
        let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.c2lnbmF0dXJl"
        let url = try #require(URL(string: "callback?id_token=\(jwt)"))

        let parts = redactor.urlParts(of: url)

        #expect(parts.origin.isEmpty)
        #expect(!parts.rest.contains(jwt))
        #expect(redactor.urlParts(of: nil).origin == "<no url>")
    }
}
