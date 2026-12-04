import Testing
import Foundation
@testable import AsyncSwiftyNetworking

// MARK: - Factories with a session (#89)

@Suite("Factories send through the session they're given")
struct FactorySessionTests {

    private func session() -> MockURLSession {
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 1, name: "Test", email: nil))
        return session
    }

    @Test("withDefaultInterceptors uses the given session and token storage")
    func withDefaultInterceptors() async throws {
        let session = session()
        let storage = MockTokenStorage()
        storage.mockToken = "secret"
        let client = URLSessionNetworkClient.withDefaultInterceptors(tokenStorage: storage, session: session)

        let _: TestUserResponse = try await client.request(RequestBuilder.get("/me"), baseUrl: "https://api.test.com")

        #expect(session.capturedRequests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
    }

    @Test("mobile and custom use the given session and base URL")
    func mobileAndCustom() async throws {
        let session = session()
        let mobile = URLSessionNetworkClient.mobile(baseURL: "https://m.test.com", session: session)
        let custom = URLSessionNetworkClient.custom(
            baseURL: "https://c.test.com", requestInterceptors: [], session: session
        )

        let _: TestUserResponse = try await mobile.request(RequestBuilder.get("/a"))
        let _: TestUserResponse = try await custom.request(RequestBuilder.get("/b"))

        #expect(session.capturedRequests.compactMap(\.url?.absoluteString) == ["https://m.test.com/a", "https://c.test.com/b"])
    }
}
