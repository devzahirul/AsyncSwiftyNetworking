import Foundation

// MARK: - Request Builder

/// A fluent builder for creating API requests without defining a full Endpoint enum.
/// Perfect for one-off requests or rapid prototyping.
///
/// Usage:
/// ```swift
/// let user: User = try await client.request(
///     RequestBuilder.post("/users")
///         .header("X-API-Key", apiKey)
///         .body(CreateUserRequest(name: "John"))
/// )
/// ```
public struct RequestBuilder: Endpoint, Sendable {

    // MARK: - Properties

    public let path: String
    public let method: HTTPMethod
    public private(set) var headers: [String: String]?
    public private(set) var queryItems: [URLQueryItem]?
    public private(set) var body: Data?

    /// Custom timeout for this request (optional)
    public private(set) var timeoutInterval: TimeInterval?

    /// Whether `LoggingInterceptor` may log this request. Default is `true`.
    public private(set) var loggingEnabled: Bool = true

    /// How much `LoggingInterceptor` logs for this request. Default is `.verbose`.
    public private(set) var logLevel: LogLevel = .verbose

    /// Whether this request uses the user's access token. Default is `true`.
    public private(set) var requiresAuthentication: Bool = true

    /// Why the last `body(_:)` value couldn't be encoded, if it couldn't. The client refuses to
    /// send the request in that case instead of sending it without a body.
    private(set) var bodyEncodingError: String?

    /// Custom encoder for body encoding
    private var encoder: JSONEncoder

    /// The value `body(_:)` was given, kept so that `encoder(_:)` can re-encode it (#95).
    /// `nil` when there's no body, or when the body is raw `Data`.
    private var bodyValue: EncodableBody?

    // MARK: - Static Factory Methods

    /// Creates a GET request builder
    public static func get(_ path: String) -> RequestBuilder {
        RequestBuilder(path: path, method: .get)
    }

    /// Creates a POST request builder
    public static func post(_ path: String) -> RequestBuilder {
        RequestBuilder(path: path, method: .post)
    }

    /// Creates a PUT request builder
    public static func put(_ path: String) -> RequestBuilder {
        RequestBuilder(path: path, method: .put)
    }

    /// Creates a DELETE request builder
    public static func delete(_ path: String) -> RequestBuilder {
        RequestBuilder(path: path, method: .delete)
    }

    /// Creates a PATCH request builder
    public static func patch(_ path: String) -> RequestBuilder {
        RequestBuilder(path: path, method: .patch)
    }

    // MARK: - Initialization

    private init(path: String, method: HTTPMethod) {
        self.path = path
        self.method = method
        self.headers = ["Content-Type": "application/json", "Accept": "application/json"]
        self.queryItems = nil
        self.body = nil
        self.timeoutInterval = nil
        self.encoder = URLSessionNetworkClient.defaultEncoder
    }

    // MARK: - Fluent API
    //
    // Every method returns a modified copy, so values set earlier in a chain
    // (including logging settings) are always kept.

    /// Adds a header to the request, replacing any value set for that name before.
    ///
    /// Header names are case-insensitive, so `header("content-type", ...)` replaces the default
    /// `Content-Type` too, and the builder keeps the spelling given last.
    /// - Parameters:
    ///   - key: The header name
    ///   - value: The header value
    /// - Returns: A new builder with the header added
    public func header(_ key: String, _ value: String) -> RequestBuilder {
        var copy = self
        copy.setHeader(key, value)
        return copy
    }

    /// Adds multiple headers to the request
    /// - Parameter headers: Dictionary of headers to add
    /// - Returns: A new builder with the headers added
    public func headers(_ headers: [String: String]) -> RequestBuilder {
        var copy = self
        // Sorted, so that if `headers` has two spellings of one name, the result is the same
        // every time (a Dictionary has no stable order).
        for (key, value) in headers.sorted(by: { $0.key < $1.key }) {
            copy.setHeader(key, value)
        }
        return copy
    }

    /// Adds a query parameter to the request
    /// - Parameters:
    ///   - key: The query parameter name
    ///   - value: The query parameter value
    /// - Returns: A new builder with the query parameter added
    public func query(_ key: String, _ value: String) -> RequestBuilder {
        var copy = self
        var newQueryItems = queryItems ?? []
        newQueryItems.append(URLQueryItem(name: key, value: value))
        copy.queryItems = newQueryItems
        return copy
    }

    /// Adds multiple query parameters to the request, sorted by name so the URL is the same
    /// every time (a Dictionary has no stable order).
    /// - Parameter parameters: Dictionary of query parameters to add
    /// - Returns: A new builder with the query parameters added
    public func queryItems(_ parameters: [String: String]) -> RequestBuilder {
        var copy = self
        var newQueryItems = queryItems ?? []
        for (key, value) in parameters.sorted(by: { $0.key < $1.key }) {
            newQueryItems.append(URLQueryItem(name: key, value: value))
        }
        copy.queryItems = newQueryItems
        return copy
    }

    /// Sets the request body from a Codable value
    /// - Parameter value: The value to encode as JSON
    /// - Returns: A new builder with the body set
    public func body<T: Encodable>(_ value: T) -> RequestBuilder {
        var copy = self
        copy.bodyValue = EncodableBody(value: value)
        copy.encodeBody()
        return copy
    }

    /// Sets the request body from raw Data
    /// - Parameter data: The raw data to send
    /// - Returns: A new builder with the body set
    public func body(_ data: Data) -> RequestBuilder {
        var copy = self
        copy.bodyValue = nil
        copy.body = data
        copy.bodyEncodingError = nil
        return copy
    }

