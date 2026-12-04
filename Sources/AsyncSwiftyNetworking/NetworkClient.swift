import Foundation

// MARK: - Network Client Protocol

/// A protocol that defines the behavior of a network client.
/// Supports standard requests, paginated requests, and file uploads.
public protocol NetworkClient: Sendable {
    /// Performs a network request for the given endpoint.
    /// - Parameters:
    ///   - endpoint: The endpoint to request.
    ///   - baseUrl: The base URL for the API.
    /// - Returns: The decoded response.
    func request<T: HTTPResponseDecodable>(_ endpoint: Endpoint, baseUrl: String) async throws -> T

    /// Performs a paginated request.
    /// - Parameters:
    ///   - endpoint: The endpoint to request.
    ///   - baseUrl: The base URL for the API.
    ///   - pagination: The pagination parameters.
    /// - Returns: A paginated response containing the decoded items.
    func requestPaginated<T: Decodable>(
        _ endpoint: Endpoint,
        baseUrl: String,
        pagination: PaginationParams
    ) async throws -> PaginatedResponse<T>

    /// Uploads files with multipart/form-data.
    /// - Parameters:
    ///   - endpoint: The endpoint to upload to.
    ///   - baseUrl: The base URL for the API.
    ///   - formData: The multipart form data containing files and fields.
    /// - Returns: The decoded response.
    func upload<T: HTTPResponseDecodable>(_ endpoint: Endpoint, baseUrl: String, formData: MultipartFormData) async throws -> T

    /// Performs a network request and returns metadata including duration and headers.
    /// - Parameters:
    ///   - endpoint: The endpoint to request.
    ///   - baseUrl: The base URL for the API.
    /// - Returns: The decoded response wrapped in NetworkResult.
    func requestWithMetadata<T: HTTPResponseDecodable>(
        _ endpoint: Endpoint,
        baseUrl: String
    ) async throws -> NetworkResult<T>
}

// MARK: - URLSession Network Client

/// A concrete implementation of `NetworkClient` using `URLSession`.
/// Supports dependency injection for testing, configurable retry policies, and interceptor chains.
public final class URLSessionNetworkClient: NetworkClient, @unchecked Sendable {

    // MARK: - Properties

    // Internal (not private) so the request pipeline in URLSessionNetworkClient+Pipeline.swift can use them.
    let session: any URLSessionProtocol
    let decoder: JSONDecoder
    private let configuration: NetworkConfiguration
    let requestInterceptors: [RequestInterceptor]
    let responseInterceptors: [ResponseInterceptor]
    private let retryExecutor = RetryExecutor()

    // Internal properties for convenience extensions
    internal let storedBaseURL: String?

    /// Shared decoder to avoid recreating it multiple times.
    public static let defaultDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    /// Shared encoder to avoid recreating it multiple times.
    public static let defaultEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()

    // MARK: - Initialization

    /// Creates a new URLSessionNetworkClient.
    /// - Parameters:
    ///   - session: The URLSession to use. Accepts any `URLSessionProtocol` for testing.
    ///   - configuration: The network configuration including timeouts and retry policies.
    ///   - decoder: The JSON decoder.
    ///   - requestInterceptors: Interceptors applied before sending requests.
    ///   - responseInterceptors: Interceptors applied after receiving responses.
    public init(
        session: any URLSessionProtocol = URLSession.shared,
        configuration: NetworkConfiguration = .default,
        decoder: JSONDecoder = URLSessionNetworkClient.defaultDecoder,
        requestInterceptors: [RequestInterceptor] = [],
        responseInterceptors: [ResponseInterceptor] = []
    ) {
        self.session = session
        self.configuration = configuration
        self.decoder = decoder
        self.requestInterceptors = requestInterceptors
        self.responseInterceptors = responseInterceptors
        self.storedBaseURL = nil
    }

    /// Creates a client for one API, so requests don't need a base URL each time.
    ///
    /// ```swift
    /// let client = URLSessionNetworkClient(
    ///     baseURL: URL(string: "https://api.example.com/v1")!,
    ///     requestInterceptors: [AuthInterceptor(storage: storage)]
    /// )
    /// let user: User = try await client.request(RequestBuilder.get("/me"))
    /// ```
    /// - Parameters:
    ///   - baseURL: The API's base URL. Endpoint paths are appended to it.
    ///   - session: The URLSession to use. Accepts any `URLSessionProtocol` for testing.
    ///   - configuration: The network configuration including timeouts and retry policies.
    ///   - decoder: The JSON decoder.
    ///   - requestInterceptors: Interceptors applied before sending requests.
    ///   - responseInterceptors: Interceptors applied after receiving responses.
    public convenience init(
        baseURL: URL,
        session: any URLSessionProtocol = URLSession.shared,
        configuration: NetworkConfiguration = .default,
        decoder: JSONDecoder = URLSessionNetworkClient.defaultDecoder,
        requestInterceptors: [RequestInterceptor] = [],
        responseInterceptors: [ResponseInterceptor] = []
    ) {
        self.init(
            session: session,
            configuration: configuration,
            decoder: decoder,
            requestInterceptors: requestInterceptors,
            responseInterceptors: responseInterceptors,
            baseURL: baseURL.absoluteString
        )
    }

