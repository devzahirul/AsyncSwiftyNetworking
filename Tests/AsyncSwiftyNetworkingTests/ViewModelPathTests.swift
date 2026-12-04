import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Tests for the generic view models' error, cancel and refresh paths, which the coverage gate
/// (#92) showed no test checked.
@MainActor
@Suite("View model error, cancel and refresh paths")
struct ViewModelPathTests {

    private let baseURL = URL(string: "https://api.test.com")!

    /// Answers with `status`, counting requests. A 200 is one user, or a list of one for `/list`.
    private func client(status: Int = 200, interceptors: [RequestInterceptor] = []) -> (URLSessionNetworkClient, MockURLSession) {
        let session = MockURLSession()
        session.requestHandler = { request in
            let url = try #require(request.url)
            let user = #"{"id": 5, "name": "Ada"}"#
            let body = status == 200 ? (url.path == "/list" ? "[\(user)]" : user) : "{}"
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        return (URLSessionNetworkClient(baseURL: baseURL, session: session, requestInterceptors: interceptors), session)
    }

    private struct LockedDevice: Error, LocalizedError {
        var errorDescription: String? { "The device is locked." }
    }

    private struct FailingInterceptor: RequestInterceptor {
        func intercept(_ request: URLRequest) async throws -> URLRequest {
            throw LockedDevice()
        }
    }

    @Test("A failed load shows the network error")
    func networkErrorShown() async {
        let (client, _) = client(status: 404)
        let item = GenericNetworkViewModel<TestUserResponse>(service: GenericNetworkService(.get("/me"), client: client))
        let list = GenericListViewModel<TestUserResponse>(service: GenericListService(.get("/list"), client: client))

        await item.load()
        await list.load()

        #expect(item.error == .notFound)
        #expect(list.error == .notFound)
        #expect(!item.isLoading && !list.isLoading)
    }

    @Test("An error that isn't a network error is shown as underlying, with its message")
    func otherErrorShown() async {
        let (client, _) = client(interceptors: [FailingInterceptor()])
        let item = GenericNetworkViewModel<TestUserResponse>(service: GenericNetworkService(.get("/me"), client: client))
        let list = GenericListViewModel<TestUserResponse>(service: GenericListService(.get("/list"), client: client))

        await item.load()
        await list.load()

        #expect(item.error == .underlying("The device is locked."))
        #expect(list.error == .underlying("The device is locked."))
    }

    @Test("refresh() loads again")
    func refreshLoadsAgain() async {
        let (client, session) = client()
        let item = GenericNetworkViewModel<TestUserResponse>(service: GenericNetworkService(.get("/me"), client: client))
        let list = GenericListViewModel<TestUserResponse>(service: GenericListService(.get("/list"), client: client))

        await item.load()
        await item.refresh()
        await list.load()
        await list.refresh()

        #expect(session.capturedRequests.count == 4)
        #expect(item.data?.id == 5)
        #expect(list.items.map(\.id) == [5])
    }

    @Test("cancel() stops the load: no spinner, no error, no late data")
    func cancelStopsLoad() async {
        let session = MockURLSession()
        let release = TestSignal()
        session.requestHandler = { request in
            await release.wait()
            let url = try #require(request.url)
            let body = url.path == "/list" ? #"[{"id": 5, "name": "Ada"}]"# : #"{"id": 5, "name": "Ada"}"#
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let client = URLSessionNetworkClient(baseURL: baseURL, session: session)
        let item = GenericNetworkViewModel<TestUserResponse>(service: GenericNetworkService(.get("/me"), client: client))
        let list = GenericListViewModel<TestUserResponse>(service: GenericListService(.get("/list"), client: client))

        let loads = Task {
            async let first: Void = item.load()
            async let second: Void = list.load()
            _ = await (first, second)
        }
        let deadline = Date().addingTimeInterval(5)
        while session.capturedRequests.count < 2 && Date() < deadline {
            await Task.yield()
        }
        #expect(session.capturedRequests.count == 2, "both loads should have started")
        item.cancel()
        list.cancel()
        #expect(!item.isLoading && !list.isLoading)

        release.fire()
        await loads.value

        #expect(item.data == nil && list.items.isEmpty, "a cancelled load's result is ignored")
        #expect(item.error == nil && list.error == nil)
    }

    @Test("loadWithTask() loads without the caller awaiting it")
    func loadWithTask() async {
        let (client, _) = client()
        let item = GenericNetworkViewModel<TestUserResponse>(service: GenericNetworkService(.get("/me"), client: client))
        let list = GenericListViewModel<TestUserResponse>(service: GenericListService(.get("/list"), client: client))

        item.loadWithTask()
        list.loadWithTask()
        let deadline = Date().addingTimeInterval(5)
        while (item.data == nil || list.items.isEmpty) && Date() < deadline {
            await Task.yield()
        }

        #expect(item.data?.id == 5)
        #expect(list.items.map(\.id) == [5])
    }
}
