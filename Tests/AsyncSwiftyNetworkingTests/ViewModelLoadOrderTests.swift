import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #59: when loads overlap, the generic view models must show the
/// newest load's result, whichever finishes first.
@MainActor
@Suite("View model load order")
struct ViewModelLoadOrderTests {

    private let baseURL = URL(string: "https://api.test.com")!

    /// Answers `/users/{id}` with that user and `/lists/{id}` with a one-user list. User 1's
    /// response is held until `release` fires (ignoring cancellation), or, without `release`,
    /// takes ten seconds and records whether it was cancelled.
    private func session(release: TestSignal? = nil, user1Cancelled: LockedBox<Bool>? = nil) -> MockURLSession {
        let session = MockURLSession()
        session.requestHandler = { request in
            let url = try #require(request.url)
            let id = Int(url.lastPathComponent) ?? 0
            if id == 1, let release {
                await release.wait()
            } else if id == 1 {
                do {
                    try await Task.sleep(nanoseconds: 10_000_000_000)
                } catch {
                    user1Cancelled?.set(true)
                    throw error
                }
            }
            let user = #"{"id": \#(id), "name": "User \#(id)"}"#
            let body = url.path.hasPrefix("/lists") ? "[\(user)]" : user
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (Data(body.utf8), response)
        }
        return session
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    @Test("A load that finishes after a newer one doesn't replace its data")
    func olderLoadFinishingLastIsIgnored() async {
        let release = TestSignal()
        let session = session(release: release)
        let client = URLSessionNetworkClient(baseURL: baseURL, session: session)
        let viewModel = GenericNetworkViewModel<TestUserResponse>()

        // The screen shows user 1, then the user switches to user 2 while user 1 is loading.
        viewModel.setService(GenericNetworkService(.get("/users/1"), client: client))
        let first = Task { await viewModel.load() }
        await waitUntil { session.capturedRequests.count == 1 }
        viewModel.setService(GenericNetworkService(.get("/users/2"), client: client))
        await viewModel.load()
        #expect(viewModel.data?.id == 2)

        release.fire()
        await first.value

        #expect(viewModel.data?.id == 2, "user 1's late response must not replace user 2")
        #expect(!viewModel.isLoading)
        #expect(viewModel.error == nil)
    }

    @Test("The list view model keeps the newest load's items too")
    func listOlderLoadFinishingLastIsIgnored() async {
        let release = TestSignal()
        let session = session(release: release)
        let client = URLSessionNetworkClient(baseURL: baseURL, session: session)
        let viewModel = GenericListViewModel<TestUserResponse>()

        viewModel.setService(GenericListService(.get("/lists/1"), client: client))
        let first = Task { await viewModel.load() }
        await waitUntil { session.capturedRequests.count == 1 }
        viewModel.setService(GenericListService(.get("/lists/2"), client: client))
        await viewModel.load()

        release.fire()
        await first.value

        #expect(viewModel.items.map(\.id) == [2])
        #expect(!viewModel.isLoading)
    }

    @Test("Starting a load cancels the request of the load in progress")
    func newLoadCancelsPreviousRequest() async {
        let user1Cancelled = LockedBox<Bool>()
        let session = session(user1Cancelled: user1Cancelled)
        let client = URLSessionNetworkClient(baseURL: baseURL, session: session)
        let viewModel = GenericNetworkViewModel<TestUserResponse>()

        viewModel.setService(GenericNetworkService(.get("/users/1"), client: client))
        let first = Task { await viewModel.load() }
        await waitUntil { session.capturedRequests.count == 1 }
        viewModel.setService(GenericNetworkService(.get("/users/2"), client: client))
        await viewModel.load()
        await first.value

        #expect(user1Cancelled.value == true, "the superseded request should stop, not run to completion")
        #expect(viewModel.data?.id == 2)
        #expect(viewModel.error == nil, "a superseded load isn't an error")
    }

    @Test("Cancelling the caller cancels the request, as SwiftUI's .task does on disappear")
    func callerCancellationCancelsRequest() async {
        let user1Cancelled = LockedBox<Bool>()
        let session = session(user1Cancelled: user1Cancelled)
        let client = URLSessionNetworkClient(baseURL: baseURL, session: session)
        let viewModel = GenericNetworkViewModel<TestUserResponse>(service: GenericNetworkService(.get("/users/1"), client: client))

        let caller = Task { await viewModel.load() }
        await waitUntil { session.capturedRequests.count == 1 }
        caller.cancel()
        await caller.value

        #expect(user1Cancelled.value == true)
        #expect(!viewModel.isLoading)
        #expect(viewModel.error == nil)
    }
}
