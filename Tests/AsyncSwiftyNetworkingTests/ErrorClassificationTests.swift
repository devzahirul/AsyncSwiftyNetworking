import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for #94: `NetworkError`'s classification properties must agree with each
/// other and with the errors the client actually retries.
@Suite("NetworkError classification is consistent")
struct ErrorClassificationTests {

    /// A policy that retries. The default configuration's `.none` retries nothing, so it
    /// can't say which errors are worth retrying.
    private static let retryPolicy = RetryPolicy.exponentialBackoff(maxRetries: 3, baseDelay: 1)

    /// Every non-deprecated case, plus a server error for each status code.
    private static let errors: [NetworkError] = [
        .invalidURL, .decodingError("x"), .underlying("x"), .unknown, .timeout, .noConnection,
        .cancelled, .sslError, .rateLimited(retryAfter: 5), .rateLimited(retryAfter: nil),
        .unauthorized, .notFound
    ] + (100...599).map { NetworkError.serverError(statusCode: $0) }

    @Test("isRetryable is true exactly for the errors the client retries")
    func retryableMatchesTheClient() {
        for error in Self.errors {
            #expect(error.isRetryable == Self.retryPolicy.shouldRetry(for: error), "\(error)")
        }
    }

    @Test("The retryable statuses are exactly 408, 429, 500, 502, 503 and 504")
    func retryableStatusSet() {
        // Pinned independently of the implementation, which RetryPolicy and isRetryable share.
        let retryable = (100...599).filter { NetworkError.serverError(statusCode: $0).isRetryable }
        #expect(retryable == [408, 429, 500, 502, 503, 504])
        #expect(NetworkError.timeout.isRetryable)
        #expect(NetworkError.noConnection.isRetryable)
        #expect(NetworkError.rateLimited(retryAfter: nil).isRetryable)
    }

    @Test("Try Again is offered exactly when retrying can help")
    func retryActionMatchesRetryable() {
        for error in Self.errors {
            #expect((error.recoveryAction == .retry) == error.isRetryable, "\(error)")
        }
    }

    @Test("Statuses retrying can't fix don't offer Try Again", arguments: [501, 505, 507, 511])
    func permanentServerErrors(_ status: Int) {
        let error = NetworkError.serverError(statusCode: status)
        #expect(!error.isRetryable)
        #expect(error.recoveryAction == .none)
        #expect(error.isServerError, "still a server error")
    }

    @Test("408 Request Timeout is retryable, as the client retries it")
    func requestTimeout() {
        let error = NetworkError.serverError(statusCode: 408)
        #expect(error.isRetryable)
        #expect(error.recoveryAction == .retry)
        #expect(error.isClientError)
    }

    @Test("A 429 is a client error however it's reported")
    func rateLimitedIsClientError() {
        #expect(NetworkError.rateLimited(retryAfter: nil).isClientError)
        #expect(NetworkError.rateLimited(retryAfter: 30).isClientError)
        #expect(NetworkError.serverError(statusCode: 429).isClientError)
    }

    @Test("isClientError and isServerError match the status class, and never both")
    func statusClasses() {
        for status in 100...599 {
            let error = NetworkError.serverError(statusCode: status)
            #expect(error.isClientError == (400...499).contains(status), "\(status)")
            #expect(error.isServerError == (500...599).contains(status), "\(status)")
        }
        for error in Self.errors {
            #expect(!(error.isClientError && error.isServerError), "\(error)")
        }
    }

    @Test("An empty server message is treated as no message")
    func emptyMessage() {
        let error = NetworkError.serverError(statusCode: 422, message: "")

        #expect(error.localizedDescription == "Server returned an error with status code: 422")
        #expect(error.description == "NetworkError.serverError(422): Server returned an error")
        #expect(error.errorDescription == error.localizedDescription)
    }

    @Test("A non-empty server message is still shown")
    func nonEmptyMessage() {
        let error = NetworkError.serverError(statusCode: 409, message: "Email already used")

        #expect(error.localizedDescription == "Email already used")
        #expect(error.description == "NetworkError.serverError(409): Email already used")
    }
}
