import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #58: which failures are retried, and how `Retry-After` is honoured.
@Suite("What gets retried")
struct RetryCoverageTests {

    typealias Reply = @Sendable (URL) throws -> (Data, URLResponse)

    /// A client with three immediate retries whose session answers every request with `reply`.
    private func client(failingWith reply: @escaping Reply) -> (URLSessionNetworkClient, MockURLSession) {
        let session = MockURLSession()
        session.requestHandler = { request in try reply(try #require(request.url)) }
        let configuration = NetworkConfiguration(timeoutInterval: 5, retryPolicy: .fixed(maxRetries: 3, delay: 0))
        let client = URLSessionNetworkClient(baseURL: URL(string: "https://api.test.com")!, session: session, configuration: configuration)
        return (client, session)
    }

    private static func status(_ code: Int, headers: [String: String]? = nil) -> Reply {
        { url in (Data(), HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!) }
    }

    struct TransportCase: Sendable, CustomTestStringConvertible {
        let code: URLError.Code
        let retried: Bool
        var testDescription: String { "URLError \(code.rawValue) \(retried ? "is" : "isn't") retried" }
    }

    static let transportCases: [TransportCase] = [
        TransportCase(code: .cannotConnectToHost, retried: true),
        TransportCase(code: .cannotFindHost, retried: true),
        TransportCase(code: .dnsLookupFailed, retried: true),
        TransportCase(code: .networkConnectionLost, retried: true),
        TransportCase(code: .notConnectedToInternet, retried: true),
        TransportCase(code: .timedOut, retried: true),
        TransportCase(code: .secureConnectionFailed, retried: true),
        TransportCase(code: .badURL, retried: false),
        TransportCase(code: .unsupportedURL, retried: false),
        TransportCase(code: .userAuthenticationRequired, retried: false)
    ]

    @Test("Transient transport errors are retried, permanent ones aren't", arguments: transportCases)
    func transportErrors(_ testCase: TransportCase) async {
        let (client, session) = client { _ in throw URLError(testCase.code) }

        await #expect(throws: (any Error).self) { try await client.send(.get("/items")) }

        #expect(session.capturedRequests.count == (testCase.retried ? 4 : 1))
    }

    @Test("Callers still get a NetworkError, never the retry logic's wrapper")
    func callersSeeNetworkErrors() async {
        for policy in [RetryPolicy.none, .fixed(maxRetries: 1, delay: 0)] {
            let session = MockURLSession()
            session.requestHandler = { _ in throw URLError(.cannotConnectToHost) }
            let client = URLSessionNetworkClient(
                baseURL: URL(string: "https://api.test.com")!,
                session: session,
                configuration: NetworkConfiguration(retryPolicy: policy)
            )
            await #expect(throws: NetworkError.from(URLError(.cannotConnectToHost))) {
                try await client.send(.get("/items"))
            }
        }
    }

    @Test("A POST isn't retried after a transport error")
    func postIsNotRetried() async {
        let (client, session) = client { _ in throw URLError(.cannotConnectToHost) }

        await #expect(throws: (any Error).self) { try await client.send(.post("/orders")) }

        #expect(session.capturedRequests.count == 1)
    }

    struct StatusCase: Sendable, CustomTestStringConvertible {
        let status: Int
        let retried: Bool
        var testDescription: String { "\(status) \(retried ? "is" : "isn't") retried" }
    }

    static let statusCases: [StatusCase] = [
        StatusCase(status: 408, retried: true), StatusCase(status: 429, retried: true),
        StatusCase(status: 500, retried: true), StatusCase(status: 502, retried: true),
        StatusCase(status: 503, retried: true), StatusCase(status: 504, retried: true),
        StatusCase(status: 501, retried: false), StatusCase(status: 505, retried: false),
        StatusCase(status: 400, retried: false), StatusCase(status: 404, retried: false)
    ]

    @Test("Temporary statuses are retried, permanent ones aren't", arguments: statusCases)
    func statuses(_ testCase: StatusCase) async {
        let (client, session) = client(failingWith: Self.status(testCase.status))

        await #expect(throws: NetworkError.self) { try await client.send(.get("/items")) }

        #expect(session.capturedRequests.count == (testCase.retried ? 4 : 1))
    }

    @Test("A Retry-After longer than the cap fails at once with the server's delay", arguments: [429, 503])
    func longRetryAfterIsNotRetried(status: Int) async {
        let (client, session) = client(failingWith: Self.status(status, headers: ["Retry-After": "3600"]))

        do {
            try await client.send(.get("/items"))
            Issue.record("expected an error")
        } catch {
            if status == 429 {
                #expect(error as? NetworkError == .rateLimited(retryAfter: 3600))
            }
        }
        #expect(session.capturedRequests.count == 1, "retrying before the server allows only gets refused again")
    }

    @Test("A short Retry-After is honoured, on a 429 and on a 503")
    func shortRetryAfterIsHonoured() {
        var executor = RetryExecutor()
        executor.jitter = { 1 }
        let policy = RetryPolicy.exponentialBackoff(maxRetries: 3, baseDelay: 10)
        let unavailable = RetryableFailure(error: .serverError(statusCode: 503), retryAfter: 2)

        #expect(executor.delay(before: 0, after: NetworkError.rateLimited(retryAfter: 2), policy: policy) == 2)
        #expect(executor.delay(before: 0, after: unavailable, policy: policy) == 2)
        #expect(executor.delay(before: 0, after: RetryableFailure(error: .serverError(statusCode: 503)), policy: policy) == 10)
    }
}
