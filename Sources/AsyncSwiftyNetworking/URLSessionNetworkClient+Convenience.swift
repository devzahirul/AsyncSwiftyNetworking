import Foundation

// MARK: - URLSessionNetworkClient Convenience Extensions

public extension URLSessionNetworkClient {

    // MARK: - Properties for Test Introspection

    /// The configured base URL, if any
    var baseURL: String? {
        storedBaseURL
    }

    /// Whether this client has a logging interceptor configured
    var hasLoggingInterceptor: Bool {
        requestInterceptors.contains { $0 is LoggingInterceptor }
            || responseInterceptors.contains { $0 is LoggingInterceptor }
    }

    /// Whether this client has an auth interceptor configured
    var hasAuthInterceptor: Bool {
        requestInterceptors.contains { $0 is AuthInterceptor || $0 is RefreshTokenInterceptor }
    }

    /// Whether this client has a refresh token interceptor configured
    var hasRefreshInterceptor: Bool {
        responseInterceptors.contains { $0 is RefreshTokenInterceptor }
    }

    // MARK: - Quick Setup Factory Methods

    /// Convenience initializer with common interceptors.
    /// - Parameters:
    ///   - enableLogging: Whether to enable request/response logging. Default is `false`; turn
    ///     it on for debug builds only.
    ///   - configuration: Timeouts, caching and retries.
    ///   - tokenStorage: Where the access token comes from. Default is
    ///     `TokenStorageContainer.shared`.
    ///   - session: The session that sends requests. Default is `URLSession.shared`; pass a
    ///     test double in tests.
    /// - Returns: A configured URLSessionNetworkClient instance.
    static func withDefaultInterceptors(
        enableLogging: Bool = false,
        configuration: NetworkConfiguration = .default,
        tokenStorage: TokenStorage = TokenStorageContainer.shared,
        session: any URLSessionProtocol = URLSession.shared
    ) -> URLSessionNetworkClient {
        var requestInterceptors: [RequestInterceptor] = [AuthInterceptor(storage: tokenStorage)]
        var responseInterceptors: [ResponseInterceptor] = []

        if enableLogging {
            let loggingInterceptor = LoggingInterceptor(level: .verbose)
            requestInterceptors.append(loggingInterceptor)
            responseInterceptors.append(loggingInterceptor)
        }

        return URLSessionNetworkClient(
            session: session,
            configuration: configuration,
            requestInterceptors: requestInterceptors,
            responseInterceptors: responseInterceptors
        )
    }

    /// Convenience initializer with common interceptors, using `TokenStorageContainer.shared`
    /// and `URLSession.shared`.
    ///
    /// Kept with its 2.1.0 signature, so code that refers to it by name still compiles (#71).
    static func withDefaultInterceptors(
        enableLogging: Bool = false,
        configuration: NetworkConfiguration = .default
    ) -> URLSessionNetworkClient {
        withDefaultInterceptors(
            enableLogging: enableLogging,
            configuration: configuration,
            tokenStorage: TokenStorageContainer.shared,
            session: URLSession.shared
        )
    }

    /// Creates a client with minimal configuration - perfect for quick prototyping
    /// - Parameters:
    ///   - baseURL: The base URL for all requests
    ///   - logging: Whether to enable request/response logging
    ///   - session: Optional custom URLSession (default: shared)
    /// - Returns: A configured URLSessionNetworkClient
    static func quick(
        baseURL: String,
        logging: Bool = false,
        session: any URLSessionProtocol = URLSession.shared
    ) -> URLSessionNetworkClient {
        var requestInterceptors: [RequestInterceptor] = []
        var responseInterceptors: [ResponseInterceptor] = []

        if logging {
            let loggingInterceptor = LoggingInterceptor(level: .verbose)
            requestInterceptors.append(loggingInterceptor)
            responseInterceptors.append(loggingInterceptor)
        }

        return URLSessionNetworkClient(
            session: session,
            configuration: .default,
            requestInterceptors: requestInterceptors,
            responseInterceptors: responseInterceptors,
            baseURL: baseURL
        )
    }

    /// Creates a client with authentication support including auto token refresh
    /// - Parameters:
    ///   - baseURL: The base URL for all requests
    ///   - tokenStorage: Storage for managing auth tokens
    ///   - refreshHandler: Handler for refreshing expired tokens
    ///   - logging: Whether to enable logging
    ///   - session: The session that sends requests. Default is `URLSession.shared`.
    /// - Returns: A configured URLSessionNetworkClient
    static func withAuth(
        baseURL: String,
        tokenStorage: TokenStorage,
        refreshHandler: TokenRefreshHandler,
        logging: Bool = false,
        session: any URLSessionProtocol = URLSession.shared
    ) -> URLSessionNetworkClient {
        withAuth(
            baseURL: baseURL,
            tokenStorage: tokenStorage,
            refreshHandler: refreshHandler,
            logging: logging,
            configuration: .default,
            session: session
        )
    }

