import Foundation

// MARK: - Network Error

/// Comprehensive error types for network operations.
/// Conforms to Equatable and Sendable for testing and concurrency safety.
/// Conforms to LocalizedError for proper error messaging.
public enum NetworkError: Error, Equatable, Sendable, LocalizedError, CustomStringConvertible {
    /// The URL provided was invalid or could not be constructed.
    case invalidURL

    /// No data was returned from the server.
    ///
    /// The client never produces this error: an empty body is decoded, or reported as
    /// `decodingError`. It will be removed in 3.0 (#50).
    @available(*, deprecated, message: "Never produced by the client; it will be removed in 3.0.")
    case noData

    /// Failed to decode the response data.
    /// - Parameter description: A description of the decoding error.
    case decodingError(String)

    /// Server returned an error response.
    /// - Parameters:
    ///   - statusCode: The HTTP status code.
    ///   - message: An optional error message from the server.
    ///   - data: The raw response data, if available.
    case serverError(statusCode: Int, message: String? = nil, data: Data? = nil)

    /// An underlying system error occurred.
    /// - Parameter description: A description of the underlying error.
    case underlying(String)

    /// An unknown error occurred.
    case unknown

    /// The request timed out.
    case timeout

    /// No network connection is available.
    case noConnection

    /// The request was cancelled.
    case cancelled

    /// An SSL/TLS error occurred.
    case sslError

    /// All retry attempts have been exhausted.
    ///
    /// The client never produces this error: after the last retry it throws the last attempt's
    /// error, which says what went wrong. It will be removed in 3.0 (#50).
    /// - Parameter attempts: The number of attempts made.
    @available(*, deprecated, message: "Never produced: the last attempt's error is thrown instead. It will be removed in 3.0.")
    case retryExhausted(attempts: Int)

    /// The request was rate limited.
    /// - Parameter retryAfter: Seconds to wait before retrying, if provided.
    case rateLimited(retryAfter: TimeInterval?)

    /// Authentication is required or has failed.
    case unauthorized

    /// The requested resource was not found.
    case notFound

    // MARK: - LocalizedError

    public var errorDescription: String? {
        return localizedDescription
    }

    // MARK: - CustomStringConvertible

    public var description: String {
        switch self {
        case .invalidURL:
            return "NetworkError.invalidURL: The URL provided was invalid."
        case .noData:
            return "NetworkError.noData: No data was returned from the server."
        case .decodingError(let detail):
            return "NetworkError.decodingError: Failed to decode response - \(detail)"
        case .serverError(let statusCode, let message, _):
            if let message, !message.isEmpty {
                return "NetworkError.serverError(\(statusCode)): \(message)"
            }
            return "NetworkError.serverError(\(statusCode)): Server returned an error"
        case .underlying(let detail):
            return "NetworkError.underlying: \(detail)"
        case .unknown:
            return "NetworkError.unknown: An unknown error occurred."
        case .timeout:
            return "NetworkError.timeout: The request timed out."
        case .noConnection:
            return "NetworkError.noConnection: No network connection available."
        case .cancelled:
            return "NetworkError.cancelled: The request was cancelled."
        case .sslError:
            return "NetworkError.sslError: Secure connection could not be established."
        case .retryExhausted(let attempts):
            return "NetworkError.retryExhausted: Request failed after \(attempts) retry attempts."
        case .rateLimited(let retryAfter):
            if let seconds = Self.wholeSeconds(retryAfter) {
                return "NetworkError.rateLimited: Retry after \(seconds) seconds."
            }
            return "NetworkError.rateLimited: Please try again later."
        case .unauthorized:
            return "NetworkError.unauthorized: Authentication required or has failed."
        case .notFound:
            return "NetworkError.notFound: The requested resource was not found."
        }
    }

    /// A human-readable short description of the error.
    public var localizedDescription: String {
        switch self {
        case .invalidURL:
            return "The URL provided was invalid."
        case .noData:
            return "No data was returned from the server."
        case .decodingError(let description):
            return "Failed to decode the response: \(description)"
        case .serverError(let statusCode, let message, _):
            if let message, !message.isEmpty {
                return message
            }
            return "Server returned an error with status code: \(statusCode)"
        case .underlying(let description):
            return description
        case .unknown:
            return "An unknown error occurred."
        case .timeout:
            return "The request timed out."
        case .noConnection:
            return "No network connection is available."
        case .cancelled:
            return "The request was cancelled."
        case .sslError:
            return "A secure connection could not be established."
        case .retryExhausted(let attempts):
            return "Request failed after \(attempts) retry attempts."
        case .rateLimited(let retryAfter):
            if let seconds = Self.wholeSeconds(retryAfter) {
                return "Rate limited. Please retry after \(seconds) seconds."
            }
            return "Rate limited. Please try again later."
        case .unauthorized:
            return "Authentication required or has failed."
        case .notFound:
            return "The requested resource was not found."
        }
    }

    /// Whether this is a `304 Not Modified` reply to a conditional request (for example one made
    /// with `RequestBuilder.ifNoneMatch(_:)`): the copy you already have is current, so use it.
    public var isNotModified: Bool {
        if case .serverError(304, _, _) = self {
            return true
        }
        return false
    }

