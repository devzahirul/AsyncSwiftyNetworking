import Foundation

// MARK: - API Error Response

/// Standard error response structure from APIs
internal struct APIErrorResponse: Decodable, Sendable {
    let message: String?
    let code: String?
    let details: [String: String]?
    let errors: [String: [String]]?

    var combinedMessage: String? {
        var parts: [String] = []

        if let message, !message.isEmpty {
            parts.append(message)
        }

        if let errors, !errors.isEmpty {
            let formatted = errors.keys.sorted().compactMap { key -> String? in
                guard let messages = errors[key], !messages.isEmpty else {
                    return nil
                }
                return "\(key): \(messages.joined(separator: " "))"
            }
            parts.append(contentsOf: formatted)
        }

        if let details, !details.isEmpty {
            let formatted = details.keys.sorted().map { key in
                let value = details[key] ?? ""
                return value.isEmpty ? key : "\(key): \(value)"
            }
            parts.append(contentsOf: formatted)
        }

        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }
}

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

    private let session: any URLSessionProtocol
    private let decoder: JSONDecoder
    private let configuration: NetworkConfiguration
    private let requestInterceptors: [RequestInterceptor]
    private let responseInterceptors: [ResponseInterceptor]
    private let retryExecutor = RetryExecutor()

    // Internal properties for convenience extensions
    internal let storedBaseURL: String?
    internal let storedHasLoggingInterceptor: Bool
    internal let storedHasAuthInterceptor: Bool
    internal let storedHasRefreshInterceptor: Bool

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
        self.storedHasLoggingInterceptor = false
        self.storedHasAuthInterceptor = false
        self.storedHasRefreshInterceptor = false
    }

    /// Internal initializer with full configuration for convenience factory methods.
    internal init(
        session: any URLSessionProtocol = URLSession.shared,
        configuration: NetworkConfiguration = .default,
        decoder: JSONDecoder = URLSessionNetworkClient.defaultDecoder,
        requestInterceptors: [RequestInterceptor] = [],
        responseInterceptors: [ResponseInterceptor] = [],
        baseURL: String?,
        hasLoggingInterceptor: Bool,
        hasAuthInterceptor: Bool,
        hasRefreshInterceptor: Bool
    ) {
        self.session = session
        self.configuration = configuration
        self.decoder = decoder
        self.requestInterceptors = requestInterceptors
        self.responseInterceptors = responseInterceptors
        self.storedBaseURL = baseURL
        self.storedHasLoggingInterceptor = hasLoggingInterceptor
        self.storedHasAuthInterceptor = hasAuthInterceptor
        self.storedHasRefreshInterceptor = hasRefreshInterceptor
    }

    /// Convenience initializer with common interceptors.
    /// - Parameter enableLogging: Whether to enable request/response logging. Default is `false`;
    ///   turn it on for debug builds only.
    /// - Returns: A configured URLSessionNetworkClient instance.
    public static func withDefaultInterceptors(
        enableLogging: Bool = false,
        configuration: NetworkConfiguration = .default
    ) -> URLSessionNetworkClient {
        var requestInterceptors: [RequestInterceptor] = [AuthInterceptor()]
        var responseInterceptors: [ResponseInterceptor] = []

        if enableLogging {
            let loggingInterceptor = LoggingInterceptor(level: .verbose)
            requestInterceptors.append(loggingInterceptor)
            responseInterceptors.append(loggingInterceptor)
        }

        return URLSessionNetworkClient(
            configuration: configuration,
            requestInterceptors: requestInterceptors,
            responseInterceptors: responseInterceptors
        )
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

        var existingItems = urlComponents.queryItems ?? []
        existingItems.append(contentsOf: pagination.queryItems)
        urlComponents.queryItems = existingItems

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

    private func buildRequest(for endpoint: Endpoint, baseUrl: String) throws -> URLRequest {
        guard var urlComponents = URLComponents(string: baseUrl) else {
            throw NetworkError.invalidURL
        }
        urlComponents.path = urlComponents.path.appending(endpoint.path)
        urlComponents.queryItems = endpoint.queryItems

        guard let url = urlComponents.url else {
            throw NetworkError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method.rawValue
        request.httpBody = endpoint.body
        request.timeoutInterval = endpoint.timeoutInterval ?? configuration.timeoutInterval
        request.cachePolicy = configuration.cachePolicy

        endpoint.headers?.forEach { key, value in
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

        return request
    }

    private func performWithRetry<T: HTTPResponseDecodable>(_ request: URLRequest) async throws -> NetworkResult<T> {
        if configuration.retryPolicy == .none {
            return try await perform(request)
        }

        return try await retryExecutor.execute(with: configuration.retryPolicy) {
            try await self.perform(request)
        }
    }

    /// Maximum number of retry attempts for token refresh
    private static let maxTokenRefreshRetries = 1

    private func perform<T: HTTPResponseDecodable>(
        _ request: URLRequest,
        tokenRefreshRetryCount: Int = 0
    ) async throws -> NetworkResult<T> {
        let startTime = Date()
        let sentRequest = try await applyRequestInterceptors(to: request)
        let (data, httpResponse) = try await send(sentRequest)

        let interceptedData: Data
        do {
            interceptedData = try await applyResponseInterceptors(to: data, response: httpResponse, request: sentRequest)
        } catch RefreshTokenError.tokenRefreshed {
            // Token was successfully refreshed - retry the original request
            // Use a retry guard to prevent infinite loops
            guard tokenRefreshRetryCount < Self.maxTokenRefreshRetries else {
                throw NetworkError.unauthorized
            }
            // Retry with the original request (interceptors will add new token)
            return try await perform(request, tokenRefreshRetryCount: tokenRefreshRetryCount + 1)
        }

        try validateStatus(of: httpResponse, data: interceptedData)
        let decodedResponse: T = try decode(interceptedData, response: httpResponse)

        return NetworkResult(
            data: decodedResponse,
            statusCode: httpResponse.statusCode,
            headers: httpResponse.allHeaderFields as? [String: String] ?? [:],
            url: httpResponse.url,
            duration: Date().timeIntervalSince(startTime)
        )
    }

    /// Runs the request interceptors in order.
    private func applyRequestInterceptors(to request: URLRequest) async throws -> URLRequest {
        var interceptedRequest = request
        for interceptor in requestInterceptors {
            interceptedRequest = try await interceptor.intercept(interceptedRequest)
        }
        return interceptedRequest
    }

    /// Sends the request and maps transport errors to `NetworkError`.
    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse

        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError {
            throw NetworkError.from(urlError)
        } catch {
            throw NetworkError.underlying(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw NetworkError.unknown
        }
        return (data, httpResponse)
    }

    /// Runs the response interceptors in order.
    /// `RefreshTokenError.tokenRefreshed` propagates so `perform` can retry the request.
    private func applyResponseInterceptors(
        to data: Data,
        response: HTTPURLResponse,
        request: URLRequest
    ) async throws -> Data {
        var interceptedData = data
        for interceptor in responseInterceptors {
            interceptedData = try await interceptor.intercept(response, data: interceptedData, for: request)
        }
        return interceptedData
    }

    /// Throws the matching `NetworkError` for a status code outside 200...299.
    private func validateStatus(of response: HTTPURLResponse, data: Data) throws {
        switch response.statusCode {
        case 200...299:
            return
        case 401:
            throw NetworkError.unauthorized
        case 404:
            throw NetworkError.notFound
        case 429:
            let retryAfter = response.value(forHTTPHeaderField: "Retry-After")
                .flatMap { TimeInterval($0) }
            throw NetworkError.rateLimited(retryAfter: retryAfter)
        default:
            // Try to parse error message from response body
            let errorMessage = (try? decoder.decode(APIErrorResponse.self, from: data))?.combinedMessage
            throw NetworkError.serverError(
                statusCode: response.statusCode,
                message: errorMessage,
                data: data
            )
        }
    }

    /// Decodes the response body, or wraps the raw bytes when `T` is `RawDataResponse`.
    private func decode<T: HTTPResponseDecodable>(_ data: Data, response: HTTPURLResponse) throws -> T {
        if T.self == RawDataResponse.self,
           let raw = RawDataResponse(data: data, statusCode: response.statusCode) as? T {
            return raw
        }
        do {
            var decodedResponse = try decoder.decode(T.self, from: data)
            decodedResponse.statusCode = response.statusCode
            return decodedResponse
        } catch {
            throw NetworkError.decodingError(error.localizedDescription)
        }
    }
}
