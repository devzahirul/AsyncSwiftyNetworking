import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #21. URLSession reports task cancellation by throwing
/// `URLError(.cancelled)`, not `CancellationError`; this mock does the same.
@Suite("Cancellation as URLSession reports it")
struct URLSessionCancellationTests {

    /// Waits up to `delay`, and throws `URLError(.cancelled)` if its task is cancelled meanwhile.
    final class URLSessionLikeSession: URLSessionProtocol, @unchecked Sendable {
        let delay: UInt64
        init(delayMilliseconds: UInt64 = 2_000) { delay = delayMilliseconds * 1_000_000 }
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            do {
                try await Task.sleep(nanoseconds: delay)
            } catch {
                throw URLError(.cancelled)
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (Data(#"{"id": 1, "name": "Test"}"#.utf8), response)
        }
    }

    /// Always fails with `URLError(.cancelled)`, as when a session is invalidated.
    final class InvalidatedSession: URLSessionProtocol, @unchecked Sendable {
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            throw URLError(.cancelled)
        }
    }

    @Test("Cancelling the calling task surfaces CancellationError, not a network error")
    func taskCancellationIsCancellationError() async throws {
        let client = URLSessionNetworkClient(session: URLSessionLikeSession())
        let task = Task {
            let _: TestUserResponse = try await client.request(TestEndpoint.getUser(id: 1), baseUrl: "https://api.test.com")
        }
        try await Task.sleep(nanoseconds: 20_000_000)
        task.cancel()

        do {
            _ = try await task.value
            Issue.record("Expected cancellation")
        } catch is CancellationError {
            // Expected
        } catch {
            Issue.record("Expected CancellationError, got \(error)")
        }
    }

    @Test("URLError.cancelled without task cancellation is still reported as NetworkError.cancelled")
    func sessionCancellationStaysNetworkError() async throws {
        let client = URLSessionNetworkClient(session: InvalidatedSession())
        await #expect(throws: NetworkError.cancelled) {
            let _: TestUserResponse = try await client.request(TestEndpoint.getUser(id: 1), baseUrl: "https://api.test.com")
        }
    }
}
