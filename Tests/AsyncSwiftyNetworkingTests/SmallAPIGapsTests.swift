import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #64: conditional requests, cancellation in `requestResult`, and
/// case-insensitive response headers.
@Suite("304s, cancelled results and header lookup")
struct SmallAPIGapsTests {

    private let baseURL = URL(string: "https://api.test.com")!

    private func client(status: Int, headers: [String: String]? = nil, delay: UInt64 = 0) -> URLSessionNetworkClient {
        let session = MockURLSession()
        session.requestHandler = { request in
            try await Task.sleep(nanoseconds: delay)
            let url = try #require(request.url)
            let body = status == 200 ? Data(#"{"id": 1, "name": "Test"}"#.utf8) : Data()
            return (body, HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!)
        }
        return URLSessionNetworkClient(baseURL: baseURL, session: session)
    }

    @Test("A 304 to a conditional request is recognisable as not modified")
    func notModifiedIsRecognisable() async {
        let client = client(status: 304, headers: ["ETag": "\"v1\""])

        do {
            let _: TestUserResponse = try await client.send(.get("/feed").ifNoneMatch("\"v1\""))
            Issue.record("expected the 304 to be reported")
        } catch let error as NetworkError {
            #expect(error.isNotModified)
            #expect(!error.isServerError)
            #expect(error.recoveryAction == .none)
            #expect(error.userMessage == "The content hasn't changed since it was last loaded.")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test("Other errors aren't mistaken for not modified")
    func otherErrorsAreNotNotModified() {
        #expect(!NetworkError.serverError(statusCode: 500).isNotModified)
        #expect(!NetworkError.notFound.isNotModified)
        #expect(!NetworkError.timeout.isNotModified)
    }

    @Test("Cancelling a requestResult call reports .cancelled, not a failure to show")
    func cancelledResultIsCancelled() async {
        let client = client(status: 200, delay: 10_000_000_000)

        let call = Task { () -> Result<TestUserResponse, NetworkError> in
            await client.requestResult(RequestBuilder.get("/me"))
        }
        call.cancel()
        let result = await call.value

        guard case .failure(let error) = result else {
            Issue.record("expected a failure, got \(result)")
            return
        }
        #expect(error == .cancelled)
    }

    @Test("Response headers are found whatever their case", arguments: ["ETag", "etag", "ETAG", "Etag"])
    func headerLookupIgnoresCase(_ name: String) async throws {
        let client = client(status: 200, headers: ["etag": "\"v1\"", "X-Request-ID": "42"])

        let result: NetworkResult<TestUserResponse> = try await client.requestWithMetadata(
            RequestBuilder.get("/me"), baseUrl: baseURL.absoluteString
        )

        #expect(result.value(forHTTPHeaderField: name) == "\"v1\"")
        #expect(result.value(forHTTPHeaderField: "x-request-id") == "42")
        #expect(result.value(forHTTPHeaderField: "Missing") == nil)
    }
}
