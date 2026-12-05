#if canImport(Combine)
import XCTest
import Combine
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #38: the Combine wrapper must be lazy and cancellable.
final class DataTaskPublisherTests: XCTestCase {

    /// Counts requests, and reports when a request is cancelled mid-flight.
    private final class SlowSession: URLSessionProtocol, @unchecked Sendable {
        private let lock = NSLock()
        private var started = 0
        private var cancelled = 0
        var startedCount: Int { lock.lock(); defer { lock.unlock() }; return started }
        var cancelledCount: Int { lock.lock(); defer { lock.unlock() }; return cancelled }
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            lock.lock(); started += 1; lock.unlock()
            do {
                try await Task.sleep(nanoseconds: 5_000_000_000)
            } catch {
                lock.lock(); cancelled += 1; lock.unlock()
                throw URLError(.cancelled)
            }
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    private let request = URLRequest(url: URL(string: "https://api.test.com/x")!)

    /// Waits until `condition` holds, or fails after `timeout`.
    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) {
        let expectation = expectation(description: "condition")
        let start = Date()
        func poll() {
            if condition() || Date().timeIntervalSince(start) > timeout {
                expectation.fulfill()
            } else {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.01, execute: poll)
            }
        }
        poll()
        wait(for: [expectation], timeout: timeout + 1)
    }

    func testPublishesTheResponse() {
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 1, name: "Test", email: nil))
        // The sink runs on the task's thread while waitUntil polls on another: lock both.
        let received = LockedBox<Data>()
        let finished = LockedBox<Bool>()

        let subscription = session.dataTaskPublisher(for: request).sink(
            receiveCompletion: { completion in
                if case .finished = completion { finished.set(true) }
            },
            receiveValue: { received.set($0.data) }
        )
        defer { subscription.cancel() }
        waitUntil { finished.value == true }

        XCTAssertEqual(finished.value, true)
        let user = received.value.flatMap { try? JSONDecoder().decode(TestUserResponse.self, from: $0) }
        XCTAssertEqual(user?.id, 1)
    }

    func testRequestStartsOnlyWhenSubscribed() {
        let session = SlowSession()
        let publisher = session.dataTaskPublisher(for: request)
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(session.startedCount, 0, "creating the publisher must not send the request")

        let subscription = publisher.sink(receiveCompletion: { _ in }, receiveValue: { _ in })
        waitUntil { session.startedCount == 1 }
        XCTAssertEqual(session.startedCount, 1)
        subscription.cancel()
    }

    func testCancellingTheSubscriptionCancelsTheRequest() {
        let session = SlowSession()
        let subscription = session.dataTaskPublisher(for: request)
            .sink(receiveCompletion: { _ in }, receiveValue: { _ in })
        waitUntil { session.startedCount == 1 }

        subscription.cancel()

        waitUntil { session.cancelledCount == 1 }
        XCTAssertEqual(session.cancelledCount, 1)
    }
}
#endif