    /// Creates a client with authentication, auto token refresh, and a custom network configuration.
    static func withAuth(
        baseURL: String,
        tokenStorage: TokenStorage,
        refreshHandler: TokenRefreshHandler,
        logging: Bool = false,
        configuration: NetworkConfiguration,
        session: any URLSessionProtocol = URLSession.shared
    ) -> URLSessionNetworkClient {
        // Send the token only to the API's own host. Fail closed on malformed/hostless base URLs
        // instead of passing `nil` (which allows any HTTPS host).
        let apiHosts: Set<String>
        if let host = URLComponents(string: baseURL)?.host, !host.isEmpty {
            apiHosts = [host.lowercased()]
        } else {
            apiHosts = []
        }
        // It also attaches the token, so an `AuthInterceptor` would only read the storage twice (#61).
        let refreshInterceptor = RefreshTokenInterceptor(
            tokenStorage: tokenStorage,
            refreshHandler: refreshHandler,
            allowedHosts: apiHosts
        )

        var requestInterceptors: [RequestInterceptor] = [refreshInterceptor]
        var responseInterceptors: [ResponseInterceptor] = [refreshInterceptor]

        if logging {
            let loggingInterceptor = LoggingInterceptor(level: .verbose)
            requestInterceptors.append(loggingInterceptor)
            responseInterceptors.append(loggingInterceptor)
        }

        return URLSessionNetworkClient(
            session: session,
            configuration: configuration,
            requestInterceptors: requestInterceptors,
            responseInterceptors: responseInterceptors,
            baseURL: baseURL
        )
    }

    /// Creates a client with authentication support, using `URLSession.shared`.
    ///
    /// Kept with its 2.1.0 signature, so code that refers to it by name still compiles (#71).
    static func withAuth(
        baseURL: String,
        tokenStorage: TokenStorage,
        refreshHandler: TokenRefreshHandler,
        logging: Bool = false
    ) -> URLSessionNetworkClient {
        withAuth(
            baseURL: baseURL,
            tokenStorage: tokenStorage,
            refreshHandler: refreshHandler,
            logging: logging,
            session: URLSession.shared
        )
    }

    /// Creates a client optimized for mobile networks with retry support, using `URLSession.shared`.
    ///
    /// Kept with its 2.1.0 signature, so code that refers to it by name still compiles (#71).
    static func mobile(baseURL: String) -> URLSessionNetworkClient {
        mobile(baseURL: baseURL, session: URLSession.shared)
    }

    /// Creates a client optimized for mobile networks with retry support
    /// - Parameters:
    ///   - baseURL: The base URL for all requests
    ///   - session: The session that sends requests. Default is `URLSession.shared`.
    /// - Returns: A configured URLSessionNetworkClient with mobile optimizations
    static func mobile(baseURL: String, session: any URLSessionProtocol = URLSession.shared) -> URLSessionNetworkClient {
        return URLSessionNetworkClient(
            session: session,
            configuration: .mobile,
            requestInterceptors: [],
            responseInterceptors: [],
            baseURL: baseURL
        )
    }

    /// Creates a custom client with user-provided interceptors
    /// - Parameters:
    ///   - baseURL: The base URL for all requests
    ///   - requestInterceptors: Custom request interceptors
    ///   - responseInterceptors: Custom response interceptors
    ///   - configuration: Network configuration (default: .default)
    ///   - session: The session that sends requests. Default is `URLSession.shared`.
    /// - Returns: A configured URLSessionNetworkClient
    static func custom(
        baseURL: String,
        requestInterceptors: [RequestInterceptor],
        responseInterceptors: [ResponseInterceptor] = [],
        configuration: NetworkConfiguration = .default,
        session: any URLSessionProtocol = URLSession.shared
    ) -> URLSessionNetworkClient {
        return URLSessionNetworkClient(
            session: session,
            configuration: configuration,
            requestInterceptors: requestInterceptors,
            responseInterceptors: responseInterceptors,
            baseURL: baseURL
        )
    }

