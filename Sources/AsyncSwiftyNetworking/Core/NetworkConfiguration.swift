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
    ///
    /// Retried: the transport errors in `retryableURLErrorCodes` (timeouts, lost connections, DNS
    /// and connection failures) and the statuses in `retryableStatusCodes`.
    /// - Parameter error: The error that occurred.
    /// - Returns: `true` if the request should be retried.
    public func shouldRetry(for error: Error) -> Bool {
        guard self != .none else { return false }

        if let failure = error as? RetryableFailure {
            // The transport error behind a NetworkError, which can't keep most codes.
            if let code = failure.transportCode {
                return Self.retryableURLErrorCodes.contains(code)
            }
            return shouldRetry(for: failure.error)
        }

        if let urlError = error as? URLError {
            return Self.retryableURLErrorCodes.contains(urlError.code)
        }

        if let networkError = error as? NetworkError {
            switch networkError {
            case .serverError(let statusCode, _, _):
                return Self.retryableStatusCodes.contains(statusCode)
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
    /// The longest the client waits before a retry.
    ///
    /// Backoff delays are capped at this. When a server's `Retry-After` asks for longer, the
    /// request isn't retried: it fails at once with the server's delay (`.rateLimited(retryAfter:)`
    /// for a 429), instead of retrying sooner than the server allows.
    static let maximumDelay: TimeInterval = 60

    /// HTTP status codes worth retrying: a request timeout, rate limiting, and the server errors
    /// that are usually temporary. Codes such as 501 Not Implemented or 505 HTTP Version Not
    /// Supported won't change on a retry. (The same codes as Alamofire's default, plus 429.)
    static let retryableStatusCodes: Set<Int> = [408, 429, 500, 502, 503, 504]

    /// Transport errors worth retrying: they can go away on their own, such as a timeout, a lost
    /// connection, a failed DNS lookup or a server that is restarting. The same codes as
    /// Alamofire's default retry policy. Cancellation, malformed URLs and authentication
    /// challenges aren't retried.
    static let retryableURLErrorCodes: Set<URLError.Code> = [
        .backgroundSessionInUseByAnotherProcess, .backgroundSessionWasDisconnected, .badServerResponse,
        .callIsActive, .cannotConnectToHost, .cannotFindHost, .cannotLoadFromNetwork, .dataNotAllowed,
        .dnsLookupFailed, .downloadDecodingFailedMidStream, .downloadDecodingFailedToComplete,
        .internationalRoamingOff, .networkConnectionLost, .notConnectedToInternet, .secureConnectionFailed,
        .serverCertificateHasBadDate, .serverCertificateNotYetValid, .timedOut
    ]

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
/// - Every delay is capped at `RetryPolicy.maximumDelay`; a server that asks to wait longer gets
///   no retry.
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
                      RetryPolicy.isSafeToRetry(request),
                      let wait = delay(before: attempt, after: error, policy: policy) else {
                    throw error
                }
                try await sleep(wait)
                attempt += 1
            }
        }
    }

    /// The delay before retry number `attempt` (0-based): the server's `Retry-After` when it sent
    /// one, otherwise the policy's backoff with jitter, clamped to `0...maximumDelay`.
    /// `nil` when the server asked to wait longer than `maximumDelay`: a retry that soon would only
    /// be refused again, so the request fails and the caller can try later.
    func delay(before attempt: Int, after error: Error, policy: RetryPolicy) -> TimeInterval? {
        if let requested = Self.serverRequestedDelay(in: error) {
            guard requested.isFinite, requested <= RetryPolicy.maximumDelay else { return nil }
            return max(requested, 0)
        }
        let backoff = policy.delay(for: attempt) * jitter()
        guard backoff.isFinite else { return RetryPolicy.maximumDelay }
        return min(max(backoff, 0), RetryPolicy.maximumDelay)
    }

    /// The delay a 429's or a 503's `Retry-After` asked for, if any.
    private static func serverRequestedDelay(in error: Error) -> TimeInterval? {
        if case NetworkError.rateLimited(let retryAfter?) = error {
            return retryAfter
        }
        if let failure = error as? RetryableFailure {
            return failure.retryAfter ?? serverRequestedDelay(in: failure.error)
        }
        return nil
    }
}

// MARK: - Retryable Failure

/// A `NetworkError` with the details the retry logic needs and `NetworkError` can't carry: the
/// transport error code behind it, or a 503's `Retry-After`. The client unwraps it before an
/// error reaches the caller, so callers see the same `NetworkError` as before.
struct RetryableFailure: Error {
    let error: NetworkError
    var transportCode: URLError.Code?
    var retryAfter: TimeInterval?

    init(error: NetworkError, transportCode: URLError.Code? = nil, retryAfter: TimeInterval? = nil) {
        self.error = error
        self.transportCode = transportCode
        self.retryAfter = retryAfter
    }
}
