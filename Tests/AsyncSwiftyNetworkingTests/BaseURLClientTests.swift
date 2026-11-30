import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Tests for issue #33: the public initializer can set a base URL.
@Suite("Client created with a base URL")
struct BaseURLClientTests {

    private func makeSession() -> MockURLSession {
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 1, name: "Test", email: nil))
        return session
    }

    @Test("Requests without a per-call base URL use the client's base URL")
    func requestUsesBaseURL() async throws {
        let session = makeSession()
        let client = URLSessionNetworkClient(baseURL: URL(string: "https://api.test.com/v1/")!, session: session)

        let user: TestUserResponse = try await client.request(RequestBuilder.get("/users/1"))

        #expect(user.id == 1)
        #expect(session.capturedRequests.first?.url?.absoluteString == "https://api.test.com/v1/users/1")
        #expect(client.baseURL == "https://api.test.com/v1/")
    }

    @Test("Generic services work with a client made by the public initializer")
    func genericServiceUsesBaseURL() async throws {
        let session = makeSession()
        let client = URLSessionNetworkClient(baseURL: URL(string: "https://api.test.com")!, session: session)
        let service = GenericNetworkService<TestUserResponse>(RequestBuilder.get("/me"), client: client)

        let user = try await service.fetch()

        #expect(user.id == 1)
        #expect(session.capturedRequests.first?.url?.absoluteString == "https://api.test.com/me")
    }

    @Test("Interceptors passed to the base-URL initializer are used")
    func interceptorsAreApplied() async throws {
        let session = makeSession()
        let recorder = MockRequestInterceptor()
        let client = URLSessionNetworkClient(
            baseURL: URL(string: "https://api.test.com")!,
            session: session,
            requestInterceptors: [recorder]
        )

        let _: TestUserResponse = try await client.request(RequestBuilder.get("/me"))

        #expect(recorder.interceptedRequests.count == 1)
    }

    @Test("The existing initializer still has no base URL")
    func existingInitializerUnchanged() async {
        let client = URLSessionNetworkClient(session: makeSession())
        #expect(client.baseURL == nil)
        await #expect(throws: NetworkError.invalidURL) {
            let _: TestUserResponse = try await client.request(RequestBuilder.get("/me"))
        }
    }
}
