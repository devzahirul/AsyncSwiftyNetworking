import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #3: the logger must not leak credentials, and responses
/// must follow the logging settings of the request that produced them.
@Suite("LoggingInterceptor redaction and per-request responses")
struct LoggingInterceptorRedactionTests {

    private let url = URL(string: "https://api.test.com/login")!

    private func request(
        url: URL? = nil,
        headers: [String: String] = [:],
        body: Data? = nil
    ) -> URLRequest {
        var request = URLRequest(url: url ?? self.url)
        request.httpMethod = "POST"
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        request.httpBody = body
        return request
    }

    private func response(status: Int = 200, contentType: String = "application/json") -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                        headerFields: ["Content-Type": contentType])!
    }

    // MARK: - Request redaction

    @Test("Authorization, cookie and API-key header values are redacted")
    func sensitiveHeadersAreRedacted() {
        let logger = LoggingInterceptor(level: .verbose)
        let lines = logger.requestLogLines(for: request(headers: [
            "Authorization": "Bearer secret-access-token",
            "Cookie": "session=abc123",
            "x-api-key": "key-123",
            "Accept": "application/json",
        ])).joined(separator: "\n")

        #expect(!lines.contains("secret-access-token"))
        #expect(!lines.contains("abc123"))
        #expect(!lines.contains("key-123"))
        #expect(lines.contains("Authorization: REDACTED"))
        #expect(lines.contains("Accept: application/json"))
    }

    @Test("Internal logging headers are not logged")
    func internalHeadersAreHidden() {
        let logger = LoggingInterceptor(level: .verbose)
        let lines = logger.requestLogLines(for: request(headers: [
            LoggingInterceptor.logLevelHeader: "verbose",
            "Accept": "application/json",
        ])).joined(separator: "\n")

        #expect(!lines.contains(LoggingInterceptor.logLevelHeader))
    }

    @Test("Sensitive query parameters are redacted in the logged URL")
    func sensitiveQueryItemsAreRedacted() {
        let logger = LoggingInterceptor(level: .basic)
        let lines = logger.requestLogLines(
            for: request(url: URL(string: "https://api.test.com/movies?api_key=abc123&page=2")!)
        )

        #expect(lines.count == 1)
        #expect(!lines[0].contains("abc123"))
        #expect(lines[0].contains("api_key=REDACTED"))
        #expect(lines[0].contains("page=2"))
    }

    @Test("Password and token fields are redacted in JSON bodies, including nested ones")
    func jsonBodyFieldsAreRedacted() throws {
        let logger = LoggingInterceptor(level: .verbose)
        let body = try JSONSerialization.data(withJSONObject: [
            "mobile": "0123456789",
            "password": "hunter2",
            "nested": ["refreshToken": "rt-999", "keep": "visible"],
            "items": [["access_token": "at-888"]],
        ])
        let lines = logger.requestLogLines(
            for: request(headers: ["Content-Type": "application/json"], body: body)
        ).joined(separator: "\n")

        #expect(!lines.contains("hunter2"))
        #expect(!lines.contains("rt-999"))
        #expect(!lines.contains("at-888"))
        #expect(lines.contains("visible"))
        #expect(lines.contains("0123456789"))
    }

    @Test("Password fields are redacted in form-encoded bodies")
    func formBodyFieldsAreRedacted() {
        let logger = LoggingInterceptor(level: .verbose)
        let lines = logger.requestLogLines(for: request(
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data("username=sam&password=hunter2".utf8)
        )).joined(separator: "\n")

        #expect(!lines.contains("hunter2"))
        #expect(lines.contains("password=REDACTED"))
        #expect(lines.contains("username=sam"))
    }

    @Test("Multipart bodies are never logged")
    func multipartBodiesAreNotLogged() {
        let logger = LoggingInterceptor(level: .verbose)
        let lines = logger.requestLogLines(for: request(
            headers: ["Content-Type": "multipart/form-data; boundary=x"],
            body: Data("--x\r\nContent-Disposition: form-data; name=\"password\"\r\n\r\nhunter2\r\n--x--".utf8)
        )).joined(separator: "\n")

        #expect(!lines.contains("hunter2"))
    }

    @Test("Long bodies are truncated")
    func longBodiesAreTruncated() throws {
        let logger = LoggingInterceptor(level: .verbose, maxBodyLength: 50)
        let lines = logger.requestLogLines(for: request(
            headers: ["Content-Type": "text/plain"],
            body: Data(String(repeating: "a", count: 500).utf8)
        ))

        let bodyLine = try #require(lines.first { $0.contains("Body:") })
        #expect(bodyLine.count < 100)
        #expect(bodyLine.contains("truncated"))
    }

    // MARK: - Levels

    @Test("The interceptor's level is a ceiling that a request cannot raise")
    func requestCannotRaiseLevel() {
        let logger = LoggingInterceptor(level: .basic)
        let lines = logger.requestLogLines(for: request(
            headers: [LoggingInterceptor.logLevelHeader: "verbose", "Authorization": "Bearer t"],
            body: Data("{\"a\":1}".utf8)
        ))
        #expect(lines.count == 1)
    }

    @Test("A request can lower the level")
    func requestCanLowerLevel() {
        let logger = LoggingInterceptor(level: .verbose)
        let lines = logger.requestLogLines(for: request(
            headers: [LoggingInterceptor.logLevelHeader: "basic"],
            body: Data("{\"a\":1}".utf8)
        ))
        #expect(lines.count == 1)
    }

    @Test("An interceptor with level .none logs nothing")
    func noneLogsNothing() {
        let logger = LoggingInterceptor(level: .none)
        #expect(logger.requestLogLines(for: request(headers: [LoggingInterceptor.logLevelHeader: "verbose"])).isEmpty)
    }

    // MARK: - Responses

    @Test("A response to an opted-out request is not logged")
    func responseOfOptedOutRequestIsNotLogged() {
        let logger = LoggingInterceptor(level: .verbose)
        let optedOut = request(headers: [LoggingInterceptor.loggingEnabledHeader: "false"])
        let lines = logger.responseLogLines(
            for: response(), data: Data("{\"token\":\"secret\"}".utf8), request: optedOut
        )
        #expect(lines.isEmpty)
    }

    @Test("A response follows its request's lower log level")
    func responseFollowsRequestLevel() {
        let logger = LoggingInterceptor(level: .verbose)
        let basic = request(headers: [LoggingInterceptor.logLevelHeader: "basic"])
        let lines = logger.responseLogLines(for: response(), data: Data("{\"a\":1}".utf8), request: basic)
        #expect(lines.count == 1)
    }

    @Test("Token fields are redacted in verbose response bodies")
    func responseBodyIsRedacted() {
        let logger = LoggingInterceptor(level: .verbose)
        let lines = logger.responseLogLines(
            for: response(),
            data: Data("{\"data\":{\"accessToken\":\"at-777\",\"name\":\"Sam\"}}".utf8),
            level: .verbose
        ).joined(separator: "\n")

        #expect(!lines.contains("at-777"))
        #expect(lines.contains("Sam"))
    }

    @Test("Basic level logs only the status line for responses")
    func basicResponseHasNoBody() {
        let logger = LoggingInterceptor(level: .verbose)
        let lines = logger.responseLogLines(for: response(), data: Data("{\"a\":1}".utf8), level: .basic)
        #expect(lines.count == 1)
        #expect(lines[0].contains("200"))
    }

    // MARK: - Client wiring

    @Test("The client passes the sent request to response interceptors")
    func clientPassesRequestToResponseInterceptors() async throws {
        final class RequestAwareRecorder: ResponseInterceptor, @unchecked Sendable {
            var seen: [URLRequest] = []
            func intercept(_ response: HTTPURLResponse, data: Data) async throws -> Data { data }
            func intercept(_ response: HTTPURLResponse, data: Data, for request: URLRequest) async throws -> Data {
                seen.append(request)
                return data
            }
        }
        let recorder = RequestAwareRecorder()
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 1, name: "Test", email: nil))
        let client = URLSessionNetworkClient(session: session, responseInterceptors: [recorder])

        let _: TestUserResponse = try await client.request(
            RequestBuilder.post("/login").noLogging(),
            baseUrl: "https://api.test.com"
        )

        #expect(recorder.seen.count == 1)
        #expect(recorder.seen.first?.url?.path == "/login")
        #expect(recorder.seen.first?.value(forHTTPHeaderField: LoggingInterceptor.loggingEnabledHeader) == "false")
    }

    @Test("Interceptors that only implement the old method are still called")
    func oldStyleInterceptorsStillWork() async throws {
        let mock = MockResponseInterceptor()
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 1, name: "Test", email: nil))
        let client = URLSessionNetworkClient(session: session, responseInterceptors: [mock])

        let _: TestUserResponse = try await client.request(TestEndpoint.getUser(id: 1), baseUrl: "https://api.test.com")

        #expect(mock.interceptedResponses.count == 1)
    }
}
