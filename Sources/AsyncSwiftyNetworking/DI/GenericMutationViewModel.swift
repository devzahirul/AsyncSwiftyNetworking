import SwiftUI

/// Generic Mutation ViewModel - subclass for custom behavior
/// Handles POST/PUT/DELETE requests with dynamic body
@MainActor
open class GenericMutationViewModel<Request: Encodable, Response: HTTPResponseDecodable>: ObservableObject {

    @Published public var response: Response?
    @Published public var isLoading = false
    @Published public var error: NetworkError?
    @Published public var isSuccess = false

    private var service: GenericMutationService<Request, Response>?
    private var container: DI = .shared

    /// Resolves its service from `DI.shared` on first use.
    public init() {}

    /// Resolves its service from `container` on first use: a container of your own keeps
    /// registrations apart, for example in tests.
    ///
    /// A convenience initializer, so this open class gains no designated initializer, which
    /// could break subclasses in other modules (#71).
    public convenience init(container: DI) {
        self.init()
        self.container = container
    }

    public init(service: GenericMutationService<Request, Response>) {
        self.service = service
    }

    /// Execute mutation - override onSuccess/onFailure for custom behavior
    ///
    /// - Returns: The outcome of this call, or `nil` if it didn't run (a mutation was already in
    ///   progress) or was cancelled. Use it instead of reading `response` / `error` afterwards,
    ///   which describe the latest call only.
    @discardableResult
    public func execute(_ request: Request) async -> Result<Response, NetworkError>? {
        guard !isLoading else { return nil }

        isLoading = true
        error = nil
        isSuccess = false
        // Clear the previous call's response, so a failure never looks like a success.
        response = nil
        defer { isLoading = false }

        // Yield to let SwiftUI render loading state
        await Task.yield()

        do {
            // GenericMutationService runs the request off the main actor. Awaiting it directly
            // (rather than in a detached task) keeps it cancellable with the calling task.
            let response = try await resolveService().execute(request)
            self.response = response
            isSuccess = true
            await onSuccess(response)
            return .success(response)
        } catch is CancellationError {
            return nil
        } catch {
            let networkError = error as? NetworkError ?? .underlying(error.localizedDescription)
            if networkError == .cancelled {
                return nil
            }
            self.error = networkError
            await onFailure(networkError)
            return .failure(networkError)
        }
    }

    /// Override for custom success handling
    open func onSuccess(_ response: Response) async {
        // Override in subclass
    }

    /// Override for custom failure handling
    open func onFailure(_ error: NetworkError) async {
        // Override in subclass
    }

    /// The service, resolved from the container on first use. A missing registration is
    /// reported as an error, like any other failure, instead of stopping the app.
    private func resolveService() throws -> GenericMutationService<Request, Response> {
        if let service {
            return service
        }
        let resolved: GenericMutationService<Request, Response>
        do {
            resolved = try container.resolveOrThrow(GenericMutationService<Request, Response>.self)
        } catch let error as DIError {
            throw NetworkError.underlying(error.description)
        }
        service = resolved
        return resolved
    }
}

// MARK: - Login ViewModel Example

/// Example: LoginViewModel that saves token on success
@MainActor
open class LoginMutationViewModel<Request: Encodable, Response: HTTPResponseDecodable>: GenericMutationViewModel<Request, Response> {

    @Inject private var tokenStorage: TokenStorage

    /// Override to provide token from response
    open func extractToken(from response: Response) -> String? {
        return nil // Override in subclass
    }

    open override func onSuccess(_ response: Response) async {
        if let token = extractToken(from: response) {
            // A new login starts a new session; see `RefreshTokenInterceptor.endSession(for:)`.
            RefreshTokenInterceptor.endSession(for: tokenStorage)
            tokenStorage.save(token)
        }
    }

    open override func onFailure(_ error: NetworkError) async {
        // Override for custom error handling
    }
}