    /// Internal initializer with full configuration for convenience factory methods.
    internal init(
        session: any URLSessionProtocol = URLSession.shared,
        configuration: NetworkConfiguration = .default,
        decoder: JSONDecoder = URLSessionNetworkClient.defaultDecoder,
        requestInterceptors: [RequestInterceptor] = [],
        responseInterceptors: [ResponseInterceptor] = [],
        baseURL: String?
    ) {
        self.session = session
        self.configuration = configuration
        self.decoder = decoder
        self.requestInterceptors = requestInterceptors
        self.responseInterceptors = responseInterceptors
        self.storedBaseURL = baseURL
    }

    // MARK: - Request

    public func request<T: HTTPResponseDecodable>(_ endpoint: Endpoint, baseUrl: String) async throws -> T {
        let request = try buildRequest(for: endpoint, baseUrl: baseUrl)
        let result: NetworkResult<T> = try await performWithRetry(request)
        return result.data
    }

    /// Performs a request and returns data with metadata
    /// - Parameters:
    ///   - endpoint: The endpoint to request.
    ///   - baseUrl: The base URL for the API.
    /// - Returns: The decoded response wrapped in NetworkResult.
    public func requestWithMetadata<T: HTTPResponseDecodable>(_ endpoint: Endpoint, baseUrl: String) async throws -> NetworkResult<T> {
        let request = try buildRequest(for: endpoint, baseUrl: baseUrl)
        return try await performWithRetry(request)
    }

    // MARK: - Paginated Request

    public func requestPaginated<T: Decodable>(
        _ endpoint: Endpoint,
        baseUrl: String,
        pagination: PaginationParams
    ) async throws -> PaginatedResponse<T> {
        var request = try buildRequest(for: endpoint, baseUrl: baseUrl)

        // Append pagination query items
        guard let url = request.url,
              var urlComponents = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw NetworkError.invalidURL
        }

        Self.setQueryItems((urlComponents.queryItems ?? []) + pagination.queryItems, on: &urlComponents)

        guard let paginatedURL = urlComponents.url else {
            throw NetworkError.invalidURL
        }

