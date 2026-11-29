import Foundation

/// Generic Network Service that works with any HTTPResponseDecodable type
/// User only needs to provide the endpoint
public final class GenericNetworkService<T: HTTPResponseDecodable>: @unchecked Sendable {
    
    private let endpoint: RequestBuilder
    private let client: LazyNetworkClient
    
    /// Initialize with an endpoint
    /// - Parameter endpoint: The request builder for this resource
    public init(_ endpoint: RequestBuilder) {
        self.endpoint = endpoint
        self.client = LazyNetworkClient()
    }
    
    /// Initialize with an endpoint and a pre-configured client (for testing)
    /// - Parameters:
    ///   - endpoint: The request builder for this resource
    ///   - client: A pre-configured network client
    public init(_ endpoint: RequestBuilder, client: URLSessionNetworkClient) {
        self.endpoint = endpoint
        self.client = LazyNetworkClient(client)
    }
    
    /// Fetch the resource
    /// - Throws: `NetworkError` if the request fails or if the network client is not configured
    public func fetch() async throws -> T {
        let resolvedClient = try getClient()
        return try await resolvedClient.request(endpoint)
    }
    
    private func getClient() throws -> URLSessionNetworkClient {
        try client.get {
            guard let resolved = DI.shared.tryResolve(URLSessionNetworkClient.self) else {
                throw NetworkError.underlying("URLSessionNetworkClient not registered in DI container. Call DI.configure() first.")
            }
            return resolved
        }
    }
}

// MARK: - List Service

/// Generic Network Service for fetching lists
public final class GenericListService<T: Decodable>: @unchecked Sendable {
    
    private let endpoint: RequestBuilder
    private let client: LazyNetworkClient
    
    /// Initialize with an endpoint
    /// - Parameter endpoint: The request builder for this resource
    public init(_ endpoint: RequestBuilder) {
        self.endpoint = endpoint
        self.client = LazyNetworkClient()
    }
    
    /// Initialize with an endpoint and a pre-configured client (for testing)
    /// - Parameters:
    ///   - endpoint: The request builder for this resource
    ///   - client: A pre-configured network client
    public init(_ endpoint: RequestBuilder, client: URLSessionNetworkClient) {
        self.endpoint = endpoint
        self.client = LazyNetworkClient(client)
    }
    
    /// Fetch the list of resources
    /// - Throws: `NetworkError` if the request fails or if the network client is not configured
    public func fetch() async throws -> [T] {
        let resolvedClient = try getClient()
        let response: ArrayResponse<T> = try await resolvedClient.request(endpoint)
        return response.items
    }
    
    private func getClient() throws -> URLSessionNetworkClient {
        try client.get {
            guard let resolved = DI.shared.tryResolve(URLSessionNetworkClient.self) else {
                throw NetworkError.underlying("URLSessionNetworkClient not registered in DI container. Call DI.configure() first.")
            }
            return resolved
        }
    }
}

// MARK: - Lazy Network Client

/// A network client that is resolved on first use and then reused.
///
/// The generic services resolve their client lazily, and their methods can run on several
/// threads at once (for example, two overlapping loads). The lock makes the first resolution
/// and later reads safe. Resolution runs outside the lock because it may call DI factories.
final class LazyNetworkClient: @unchecked Sendable {
    private let lock = NSLock()
    private var client: URLSessionNetworkClient?
    
    init(_ client: URLSessionNetworkClient? = nil) {
        self.client = client
    }
    
    /// Returns the client, resolving it with `resolve` the first time.
    /// If two threads resolve at once, both get the instance stored first.
    func get(orResolve resolve: () throws -> URLSessionNetworkClient) rethrows -> URLSessionNetworkClient {
        lock.lock()
        if let client {
            lock.unlock()
            return client
        }
        lock.unlock()
        
        let resolved = try resolve()
        
        lock.lock()
        defer { lock.unlock() }
        if let client {
            return client
        }
        client = resolved
        return resolved
    }
}
