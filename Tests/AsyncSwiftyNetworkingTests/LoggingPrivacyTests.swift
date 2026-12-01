import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #60: what `LoggingInterceptor` lets through, how its lines are
/// marked for the system log, and that it formats nothing nobody will read.
@Suite("LoggingInterceptor privacy and cost")
struct LoggingPrivacyTests {

    private let url = URL(string: "https://api.test.com/v1/sessions")!
    private let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjMifQ.c2lnbmF0dXJl"

    private func jsonRequest(_ url: URL? = nil, headers: [String: String] = [:], body: [String: Any]) throws -> URLRequest {
        var request = URLRequest(url: url ?? self.url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func response(for url: URL? = nil) -> HTTPURLResponse {
        HTTPURLResponse(url: url ?? self.url, statusCode: 200, httpVersion: "HTTP/1.1",
                        headerFields: ["Content-Type": "application/json"])!
    }

    private func redactor(detectsSensitiveNames: Bool = true) -> LogRedactor {
        LogRedactor(redactedHeaders: [], redactedQueryItems: [], redactedBodyKeys: [],
                    detectsSensitiveNames: detectsSensitiveNames, maxBodyLength: 2000)
    }

    // MARK: - What issue #60 found logged in clear

    @Test("Token, key and personal-data fields from the issue are redacted")
    func issueFieldsAreRedacted() throws {
        let fields: [String: String] = [
            "auth_token": "AT-1", "session_token": "ST-2", "jwt": "JWT-3", "authorization": "Bearer AZ-4",
            "code_verifier": "PKCE-5", "private_key": "PK-6", "ssn": "123-45-6789", "email": "jane@example.com",
            "password": "hunter2", "title": "visible"
        ]
        let request = try jsonRequest(URL(string: "https://api.test.com/users?session_id=SID-7&page=2")!,
                                      headers: ["X-Stripe-Key": "sk_live_8"], body: fields)
        let log = LoggingInterceptor(level: .verbose).requestLogLines(for: request).joined(separator: "\n")

        for secret in ["AT-1", "ST-2", "JWT-3", "AZ-4", "PKCE-5", "PK-6", "123-45-6789", "jane@example.com",
                       "hunter2", "SID-7", "sk_live_8"] {
            #expect(!log.contains(secret), "\(secret) was logged")
        }
        #expect(log.contains("visible"))
        #expect(log.contains("page=2"))
    }

    @Test("A JWT is removed by its shape, whatever it's called and wherever it is")
    func jwtsAreRemovedByShape() throws {
        // Django REST framework SimpleJWT returns tokens as `access` and `refresh`.
        let request = try jsonRequest(URL(string: "https://api.test.com/verify?t=\(jwt)")!,
                                      headers: ["X-Session": jwt], body: ["refresh": jwt, "note": "Bearer \(jwt)"])
        let lines = LoggingInterceptor(level: .verbose).requestLogLines(for: request)

        #expect(lines.allSatisfy { !$0.contains(jwt) })
        #expect(lines.joined().contains("REDACTED"))
    }

    @Test("Email addresses in the URL path are hidden")
    func emailsInPathsAreHidden() {
        let path = URL(string: "https://api.test.com/users/jane.doe@example.com/settings")!
        let lines = LoggingInterceptor(level: .basic).requestLogLines(for: URLRequest(url: path))

        #expect(lines == ["🚀 [REQUEST] GET https://api.test.com/users/REDACTED/settings"])
    }

    @Test("An OAuth authorization code is redacted, other codes aren't")
    func oauthCodesAreRedacted() throws {
        let tokenRequest = try jsonRequest(body: ["grant_type": "authorization_code", "code": "AUTH-CODE"])
        let errorResponse = Data(#"{"code": "E1001", "message": "Out of stock"}"#.utf8)
        let logger = LoggingInterceptor(level: .verbose)

        #expect(!logger.requestLogLines(for: tokenRequest).joined().contains("AUTH-CODE"))
        #expect(logger.responseLogLines(for: response(), data: errorResponse, level: .verbose).joined().contains("E1001"))

        let redirect = URL(string: "https://app.test.com/callback?code=AUTH-CODE&state=xyz")!
        #expect(!logger.requestLogLines(for: URLRequest(url: redirect)).joined().contains("AUTH-CODE"))
        var form = URLRequest(url: url)
        form.httpMethod = "POST"
        form.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        form.httpBody = Data("grant_type=authorization_code&code=AUTH-CODE&redirect_uri=app".utf8)
        #expect(!logger.requestLogLines(for: form).joined().contains("AUTH-CODE"))
    }

    @Test("Idempotency and WebSocket keys stay visible")
    func harmlessKeyHeadersStayVisible() {
        let headers = ["Idempotency-Key": "order-42", "Sec-WebSocket-Key": "dGhlIHNhbXBsZQ=="]
        let text = redactor().headerText(headers)

        #expect(text.contains("order-42"))
        #expect(text.contains("dGhlIHNhbXBsZQ=="))
    }

    @Test("Turning name detection off keeps only the listed names redacted")
    func detectionCanBeTurnedOff() throws {
        let logger = LoggingInterceptor(level: .verbose, redactsSensitiveNames: false)
        let request = try jsonRequest(body: ["session_token": "ST-2", "password": "hunter2"])
        let log = logger.requestLogLines(for: request).joined()

        #expect(log.contains("ST-2"))
        #expect(!log.contains("hunter2"), "password is in defaultRedactedBodyKeys")
    }

    // MARK: - System log privacy

    @Test("Only the method, status and host are public in the system log")
    func summaryKeepsPathPrivate() async throws {
        let sink = RecordingLogSink()
        let logger = LoggingInterceptor(level: .basic, sink: sink, redactor: redactor())
        let request = URLRequest(url: URL(string: "https://api.test.com:8443/users/42?page=2")!)

        _ = try await logger.intercept(request)
        _ = try await logger.intercept(response(for: request.url), data: Data("{}".utf8), for: request)

        #expect(sink.summaries.map(\.visible) == [
            "🚀 [REQUEST] GET https://api.test.com:8443", "✅ [RESPONSE] 200 https://api.test.com:8443"
        ])
        #expect(sink.summaries.map(\.sensitive) == ["/users/42?page=2", "/users/42?page=2"])
    }

    @Test("Credentials in the URL are never in the public part")
    func urlCredentialsArePrivate() {
        let parts = redactor().urlParts(of: URL(string: "https://user:hunter2@api.test.com/data")!)

        #expect(parts.origin == "https://REDACTED@api.test.com")
        #expect(!parts.rest.contains("hunter2"))
    }

    // MARK: - Cost

    @Test("Bodies aren't formatted when debug messages aren't being recorded")
    func bodiesAreFormattedLazily() async throws {
        let body = try JSONSerialization.data(withJSONObject: ["results": Array(repeating: ["title": "x"], count: 500)])
        let quiet = LoggingInterceptor(level: .verbose, sink: RecordingLogSink(recordsDetails: false), redactor: redactor())
        let watched = LoggingInterceptor(level: .verbose, sink: RecordingLogSink(), redactor: redactor())

        _ = try await quiet.intercept(response(), data: body, for: URLRequest(url: url))
        _ = try await watched.intercept(response(), data: body, for: URLRequest(url: url))

        #expect(quiet.formattedBodyCount == 0)
        #expect(watched.formattedBodyCount == 1)
    }
}