        request.url = paginatedURL
        let result: NetworkResult<PaginatedResponse<T>> = try await performWithRetry(request)
        return result.data
    }

    // MARK: - Upload

    public func upload<T: HTTPResponseDecodable>(_ endpoint: Endpoint, baseUrl: String, formData: MultipartFormData) async throws -> T {
        var request = try buildRequest(for: endpoint, baseUrl: baseUrl)
        request.httpBody = formData.finalize()
        request.setValue(formData.contentType, forHTTPHeaderField: "Content-Type")

        return (try await performWithRetry(request)).data
    }

    // MARK: - Private Helpers

    func buildRequest(for endpoint: Endpoint, baseUrl: String) throws -> URLRequest {
        if let builder = endpoint as? RequestBuilder, let reason = builder.bodyEncodingError {
            throw NetworkError.underlying("Couldn't encode the request body: \(reason)")
        }

        guard var urlComponents = URLComponents(string: baseUrl) else {
            throw NetworkError.invalidURL
        }

        // A query written into the path ("/search?q=swift") becomes query items. Both parts are
        // percent-encoded where needed, keeping escapes already there (issue #57), so "%20"
        // stays "%20" and an escaped "?" ("%3F") stays in the path.
        let pathParts = endpoint.path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let endpointPath = Self.encodingKeepingEscapes(pathParts.first ?? "", allowed: .urlPathAllowed)
        var pathQueryItems: [URLQueryItem] = []
        if pathParts.count > 1 {
            var query = URLComponents()
            query.percentEncodedQuery = Self.encodingKeepingEscapes(pathParts[1], allowed: .urlQueryAllowed)
            pathQueryItems = query.queryItems ?? []
        }

        // Work on the encoded path, so the base URL's own escapes ("/a%2Fb") survive too.
        urlComponents.percentEncodedPath = Self.joinPaths(urlComponents.percentEncodedPath, endpointPath)
        // Keep the base URL's own query (for example an API key), then the endpoint's items.
        Self.setQueryItems(
            (urlComponents.queryItems ?? []) + pathQueryItems + (endpoint.queryItems ?? []),
            on: &urlComponents
        )

        guard let url = urlComponents.url else {
            throw NetworkError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method.rawValue
        request.httpBody = endpoint.body
        request.timeoutInterval = endpoint.timeoutInterval ?? configuration.timeoutInterval
        request.cachePolicy = configuration.cachePolicy

        // Applied in sorted order: `setValue` treats names case-insensitively, so if an
        // endpoint's headers have two spellings of one name, the one that sorts last is sent,
        // the same every time instead of depending on dictionary order (#93).
        for (key, value) in (endpoint.headers ?? [:]).sorted(by: { $0.key < $1.key }) {
            request.setValue(value, forHTTPHeaderField: key)
        }

        // Add per-request logging configuration
        if !endpoint.loggingEnabled {
            request.setValue("false", forHTTPHeaderField: LoggingInterceptor.loggingEnabledHeader)
        } else {
            // Map LogLevel to header value
            let logLevelValue: String
            switch endpoint.logLevel {
            case .none: logLevelValue = "none"
            case .basic: logLevelValue = "basic"
            case .verbose: logLevelValue = "verbose"
            }
            request.setValue(logLevelValue, forHTTPHeaderField: LoggingInterceptor.logLevelHeader)
        }

        // Tell the auth interceptors to leave this request alone: it doesn't use the user's token,
        // or it brings its own credentials. The session token must never replace an Authorization
        // header the endpoint set itself, and a 401 on that header can't be fixed by a refresh.
        let bringsOwnCredentials = endpoint.headers?.keys.contains {
            $0.caseInsensitiveCompare("Authorization") == .orderedSame
        } ?? false
        if !endpoint.requiresAuthentication || bringsOwnCredentials {
            request.setValue("true", forHTTPHeaderField: AuthInterceptor.skipAuthenticationHeader)
        }

        return request
    }

    private func performWithRetry<T: HTTPResponseDecodable>(_ request: URLRequest) async throws -> NetworkResult<T> {
        try await withRetry(request) { try await self.perform(request) }
    }

    /// Runs `operation` under the configured retry policy.
    func withRetry<R>(_ request: URLRequest, _ operation: () async throws -> R) async throws -> R {
        do {
            if configuration.retryPolicy == .none {
                return try await operation()
            }
            return try await retryExecutor.execute(with: configuration.retryPolicy, request: request, operation: operation)
        } catch let failure as RetryableFailure {
            // Only the retry logic needs the details; callers get the NetworkError.
            throw failure.error
        }
    }

    /// Maximum number of retry attempts for token refresh
    static let maxTokenRefreshRetries = 1

    private func perform<T: HTTPResponseDecodable>(_ request: URLRequest) async throws -> NetworkResult<T> {
        let startTime = Date()
        let (data, httpResponse) = try await exchange(request)
        let decodedResponse: T = try decode(data, response: httpResponse)

        return NetworkResult(
            data: decodedResponse,
            statusCode: httpResponse.statusCode,
            headers: httpResponse.allHeaderFields as? [String: String] ?? [:],
            url: httpResponse.url,
            duration: Date().timeIntervalSince(startTime)
        )
    }

    /// Sends a request through the interceptors and checks its status, retrying once after a
    /// token refresh. Returns the response body as the response interceptors left it.
    func exchange(_ request: URLRequest, tokenRefreshRetryCount: Int = 0) async throws -> (Data, HTTPURLResponse) {
        let sentRequest = try await applyRequestInterceptors(to: request)
        // Internal headers are for the interceptors only; never send them.
        let (data, httpResponse) = try await transmit(Self.removingInternalHeaders(from: sentRequest))

        let interceptedData: Data
        do {
            interceptedData = try await applyResponseInterceptors(to: data, response: httpResponse, request: sentRequest)
        } catch RefreshTokenError.tokenRefreshed {
            // Token was successfully refreshed - retry the original request once.
            guard tokenRefreshRetryCount < Self.maxTokenRefreshRetries else {
                throw NetworkError.unauthorized
            }
            // Mark the retry so a 401 on it is reported instead of starting another refresh.
            // The request interceptors add the new token.
            var retry = request
            retry.setValue("true", forHTTPHeaderField: RefreshTokenInterceptor.refreshRetryHeader)
            return try await exchange(retry, tokenRefreshRetryCount: tokenRefreshRetryCount + 1)
        }

        try validateStatus(of: httpResponse, data: interceptedData)
        return (interceptedData, httpResponse)
    }
}
