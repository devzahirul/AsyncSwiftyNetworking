import Foundation

// MARK: - Network Configuration

/// Centralized configuration for network behavior.
/// Allows customization of timeouts, retry policies, and caching strategies.
public struct NetworkConfiguration: Sendable {

    /// The timeout interval for requests.
    public let timeoutInterval: TimeInterval

    /// The retry policy for failed requests.
    public let retryPolicy: RetryPolicy

    /// The cache policy for requests.
    public let cachePolicy: URLRequest.CachePolicy

    /// Creates a new network configuration.
    /// - Parameters:
    ///   - timeoutInterval: The timeout interval in seconds. Default is 30.
    ///   - retryPolicy: The retry policy. Default is `.none`.
    ///   - cachePolicy: The cache policy. Default is `.useProtocolCachePolicy`.
    public init(
        timeoutInterval: TimeInterval = 30,
        retryPolicy: RetryPolicy = .none,
        cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy
    ) {
        self.timeoutInterval = timeoutInterval
        self.retryPolicy = retryPolicy
        self.cachePolicy = cachePolicy
    }

    /// The default configuration with sensible defaults.
    public static let `default` = NetworkConfiguration()

    /// A configuration for mobile networks: retries with backoff, and caching that follows the
    /// server's cache headers.
    ///
    /// The 20-second timeout is the longest the client waits *without receiving data*, so slow
    /// but working connections still succeed. With three retries a dead request fails in about
    /// 1.5 minutes.
    public static let mobile = NetworkConfiguration(
        timeoutInterval: 20,
        retryPolicy: .exponentialBackoff(maxRetries: 3, baseDelay: 1.0),
        cachePolicy: .useProtocolCachePolicy
    )
}

// MARK: - Retry Policy

/// Defines the retry strategy for failed network requests.
public enum RetryPolicy: Sendable, Equatable {
    /// No retry attempts will be made.
    case none

    /// Retry with exponential backoff.
    /// - Parameters:
    ///   - maxRetries: Maximum number of retry attempts.
    ///   - baseDelay: The base delay in seconds (doubles with each retry).
    case exponentialBackoff(maxRetries: Int, baseDelay: TimeInterval)

    /// Retry with a fixed delay between attempts.
    /// - Parameters:
    ///   - maxRetries: Maximum number of retry attempts.
    ///   - delay: The fixed delay between retries in seconds.
    case fixed(maxRetries: Int, delay: TimeInterval)

    /// The maximum number of retries for this policy.
    public var maxRetries: Int {
        switch self {
        case .none:
            return 0
        case .exponentialBackoff(let maxRetries, _):
            return maxRetries
        case .fixed(let maxRetries, _):
            return maxRetries
        }
    }

    /// Calculates the delay for a given attempt.
    /// - Parameter attempt: The current attempt number (0-indexed).
    /// - Returns: The delay in seconds before the next retry.
    public func delay(for attempt: Int) -> TimeInterval {
        switch self {
        case .none:
            return 0
        case .exponentialBackoff(_, let baseDelay):
            return baseDelay * pow(2.0, Double(attempt))
        case .fixed(_, let delay):
            return delay
        }
    }

    /// Determines if a retry should be attempted based on the error.
    /// - Parameter error: The error that occurred.
    /// - Returns: `true` if the request should be retried.
    public func shouldRetry(for error: Error) -> Bool {
        guard self != .none else { return false }

        // Check for retryable URL errors
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut, .networkConnectionLost, .notConnectedToInternet:
                return true
            default:
                return false
            }
        }

        // Check for server errors (5xx) that are retryable
        if let networkError = error as? NetworkError {
            switch networkError {
            case .serverError(let statusCode, _, _):
                return (500...599).contains(statusCode)
            case .timeout, .noConnection, .rateLimited:
                return true
            default:
                return false
            }
        }

        return false
    }
}

// MARK: - Request Safety

public extension RetryPolicy {
    /// The longest the client waits before a retry, whatever the policy or `Retry-After` says.
    static let maximumDelay: TimeInterval = 60

    /// HTTP methods that are safe to repeat: sending them twice has the same effect as once.
    static let idempotentMethods: Set<String> = ["GET", "HEAD", "OPTIONS", "PUT", "DELETE", "TRACE"]

    /// Whether `request` may be sent again after a failure.
    ///
    /// A POST or PATCH that timed out or got a 5xx may already have been processed (an order
    /// placed, a payment taken), so it is retried only when it carries an `Idempotency-Key`
    /// header, which lets the server recognise the repeat.
    static func isSafeToRetry(_ request: URLRequest) -> Bool {
        let method = (request.httpMethod ?? "GET").uppercased()
        return idempotentMethods.contains(method)
            || request.value(forHTTPHeaderField: "Idempotency-Key") != nil
    }

    /// Parses a `Retry-After` header: either a number of seconds or an HTTP date.
    /// Returns the seconds to wait (never negative), or `nil` if the value is missing or invalid.
    static func retryAfterInterval(from value: String?, now: Date = Date()) -> TimeInterval? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else {
            return nil
        }
        if let seconds = TimeInterval(value) {
            return max(0, seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: value) else {
            return nil
        }
        return max(0, date.timeIntervalSince(now))
    }
}

// MARK: - Retry Executor

/// Runs a request with retries according to a `RetryPolicy`.
///
/// - Only requests that are safe to repeat are retried (see `RetryPolicy.isSafeToRetry`).
/// - A 429 waits for its `Retry-After` time when the server sends one.
/// - Backoff delays get random jitter (50–100% of the computed delay), so clients that failed
///   together don't all retry at the same moment.
/// - Every delay is capped at `RetryPolicy.maximumDelay`.
struct RetryExecutor: Sendable {

    /// Waits for the given number of seconds. Injectable so tests don't have to wait.
    var sleep: @Sendable (TimeInterval) async throws -> Void = { seconds in
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// Returns the jitter factor for a backoff delay.
    var jitter: @Sendable () -> Double = { Double.random(in: 0.5...1.0) }

    /// Executes an operation with retry logic based on the given policy.
    /// - Parameters:
    ///   - policy: The retry policy to use.
    ///   - request: The request being sent, used to decide whether it is safe to repeat.
    ///   - operation: The async operation to execute.
    /// - Returns: The result of the operation.
    func execute<T>(
        with policy: RetryPolicy,
        request: URLRequest,
        operation: () async throws -> T
    ) async throws -> T {
        var attempt = 0
        while true {
            do {
                return try await operation()
            } catch {
                guard attempt < policy.maxRetries,
                      policy.shouldRetry(for: error),
                      RetryPolicy.isSafeToRetry(request) else {
                    throw error
                }
                try await sleep(delay(before: attempt, after: error, policy: policy))
                attempt += 1
            }
        }
    }

    /// The delay before retry number `attempt` (0-based), clamped to `0...maximumDelay`.
    func delay(before attempt: Int, after error: Error, policy: RetryPolicy) -> TimeInterval {
        let delay: TimeInterval
        if case NetworkError.rateLimited(let retryAfter?) = error {
            delay = retryAfter
        } else {
            delay = policy.delay(for: attempt) * jitter()
        }
        guard delay.isFinite else { return RetryPolicy.maximumDelay }
        return min(max(delay, 0), RetryPolicy.maximumDelay)
    }
}
