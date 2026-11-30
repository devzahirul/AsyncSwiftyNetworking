import Testing
import Foundation
import SwiftUI
@testable import AsyncSwiftyNetworking

@Suite("Cancellation Tests")
struct CancellationTests {

    @MainActor
    @Test("GenericNetworkViewModel cancels previous load on new load")
    func testViewModelCancellation() async throws {
        // Setup a mock service that waits
        let mockSession = MockURLSession()
        mockSession.requestHandler = { _ in
            try await Task.sleep(nanoseconds: 100_000_000) // 100ms
            let json = "{\"id\": 1, \"name\": \"Test\"}"
            return (Data(json.utf8), HTTPURLResponse(url: URL(string: "http://test.com")!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        // Register mock client with base URL
        DI.shared.reset()

        // Use the internal init to set baseURL
        let client = URLSessionNetworkClient(
            session: mockSession,
            configuration: .default,
            baseURL: "https://test.com",
            hasLoggingInterceptor: false,
            hasAuthInterceptor: false,
            hasRefreshInterceptor: false
        )
        DI.shared.registerSingleton(URLSessionNetworkClient.self, instance: client)

        DI.shared.register(GenericNetworkService<TestUserResponse>.self) {
            GenericNetworkService(RequestBuilder.get("/test"))
        }

        let vm = GenericNetworkViewModel<TestUserResponse>()

        // Start first load
        vm.loadWithTask()

        // Allow task to start
        await Task.yield()
        await Task.yield()

        if let error = vm.error {
            Issue.record("VM has error: \(error)")
        }
        #expect(vm.isLoading == true)

        // Start second load immediately
        vm.loadWithTask()

        // Allow task to start
        await Task.yield()

        #expect(vm.isLoading == true)

        // Wait for the second load to finish. Poll with a generous deadline instead of a
        // fixed sleep: under Thread Sanitizer or a busy CI runner, 150 ms was not enough.
        let deadline = Date().addingTimeInterval(10)
        while vm.isLoading && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        // Only one should have presumably completed "successfully" (or be in state)
        #expect(vm.isLoading == false)
        #expect(vm.error == nil) // Should handle cancellation silently
    }

    @Test("NetworkClient propagates cancellation")
    func testNetworkClientCancellation() async throws {
        let mockSession = MockURLSession()
        mockSession.requestHandler = { _ in
            try await Task.sleep(nanoseconds: 500_000_000) // 500ms
            return (Data(), HTTPURLResponse(url: URL(string: "http://test.com")!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        let client = URLSessionNetworkClient(session: mockSession)

        let task = Task {
            let _: TestUserResponse = try await client.request(
                TestEndpoint.getUser(id: 1),
                baseUrl: "https://test.com"
            )
        }

        // Allow task to start
        try await Task.sleep(nanoseconds: 10_000_000)

        // Cancel
        task.cancel()

        do {
            _ = try await task.value
            Issue.record("Expected cancellation error")
        } catch is CancellationError {
            // Success
        } catch {
            Issue.record("Expected CancellationError, got \(error)")
        }
    }

    /// Regression test for issue #21: a load cancelled the way SwiftUI's `.task` cancels it,
    /// with URLSession's `URLError(.cancelled)`, must end quietly and stop the spinner.
    @MainActor
    @Test("A cancelled load shows no error and stops loading")
    func cancelledLoadResetsState() async throws {
        let session = URLSessionCancellationTests.URLSessionLikeSession(delayMilliseconds: 5_000)
        let client = URLSessionNetworkClient(
            session: session,
            configuration: .default,
            baseURL: "https://test.com",
            hasLoggingInterceptor: false,
            hasAuthInterceptor: false,
            hasRefreshInterceptor: false
        )
        let vm = GenericNetworkViewModel<TestUserResponse>(
            service: GenericNetworkService(RequestBuilder.get("/test"), client: client)
        )

        let task = Task { await vm.load() }
        let started = Date().addingTimeInterval(5)
        while !vm.isLoading && Date() < started {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        #expect(vm.isLoading)

        task.cancel()
        await task.value

        #expect(vm.isLoading == false)
        #expect(vm.error == nil)
    }
}

