import Foundation

/// HTTP Methods supported by the networking library.
/// Conforms to `Sendable` for safe concurrent access.
public enum HTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case delete = "DELETE"
    case patch = "PATCH"
}

/// A protocol that defines a single API endpoint.
public protocol Endpoint {
    /// The path for the endpoint (e.g. "/users").
    var path: String { get }

    /// The HTTP method for the endpoint.
    var method: HTTPMethod { get }

    /// The headers for the request.
    var headers: [String: String]? { get }

    /// The query items for the request.
    var queryItems: [URLQueryItem]? { get }

    /// The body for the request.
    var body: Data? { get }

    /// Optional timeout override for this specific endpoint
    var timeoutInterval: TimeInterval? { get }

    /// Whether `LoggingInterceptor` may log requests to this endpoint. Default is `true`.
    ///
    /// Return `false` for endpoints that carry credentials or personal data
    /// (login, signup, token refresh, payments).
    ///
    /// - Note: This must stay a protocol requirement. If it were declared only in a protocol
    ///   extension, the client (which sees `any Endpoint`) would always read the extension's
    ///   default and silently ignore the conforming type's value.
    var loggingEnabled: Bool { get }

    /// How much `LoggingInterceptor` logs for this endpoint when logging is enabled.
    /// Default is `.verbose`.
    var logLevel: LogLevel { get }

    /// Whether requests to this endpoint use the user's access token. Default is `true`.
    ///
    /// Return `false` for endpoints that authenticate some other way, such as login, signup or
    /// token refresh. `AuthInterceptor` and `RefreshTokenInterceptor` then attach no bearer
    /// token, and a 401 from the endpoint (for example, a wrong password) is reported as
    /// `.unauthorized` instead of starting a token refresh.
    ///
    /// An endpoint whose `headers` include `Authorization` is treated the same way, whatever
    /// this returns: its own credentials are sent, never the user's token.
    var requiresAuthentication: Bool { get }
}

/// Default extensions for commonly used functionality
public extension Endpoint {
    var headers: [String: String]? {
        return [
            "Content-Type": "application/json",
            "Accept": "application/json"
        ]
    }

    var queryItems: [URLQueryItem]? {
        return nil
    }

    var body: Data? {
        return nil
    }

    var timeoutInterval: TimeInterval? {
        return nil
    }

    // MARK: - Logging Configuration

    /// Whether this endpoint should be logged. Default is true.
    /// Set to false for sensitive endpoints (login, payment, etc.)
    var loggingEnabled: Bool {
        return true
    }

    /// The log level for this endpoint. Default is .verbose.
    /// Only applies if loggingEnabled is true.
    var logLevel: LogLevel {
        return .verbose
    }

    /// Requests use the access token by default.
    var requiresAuthentication: Bool {
        return true
    }
}

// MARK: - LogLevel

/// Log level options for controlling per-endpoint verbosity.
public enum LogLevel: Int, Sendable, Comparable {
    case none = 0
    case basic = 1
    case verbose = 2

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
