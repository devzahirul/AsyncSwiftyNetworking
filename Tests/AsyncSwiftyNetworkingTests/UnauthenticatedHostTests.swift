import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #127: a 401 from a server that never gets the access token.
@Suite("401 from a host that doesn't get the token")
struct UnauthenticatedHostTests {

    private let storage = MemoryTokenStorage(accessToken: "expired", refreshToken: "refresh")
    private let handler = ScriptedRefreshHandler { _ in TokenPair(accessToken: "fresh") }
    private let server = TokenCheckingServer(validTokens: ["fresh"])

    @Test("The request is sent once and the token isn't refreshed", arguments: [
        "https://other.test", "http://api.test.com"
    ])
    func sentOnce(baseURL: String) async {
        let client = URLSessionNetworkClient.withAuth(
            baseURL: "https://api.test.com", tokenStorage: storage, refreshHandler: handler, session: server
        )

        await #expect(throws: NetworkError.unauthorized) {
            try await client.send(.post("/pay"), baseUrl: baseURL)
        }

        #expect(server.tokens(sentTo: "/pay") == [nil], "a second POST could pay twice")
        #expect(handler.refreshCount == 0)
        #expect(storage.currentToken == "expired")
    }

    @Test("The API's own host is still refreshed and retried")
    func ownHostIsRetried() async throws {
        let client = URLSessionNetworkClient.withAuth(
            baseURL: "https://api.test.com", tokenStorage: storage, refreshHandler: handler, session: server
        )

        try await client.send(.post("/pay"))

        #expect(server.tokens(sentTo: "/pay") == ["expired", "fresh"])
    }

    @Test("A token another interceptor attached is still refreshed")
    func tokenFromAnotherInterceptor() async throws {
        let refresh = RefreshTokenInterceptor(tokenStorage: storage, refreshHandler: handler, allowedHosts: ["api.test.com"])
        let client = URLSessionNetworkClient(
            session: server,
            requestInterceptors: [AuthInterceptor(storage: storage), refresh],
            responseInterceptors: [refresh]
        )

        try await client.send(.get("/files"), baseUrl: "https://files.test")

        #expect(server.tokens(sentTo: "/files") == ["expired", "fresh"])
    }
}
