import Foundation

/// Generic Network Service that works with any HTTPResponseDecodable type
/// User only needs to provide the endpoint
public final class GenericNetworkService<T: HTTPResponseDecodable>: @unchecked Sendable {

    private let endpoint: RequestBuilder
    private let client: LazyNetworkClient

    /// Initialize with an endpoint. The client is resolved from `container` the first time it's
    /// needed, as a registered `URLSessionNetworkClient`, and uses that client's base URL.
    /// - Parameters:
    ///   - endpoint: The request builder for this resource
    ///   - container: The DI container to resolve the client from. Default is `DI.shared`.
    public init(_ endpoint: RequestBuilder, container: DI = .shared) {
        self.endpoint = endpoint
        self.client = LazyNetworkClient(container: container)
    }

    /// Initialize with an endpoint, resolving the client from `DI.shared`.
    ///
    /// Kept with its 2.1.0 signature, so code that refers to it by name still compiles (#71).
    public init(_ endpoint: RequestBuilder) {
        self.endpoint = endpoint
        self.client = LazyNetworkClient(container: .shared)
    }

    /// Initialize with an endpoint and a client with a base URL.
    /// - Parameters:
    ///   - endpoint: The request builder for this resource
    ///   - client: A pre-configured network client
    public init(_ endpoint: RequestBuilder, client: URLSessionNetworkClient) {
        self.endpoint = endpoint
        self.client = LazyNetworkClient(.urlSession(client))
    }

    /// Initialize with an endpoint and any `NetworkClient`, such as a test double, sending
    /// requests to `baseURL`.
    /// - Parameters:
    ///   - endpoint: The request builder for this resource
    ///   - client: The client that sends the request
    ///   - baseURL: The base URL for the request
    public init(_ endpoint: RequestBuilder, client: any NetworkClient, baseURL: String) {
        self.endpoint = endpoint
        self.client = LazyNetworkClient(.client(client, baseURL: baseURL))
    }

    /// Fetch the resource
    /// - Throws: `NetworkError` if the request fails or if the network client is not configured
    public func fetch() async throws -> T {
        try await client.request(endpoint)
    }
}

// MARK: - List Service

/// Generic Network Service for fetching lists
public final class GenericListService<T: Decodable>: @unchecked Sendable {

    private let endpoint: RequestBuilder
    private let client: LazyNetworkClient

    /// Initialize with an endpoint. The client is resolved from `container` the first time it's
    /// needed, as a registered `URLSessionNetworkClient`, and uses that client's base URL.
    /// - Parameters:
    ///   - endpoint: The request builder for this resource
    ///   - container: The DI container to resolve the client from. Default is `DI.shared`.
    public init(_ endpoint: RequestBuilder, container: DI = .shared) {
        self.endpoint = endpoint
        self.client = LazyNetworkClient(container: container)
    }

    /// Initialize with an endpoint, resolving the client from `DI.shared`.
    ///
    /// Kept with its 2.1.0 signature, so code that refers to it by name still compiles (#71).
    public init(_ endpoint: RequestBuilder) {
        self.endpoint = endpoint
        self.client = LazyNetworkClient(container: .shared)
    }

    /// Initialize with an endpoint and a client with a base URL.
    /// - Parameters:
    ///   - endpoint: The request builder for this resource
    ///   - client: A pre-configured network client
    public init(_ endpoint: RequestBuilder, client: URLSessionNetworkClient) {
        self.endpoint = endpoint
        self.client = LazyNetworkClient(.urlSession(client))
    }

    /// Initialize with an endpoint and any `NetworkClient`, such as a test double, sending
    /// requests to `baseURL`.
    /// - Parameters:
    ///   - endpoint: The request builder for this resource
    ///   - client: The client that sends the request
    ///   - baseURL: The base URL for the request
    public init(_ endpoint: RequestBuilder, client: any NetworkClient, baseURL: String) {
        self.endpoint = endpoint
        self.client = LazyNetworkClient(.client(client, baseURL: baseURL))
    }

    /// Fetch the list of resources
    /// - Throws: `NetworkError` if the request fails or if the network client is not configured
    public func fetch() async throws -> [T] {
        let response: ArrayResponse<T> = try await client.request(endpoint)
        return response.items
    }
}

// MARK: - Lazy Network Client

/// The client a generic service sends requests with: one it was given, or one resolved from a
/// DI container on first use and then reused.
///
/// The services' methods can run on several threads at once (for example, two overlapping
/// loads). The lock makes the first resolution and later reads safe. Resolution runs outside
/// the lock because it may call DI factories.
final class LazyNetworkClient: @unchecked Sendable {

    /// A client and where its requests go.
    enum Target {
        /// A `URLSessionNetworkClient`, sending to its own base URL.
        case urlSession(URLSessionNetworkClient)
        /// Any client, sending to `baseURL`.
        case client(any NetworkClient, baseURL: String)
    }

    private let lock = NSLock()
    private var target: Target?
    private let container: DI

    /// A client resolved from `container` on first use.
    init(container: DI) {
        self.container = container
    }

    /// A fixed client. The container is never used.
    init(_ target: Target) {
        self.target = target
        self.container = .shared
    }

    /// Returns the client, resolving it the first time. If two threads resolve at once, both
    /// get the instance stored first.
    func get() throws -> Target {
        lock.lock()
        if let target {
            lock.unlock()
            return target
        }
        lock.unlock()

        let resolved: Target
        do {
            resolved = .urlSession(try container.resolveOrThrow(URLSessionNetworkClient.self))
        } catch let error as DIError {
            throw NetworkError.underlying(error.description)
        }

        lock.lock()
        defer { lock.unlock() }
        if let target {
            return target
        }
        target = resolved
        return resolved
    }

    /// Sends `endpoint` with the client, to its base URL.
    func request<Response: HTTPResponseDecodable>(_ endpoint: Endpoint) async throws -> Response {
        switch try get() {
        case .urlSession(let client):
            return try await client.request(endpoint)
        case .client(let client, let baseURL):
            return try await client.request(endpoint, baseUrl: baseURL)
        }
    }
}