    /// Checks if this is a "not found" error.
    public var isNotFound: Bool {
        switch self {
        case .notFound:
            return true
        case .serverError(let statusCode, _, _):
            return statusCode == 404
        default:
            return false
        }
    }

    /// Whether trying again later can succeed: exactly the errors the client retries itself
    /// (`RetryPolicy`). A timeout, no connection, rate limiting, and the statuses 408, 429, 500,
    /// 502, 503 and 504. Other 5xx statuses, such as 501 Not Implemented, won't change on a retry.
    public var isRetryable: Bool {
        switch self {
        case .timeout, .noConnection, .rateLimited, .retryExhausted:
            return true
        case .serverError(let statusCode, _, _):
            return RetryPolicy.retryableStatusCodes.contains(statusCode)
        default:
            return false
        }
    }

    /// Checks if this is a client error (4xx), including `.unauthorized` (401), `.notFound` (404)
    /// and `.rateLimited` (429).
    public var isClientError: Bool {
        switch self {
        case .unauthorized, .notFound, .rateLimited:
            return true
        case .serverError(let statusCode, _, _):
            return (400...499).contains(statusCode)
        default:
            return false
        }
    }

    /// Checks if this is a server error (5xx).
    public var isServerError: Bool {
        switch self {
        case .serverError(let statusCode, _, _):
            return (500...599).contains(statusCode)
        default:
            return false
        }
    }

    /// Creates a NetworkError from a URLError.
    /// - Parameter urlError: The URL error to convert.
    /// - Returns: The corresponding NetworkError.
    public static func from(_ urlError: URLError) -> NetworkError {
        switch urlError.code {
        case .timedOut:
            return .timeout
        case .notConnectedToInternet, .networkConnectionLost:
            return .noConnection
        case .cancelled:
            return .cancelled
        case .secureConnectionFailed, .serverCertificateHasBadDate,
             .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
             .serverCertificateNotYetValid, .clientCertificateRejected:
            return .sslError
        default:
            return .underlying(urlError.localizedDescription)
        }
    }

    /// The seconds to show for a `rateLimited` wait, or `nil` if it can't be shown. A server can send
    /// any number, and `Int(_:)` crashes on one that is too large, infinite or not a number.
    private static func wholeSeconds(_ retryAfter: TimeInterval?) -> Int? {
        guard let retryAfter, let seconds = Int(exactly: retryAfter.rounded(.towardZero)), seconds >= 0 else {
            return nil
        }
        return seconds
    }

    // MARK: - User-Friendly Messages

    /// A user-friendly message suitable for display in UI
    public var userMessage: String {
        switch self {
        case .invalidURL:
            return "The request could not be completed. Please try again."
        case .noData:
            return "No data was received. Please try again."
        case .decodingError:
            return "We couldn't process the server's response. Please contact support."
        case .serverError(let statusCode, let message, _):
            if statusCode == 304 {
                return "The content hasn't changed since it was last loaded."
            }
            if let message = message, !message.isEmpty {
                return message
            }
            if (500...599).contains(statusCode) {
                return "The server is temporarily unavailable. Please try again later."
            }
            return "Something went wrong. Please try again."
        case .underlying:
            return "An unexpected error occurred. Please try again."
        case .unknown:
            return "An unknown error occurred. Please try again."
        case .timeout:
            return "The request timed out. Please check your connection and try again."
        case .noConnection:
            return "No internet connection. Please check your network settings."
        case .cancelled:
            return "The request was cancelled."
        case .sslError:
            return "A secure connection could not be established. Please contact support."
        case .retryExhausted:
            return "The request failed after multiple attempts. Please try again later."
        case .rateLimited(let retryAfter):
            if let seconds = Self.wholeSeconds(retryAfter) {
                return "Too many requests. Please wait \(seconds) seconds."
            }
            return "Too many requests. Please wait a moment before trying again."
        case .unauthorized:
            return "Your session has expired. Please sign in again."
        case .notFound:
            return "The requested item could not be found."
        }
    }

    // MARK: - Recovery Actions

    /// Suggested recovery action for this error. `.retry` exactly when `isRetryable` is true.
    public var recoveryAction: RecoveryAction {
        if isRetryable {
            return .retry
        }
        switch self {
        case .unauthorized:
            return .reauthenticate
        case .decodingError, .sslError:
            return .contactSupport
        default:
            return .none
        }
    }
}

// MARK: - Recovery Action

/// Suggested recovery actions for network errors
public enum RecoveryAction: Equatable, Sendable {
    /// User should retry the request
    case retry
    /// User should re-authenticate (login again)
    case reauthenticate
    /// User should contact support
    case contactSupport
    /// No recovery action available
    case none

    /// Suggested button title for the recovery action
    public var buttonTitle: String? {
        switch self {
        case .retry:
            return "Try Again"
        case .reauthenticate:
            return "Sign In"
        case .contactSupport:
            return "Contact Support"
        case .none:
            return nil
        }
    }
}