    /// Creates a custom client with user-provided interceptors, using `URLSession.shared`.
    ///
    /// Kept with its 2.1.0 signature, so code that refers to it by name still compiles (#71).
    static func custom(
        baseURL: String,
        requestInterceptors: [RequestInterceptor],
        responseInterceptors: [ResponseInterceptor] = [],
        configuration: NetworkConfiguration = .default
    ) -> URLSessionNetworkClient {
        custom(
            baseURL: baseURL,
            requestInterceptors: requestInterceptors,
            responseInterceptors: responseInterceptors,
            configuration: configuration,
            session: URLSession.shared
        )
    }

    /// Performs a request using the configured base URL
    /// - Parameter endpoint: The endpoint to request
    /// - Returns: The decoded response
    func request<T: HTTPResponseDecodable>(_ endpoint: Endpoint) async throws -> T {
        guard let baseURL = storedBaseURL else {
            throw NetworkError.invalidURL
        }
        return try await request(endpoint, baseUrl: baseURL)
    }

    /// Performs a request and returns a Result (non-throwing alternative)
    /// - Parameter endpoint: The endpoint to request
    /// - Returns: Result containing either the decoded response or a NetworkError
    func requestResult<T: HTTPResponseDecodable>(_ endpoint: Endpoint) async -> Result<T, NetworkError> {
        do {
            let response: T = try await request(endpoint)
            return .success(response)
        } catch let error as NetworkError {
            return .failure(error)
        } catch is CancellationError {
            // The caller went away (for example, a view's `.task` was cancelled). Report it as a
            // cancellation, which UIs ignore, not as a failure to show.
            return .failure(.cancelled)
        } catch {
            return .failure(.underlying(error.localizedDescription))
        }
    }

    /// Performs a paginated request using the configured base URL
    /// - Parameters:
    ///   - endpoint: The endpoint to request
    ///   - pagination: The pagination parameters
    /// - Returns: A paginated response containing the decoded items
    func requestPaginated<T: Decodable>(_ endpoint: Endpoint, pagination: PaginationParams) async throws -> PaginatedResponse<T> {
        guard let baseURL = storedBaseURL else {
            throw NetworkError.invalidURL
        }
        return try await requestPaginated(endpoint, baseUrl: baseURL, pagination: pagination)
    }

    /// Performs an upload using the configured base URL
    /// - Parameters:
    ///   - endpoint: The endpoint to upload to
    ///   - formData: The multipart form data
    /// - Returns: The decoded response
    func upload<T: HTTPResponseDecodable>(_ endpoint: Endpoint, formData: MultipartFormData) async throws -> T {
        guard let baseURL = storedBaseURL else {
            throw NetworkError.invalidURL
        }
        return try await upload(endpoint, baseUrl: baseURL, formData: formData)
    }

    /// Performs a request expecting no response body (for 204 No Content, etc.)
    /// - Parameter endpoint: The endpoint to request
    func requestVoid(_ endpoint: Endpoint) async throws {
        guard let baseURL = storedBaseURL else {
            throw NetworkError.invalidURL
        }
        let _: VoidResponse = try await request(endpoint, baseUrl: baseURL)
    }

    /// Performs a request and returns raw Data (no decoding)
    /// - Parameter endpoint: The endpoint to request
    /// - Returns: The raw response data
    func requestData(_ endpoint: Endpoint) async throws -> Data {
        guard let baseURL = storedBaseURL else {
            throw NetworkError.invalidURL
        }
        let response: RawDataResponse = try await request(endpoint, baseUrl: baseURL)
        return response.data
    }
}

// MARK: - Supporting Types

/// Response type for raw data requests
///
/// The client fills it with the raw response body; it can't be decoded from JSON.
public struct RawDataResponse: HTTPResponseDecodable {
    public let data: Data
    public var statusCode: Int?

    /// Always throws: a `RawDataResponse` holds the raw body, which only the client can provide.
    /// Before 2.1 this returned empty data, so decoding one silently lost the body.
    public init(from decoder: Decoder) throws {
        throw DecodingError.dataCorrupted(DecodingError.Context(
            codingPath: decoder.codingPath,
            debugDescription: "RawDataResponse holds the raw response body and can't be decoded from JSON. "
                + "Use URLSessionNetworkClient.data(_:) or send(_:as: RawDataResponse.self)."
        ))
    }

    init(data: Data, statusCode: Int?) {
        self.data = data
        self.statusCode = statusCode
    }
}

/// Response type for void requests (no body expected)
///
/// The client never decodes the body for this type, so empty responses such as
/// `204 No Content` succeed.
public struct VoidResponse: HTTPResponseDecodable {
    public var statusCode: Int?

    public init(from decoder: Decoder) throws {
        self.statusCode = nil
    }

    init(statusCode: Int?) {
        self.statusCode = statusCode
    }
}
