import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Tests for issue #11: refresh handlers can return a rotated refresh token.
@Suite("Refresh token rotation")
struct TokenRotationTests {

    /// Thread-safe storage for an access token and a refresh token.
    final class PairStorage: ExtendedTokenStorage, @unchecked Sendable {
        private let lock = NSLock()
        private var access: String?
        private var refresh: String?
        init(access: String?, refresh: String?) { self.access = access; self.refresh = refresh }
        var currentToken: String? { lock.lock(); defer { lock.unlock() }; return access }
        var refreshToken: String? { lock.lock(); defer { lock.unlock() }; return refresh }
        @discardableResult func save(_ token: String) -> Bool { lock.lock(); access = token; lock.unlock(); return true }
        @discardableResult func save(accessToken: String, refreshToken: String) -> Bool {
            lock.lock(); access = accessToken; refresh = refreshToken; lock.unlock(); return true
        }
        func clear() { lock.lock(); access = nil; lock.unlock() }
        func clearAll() { lock.lock(); access = nil; refresh = nil; lock.unlock() }
    }

    /// A handler for a server that rotates refresh tokens.
    struct RotatingHandler: TokenRefreshHandler {
        func refreshToken() async throws -> String { "should-not-be-used" }
        func refreshTokens() async throws -> TokenPair { TokenPair(accessToken: "fresh", refreshToken: "rotated") }
        func onRefreshFailure(_ error: Error) async {}
    }

    /// A handler written before `refreshTokens()` existed.
    struct LegacyHandler: TokenRefreshHandler {
        func refreshToken() async throws -> String { "fresh" }
        func onRefreshFailure(_ error: Error) async {}
    }

    private func refreshOnce(storage: TokenStorage, handler: TokenRefreshHandler) async throws -> TestUserResponse {
        let server = RefreshConcurrencyTests.StubServer(validToken: "fresh", unauthorizedDelaysMilliseconds: [:])
        let interceptor = RefreshTokenInterceptor(tokenStorage: storage, refreshHandler: handler)
        let client = URLSessionNetworkClient(session: server, requestInterceptors: [interceptor], responseInterceptors: [interceptor])
        return try await client.request(RequestBuilder.get("/me"), baseUrl: "https://api.test.com")
    }

    @Test("A rotated refresh token is saved together with the new access token")
    func rotatedRefreshTokenIsSaved() async throws {
        let storage = PairStorage(access: "expired", refresh: "old-refresh")
        let user = try await refreshOnce(storage: storage, handler: RotatingHandler())

        #expect(user.id == 1)
        #expect(storage.currentToken == "fresh")
        #expect(storage.refreshToken == "rotated")
    }

    @Test("Handlers that only implement refreshToken() keep working and keep the refresh token")
    func legacyHandlersStillWork() async throws {
        let storage = PairStorage(access: "expired", refresh: "old-refresh")
        let user = try await refreshOnce(storage: storage, handler: LegacyHandler())

        #expect(user.id == 1)
        #expect(storage.currentToken == "fresh")
        #expect(storage.refreshToken == "old-refresh")
    }

    @Test("The default refreshTokens() wraps refreshToken()")
    func defaultImplementation() async throws {
        let handler: any TokenRefreshHandler = LegacyHandler()
        #expect(try await handler.refreshTokens() == TokenPair(accessToken: "fresh"))
    }

    @Test("If the retry with the fresh token still gets 401, the token isn't refreshed again")
    func noSecondRefreshAfterRetry() async throws {
        let storage = RefreshConcurrencyTests.LockedTokenStorage("expired")
        let handler = RefreshConcurrencyTests.CountingRefreshHandler(newToken: "fresh", delayMilliseconds: 1)
        // The server rejects every token, including the fresh one.
        let server = RefreshConcurrencyTests.StubServer(validToken: "nothing-is-valid", unauthorizedDelaysMilliseconds: [:])
        let interceptor = RefreshTokenInterceptor(tokenStorage: storage, refreshHandler: handler)
        let client = URLSessionNetworkClient(session: server, requestInterceptors: [interceptor], responseInterceptors: [interceptor])

        await #expect(throws: NetworkError.unauthorized) {
            let _: TestUserResponse = try await client.request(RequestBuilder.get("/me"), baseUrl: "https://api.test.com")
        }
        #expect(handler.refreshCount == 1)
    }
}
