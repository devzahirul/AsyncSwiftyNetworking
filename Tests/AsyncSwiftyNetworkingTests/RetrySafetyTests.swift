import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #19: which requests are retried, and how long the client waits.
@Suite("Retry safety")
struct RetrySafetyTests {

    /// Fails every request with a timeout and counts the attempts.
    final class TimingOutSession: URLSessionProtocol, @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var attempts: Int { lock.lock(); defer { lock.unlock() }; return count }
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            lock.lock(); count += 1; lock.unlock()
            throw URLError(.timedOut)
        }
    }

    /// Records the delays the executor asks for instead of sleeping.
    final class SleepRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [TimeInterval] = []
        var delays: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return stored }
        func record(_ seconds: TimeInterval) { lock.lock(); stored.append(seconds); lock.unlock() }
    }

    private func attempts(for endpoint: RequestBuilder) async -> Int {
        let session = TimingOutSession()
        let client = URLSessionNetworkClient(
            session: session,
            configuration: NetworkConfiguration(retryPolicy: .fixed(maxRetries: 2, delay: 0.001))
        )
        let _: TestUserResponse? = try? await client.request(endpoint, baseUrl: "https://api.test.com")
        return session.attempts
    }

    // MARK: - Which requests are retried

    @Test("Idempotent requests are retried", arguments: ["GET", "PUT", "DELETE"])
    func idempotentRequestsAreRetried(method: String) async {
        let endpoint: RequestBuilder = switch method {
        case "PUT": .put("/orders/1")
        case "DELETE": .delete("/orders/1")
        default: .get("/orders/1")
        }
        #expect(await attempts(for: endpoint) == 3)
    }

    @Test("POST and PATCH are not retried, because the server may already have processed them")
    func nonIdempotentRequestsAreNotRetried() async {
        #expect(await attempts(for: .post("/orders")) == 1)
        #expect(await attempts(for: .patch("/orders/1")) == 1)
    }

    @Test("A POST with an Idempotency-Key header is retried")
    func postWithIdempotencyKeyIsRetried() async {
        #expect(await attempts(for: RequestBuilder.post("/orders").header("Idempotency-Key", "abc-123")) == 3)
    }

    @Test("Blank Idempotency-Key headers do not make POST or PATCH retryable", arguments: ["", "   "])
    func blankIdempotencyKeyIsNotRetried(key: String) async {
        #expect(await attempts(for: RequestBuilder.post("/orders").header("Idempotency-Key", key)) == 1)
        #expect(await attempts(for: RequestBuilder.patch("/orders/1").header("Idempotency-Key", key)) == 1)
    }

    // MARK: - How long it waits

    @Test("A 429 is retried after its Retry-After time")
    func rateLimitedWaitsForRetryAfter() async throws {
        let recorder = SleepRecorder()
        var executor = RetryExecutor()
        executor.sleep = { recorder.record($0) }
        var calls = 0

        let value = try await executor.execute(with: .fixed(maxRetries: 3, delay: 1), request: URLRequest(url: URL(string: "https://a.test")!)) {
            calls += 1
            if calls == 1 { throw NetworkError.rateLimited(retryAfter: 7) }
            return "ok"
        }

        #expect(value == "ok")
        #expect(recorder.delays == [7])
    }

    @Test("Backoff delays get jitter and are capped")
    func backoffIsJitteredAndCapped() {
        var executor = RetryExecutor()
        executor.jitter = { 0.5 }
        let policy = RetryPolicy.exponentialBackoff(maxRetries: 500, baseDelay: 1)

        #expect(executor.delay(before: 2, after: NetworkError.timeout, policy: policy) == 2)
        // 2^200 seconds would overflow when converted to nanoseconds; it must be capped instead.
        #expect(executor.delay(before: 200, after: NetworkError.timeout, policy: policy) == RetryPolicy.maximumDelay)
        #expect(executor.delay(before: 2000, after: NetworkError.timeout, policy: policy) == RetryPolicy.maximumDelay)
        // A server asking for longer than the cap gets no retry at all (issue #58).
        #expect(executor.delay(before: 0, after: NetworkError.rateLimited(retryAfter: 3600), policy: policy) == nil)
    }

    @Test("Negative delays become zero")
    func negativeDelaysAreClamped() {
        let executor = RetryExecutor()
        #expect(executor.delay(before: 0, after: NetworkError.timeout, policy: .fixed(maxRetries: 1, delay: -5)) == 0)
    }

    // MARK: - Retry-After parsing

    @Test("Retry-After accepts seconds and HTTP dates")
    func parsesRetryAfter() {
        let now = Date(timeIntervalSince1970: 1_700_000_000) // Tue, 14 Nov 2023 22:13:20 GMT
        #expect(RetryPolicy.retryAfterInterval(from: "120", now: now) == 120)
        #expect(RetryPolicy.retryAfterInterval(from: "Tue, 14 Nov 2023 22:13:50 GMT", now: now) == 30)
        #expect(RetryPolicy.retryAfterInterval(from: "Tue, 14 Nov 2023 22:00:00 GMT", now: now) == 0)
        #expect(RetryPolicy.retryAfterInterval(from: "-5", now: now) == 0)
        #expect(RetryPolicy.retryAfterInterval(from: "soon", now: now) == nil)
        #expect(RetryPolicy.retryAfterInterval(from: nil, now: now) == nil)
    }

    @Test("The client reads an HTTP-date Retry-After on 429")
    func clientParsesHTTPDateRetryAfter() async throws {
        let session = MockURLSession()
        let inThirtySeconds = Date().addingTimeInterval(30)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        session.mockError(statusCode: 429, headers: ["Retry-After": formatter.string(from: inThirtySeconds)])
        let client = URLSessionNetworkClient(session: session)

        do {
            let _: TestUserResponse = try await client.request(TestEndpoint.getUsers, baseUrl: "https://api.test.com")
            Issue.record("Expected rateLimited")
        } catch NetworkError.rateLimited(let retryAfter?) {
            #expect((25...31).contains(retryAfter))
        }
    }
}