    /// Sets a custom timeout for this request
    /// - Parameter seconds: The timeout in seconds
    /// - Returns: A new builder with the timeout set
    public func timeout(_ seconds: TimeInterval) -> RequestBuilder {
        var copy = self
        copy.timeoutInterval = seconds
        return copy
    }

    /// Sets a custom JSON encoder for body encoding.
    ///
    /// It applies whether it's set before or after `body(_:)`: a body already set from a value
    /// is encoded again with it. A raw `Data` body is sent as it is.
    /// - Parameter encoder: The encoder to use
    /// - Returns: A new builder with the encoder set
    public func encoder(_ encoder: JSONEncoder) -> RequestBuilder {
        var copy = self
        copy.encoder = encoder
        if copy.bodyValue != nil {
            copy.encodeBody()
        }
        return copy
    }

    // MARK: - Logging

    /// Sets how much `LoggingInterceptor` logs for this request.
    /// - Parameter level: The log level to use for this request.
    /// - Returns: A new builder with the log level set
    public func logLevel(_ level: LogLevel) -> RequestBuilder {
        var copy = self
        copy.logLevel = level
        return copy
    }

    /// Stops `LoggingInterceptor` from logging this request.
    ///
    /// Use it for requests that carry credentials or personal data
    /// (login, signup, token refresh, payments).
    /// - Returns: A new builder with logging disabled
    public func noLogging() -> RequestBuilder {
        var copy = self
        copy.loggingEnabled = false
        return copy
    }

    // MARK: - Authentication

    /// Sends this request without the user's access token, and reports a 401 as
    /// `.unauthorized` instead of starting a token refresh.
    ///
    /// Use it for endpoints that authenticate some other way: login, signup, token refresh.
    /// - Returns: A new builder that doesn't use the access token
    public func noAuthentication() -> RequestBuilder {
        var copy = self
        copy.requiresAuthentication = false
        return copy
    }

    // MARK: - Convenience Methods

    /// Sends this request with its own `Authorization` header.
    ///
    /// The header is kept as is: `AuthInterceptor` and `RefreshTokenInterceptor` don't replace it
    /// with the user's token, and a 401 on it is reported instead of starting a token refresh.
    /// The same applies to an `Authorization` header in any endpoint's `headers`.
    /// - Parameters:
    ///   - token: The access token
    ///   - scheme: The auth scheme (default: Bearer)
    /// - Returns: A new builder with the header added
    public func authorize(_ token: String, scheme: String = "Bearer") -> RequestBuilder {
        header("Authorization", "\(scheme) \(token)")
    }

    /// Sets Content-Type to application/x-www-form-urlencoded
    /// - Returns: A new builder with appropriate header
    public func formURLEncoded() -> RequestBuilder {
        header("Content-Type", "application/x-www-form-urlencoded")
    }

    /// Adds If-None-Match header for conditional requests
    ///
    /// When the resource hasn't changed, the server replies `304 Not Modified`, which arrives as
    /// an error with `isNotModified == true`: keep using the copy you have.
    /// - Parameter etag: The ETag to check against
    /// - Returns: A new builder with the header added
    public func ifNoneMatch(_ etag: String) -> RequestBuilder {
        header("If-None-Match", etag)
    }

    /// Sets Accept-Language header
    /// - Parameter language: The language string (e.g., "en-US")
    /// - Returns: A new builder with the header added
    public func acceptLanguage(_ language: String) -> RequestBuilder {
        header("Accept-Language", language)
    }
}

// MARK: - Helpers

extension RequestBuilder {

    /// Sets a header, removing any other spelling of its name first (#93). `URLRequest` treats
    /// names case-insensitively, so two spellings would compete, and which one was sent
    /// depended on dictionary order.
    private mutating func setHeader(_ key: String, _ value: String) {
        var newHeaders = headers ?? [:]
        for existing in Array(newHeaders.keys) where existing.caseInsensitiveCompare(key) == .orderedSame {
            newHeaders[existing] = nil
        }
        newHeaders[key] = value
        headers = newHeaders
    }

    /// Encodes `bodyValue` with the current encoder. If it can't be encoded, the body is
    /// cleared and the error kept, so the client refuses to send the request.
    private mutating func encodeBody() {
        guard let bodyValue else { return }
        do {
            body = try encoder.encode(bodyValue.value)
            bodyEncodingError = nil
        } catch {
            body = nil
            bodyEncodingError = String(describing: error)
        }
    }
}

/// The value given to `body(_:)`, kept for re-encoding when the encoder changes.
///
/// `@unchecked Sendable` because `Encodable` values needn't be `Sendable`. It's only read
/// synchronously by `body(_:)` and `encoder(_:)`, which is when the value was already being
/// read before #95. A value type is a private copy; a class instance must not be mutated
/// while a builder that holds it is being configured, as was already the case for `body(_:)`.
private struct EncodableBody: @unchecked Sendable {
    let value: any Encodable
}

// MARK: - Shorthand

/// Lets a request be written as `.get("/users")` wherever an `Endpoint` is expected:
/// ```swift
/// let users: [User] = try await client.send(.get("/users").query("page", "2"))
/// ```
public extension Endpoint where Self == RequestBuilder {
    /// A GET request builder.
    static func get(_ path: String) -> RequestBuilder { RequestBuilder.get(path) }

    /// A POST request builder.
    static func post(_ path: String) -> RequestBuilder { RequestBuilder.post(path) }

    /// A PUT request builder.
    static func put(_ path: String) -> RequestBuilder { RequestBuilder.put(path) }

    /// A DELETE request builder.
    static func delete(_ path: String) -> RequestBuilder { RequestBuilder.delete(path) }

    /// A PATCH request builder.
    static func patch(_ path: String) -> RequestBuilder { RequestBuilder.patch(path) }
}
