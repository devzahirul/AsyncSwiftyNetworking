import Foundation

// MARK: - URLSession Protocol

/// Protocol abstraction for URLSession enabling dependency injection and testing.
/// This allows mocking URLSession in unit tests for complete isolation.
public protocol URLSessionProtocol: Sendable {
    /// Performs a data task for the given request.
    /// - Parameter request: The URL request to perform.
    /// - Returns: A tuple containing the response data and URL response.
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

// MARK: - URLSession Conformance

extension URLSession: URLSessionProtocol {}

// MARK: - Data Task Publisher (for Combine support if needed)

#if canImport(Combine)
import Combine

extension URLSessionProtocol {
    /// Returns a publisher that wraps a URL session data task for a given request.
    ///
    /// The request starts when the publisher is subscribed to, not when it's created, and
    /// cancelling the subscription cancels the request.
    /// - Parameter request: The URL request to perform.
    /// - Returns: A publisher that publishes data and response when the task completes.
    public func dataTaskPublisher(for request: URLRequest) -> AnyPublisher<(data: Data, response: URLResponse), Error> {
        Deferred {
            let running = RunningTask()
            return Future<(data: Data, response: URLResponse), Error> { promise in
                running.set(Task {
                    do {
                        let result = try await self.data(for: request)
                        promise(.success(result))
                    } catch {
                        promise(.failure(error))
                    }
                })
            }
            .handleEvents(receiveCancel: { running.cancel() })
        }
        .eraseToAnyPublisher()
    }
}

/// Holds the task behind one subscription so cancelling the subscription can cancel it.
///
/// `Future` runs its closure as soon as it's created, inside `Deferred` when a subscriber
/// arrives, so the task is always stored before the subscription can be cancelled.
private final class RunningTask: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    func set(_ task: Task<Void, Never>) {
        lock.lock()
        defer { lock.unlock() }
        self.task = task
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        task?.cancel()
    }
}
#endif
