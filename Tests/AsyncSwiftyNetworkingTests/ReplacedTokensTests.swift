import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #124: a refresh that is rejected after something else replaced the
/// tokens. With rotating refresh tokens, an app and its extension can refresh at the same time;
/// the second is rejected because the first already used the refresh token.
@Suite("Rejected refresh, replaced tokens")
struct ReplacedTokensTests {

    private func makeClient(_ storage: TokenStorage, _ handler: TokenRefreshHandler) -> URLSessionNetworkClient {
        makeRefreshingClient(server: TokenCheckingServer(validTokens: ["fresh"]), storage: storage, handler: handler)
    }

    @Test("If the tokens were replaced during a rejected refresh, the request uses the new ones")
    func replacedTokensKeepSession() async {
        let storage = MemoryTokenStorage(accessToken: "expired", refreshToken: "used")
        let handler = ScriptedRefreshHandler { _ in
            storage.save(accessToken: "fresh", refreshToken: "rotated")
            throw NetworkError.unauthorized
        }
        let client = makeClient(storage, handler)

        #expect(await client.outcome(of: "/a").isSuccess)
        #expect(handler.failureCount == 0, "the session is still valid, so the user must not be signed out")
        #expect(storage.currentToken == "fresh")
        #expect(storage.refreshToken == "rotated")
    }

    @Test("Cached tokens are read again before a rejected refresh ends the session")
    func cachedTokensAreReadAgain() async {
        func pair(_ access: String, _ refresh: String) -> String {
            #"{"accessToken": "\#(access)", "refreshToken": "\#(refresh)"}"#
        }
        let item = MemorySecureItem(pair("expired", "used"))
        let storage = KeychainExtendedTokenStorage(item: item)
        let handler = ScriptedRefreshHandler { _ in
            // Another process refreshed first, which `storage` can't see until it reads again.
            _ = item.write(Data(pair("fresh", "rotated").utf8))
            throw NetworkError.unauthorized
        }

        #expect(await makeClient(storage, handler).outcome(of: "/a").isSuccess)
        #expect(handler.failureCount == 0)
    }

    @Test("A replacement token that is refused too is refreshed by the next request")
    func refusedReplacementIsRefreshedNext() async {
        let storage = MemoryTokenStorage(accessToken: "expired", refreshToken: "used")
        let handler = ScriptedRefreshHandler { call in
            if call == 1 {
                storage.save(accessToken: "also-expired", refreshToken: "rotated")
                throw NetworkError.unauthorized
            }
            return TokenPair(accessToken: "fresh", refreshToken: "newest")
        }
        let client = makeClient(storage, handler)

        #expect(await client.outcome(of: "/a").isUnauthorized, "a request is retried only once")
        #expect(handler.failureCount == 0)
        #expect(await client.outcome(of: "/b").isSuccess)
        #expect(handler.refreshCount == 2)
    }

    @Test("A handler that clears the tokens before it throws still reports the failure")
    func handlerThatClearsTokens() async {
        let storage = MemoryTokenStorage(accessToken: "expired", refreshToken: "refresh")
        let handler = ScriptedRefreshHandler { _ in
            storage.clearAll()
            throw NetworkError.unauthorized
        }

        #expect(await makeClient(storage, handler).outcome(of: "/a").isUnauthorized)
        #expect(handler.failureCount == 1, "the app shows its sign-in screen from onRefreshFailure")
    }

    @Test("Without a new access token there is nothing to retry with, so the session ends")
    func onlyRefreshTokenChanged() async {
        let storage = MemoryTokenStorage(accessToken: "expired", refreshToken: "refresh")
        let handler = ScriptedRefreshHandler { _ in
            storage.save(accessToken: "expired", refreshToken: "")
            throw NetworkError.unauthorized
        }

        #expect(await makeClient(storage, handler).outcome(of: "/a").isUnauthorized)
        #expect(handler.failureCount == 1)
    }

    @Test("A session that ends while the failure is being judged isn't reported")
    func sessionEndedWhileJudging() async {
        let storage = MemoryTokenStorage(accessToken: "expired", refreshToken: "refresh")
        let handler = ScriptedRefreshHandler(
            endsSession: { _ in
                // A new login on another thread, just after the refresh was rejected.
                RefreshTokenInterceptor.endSession(for: storage)
                storage.save(accessToken: "fresh", refreshToken: "new-user")
                return true
            },
            refresh: { _ in throw NetworkError.unauthorized }
        )

        #expect(await makeClient(storage, handler).outcome(of: "/a").isUnauthorized)
        #expect(handler.failureCount == 0, "the new login must not be signed out")
        #expect(storage.currentToken == "fresh")
    }
}
