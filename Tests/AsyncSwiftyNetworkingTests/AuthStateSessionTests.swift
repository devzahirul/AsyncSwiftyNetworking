import XCTest
import Combine
@testable import AsyncSwiftyNetworking

/// Regression tests for issues #14 and #55: ending a session, for any reason, must not leave the
/// previous user's tokens or cached screens behind, and a token refresh that is still running
/// must not bring them back.
///
/// AuthState is a shared singleton that resolves its storage from `DI.shared`, so these are
/// XCTest cases (run one at a time) and reset the shared state around each test.
@MainActor
final class AuthStateSessionTests: XCTestCase {

    private final class ExtendedStorage: ExtendedTokenStorage, @unchecked Sendable {
        var currentToken: String?
        var refreshToken: String?
        var acceptsNewTokens = true
        @discardableResult func save(_ token: String) -> Bool {
            guard acceptsNewTokens else { return false }
            currentToken = token
            return true
        }
        @discardableResult func save(accessToken: String, refreshToken: String) -> Bool {
            guard acceptsNewTokens else { return false }
            currentToken = accessToken
            self.refreshToken = refreshToken
            return true
        }
        func clear() { currentToken = nil }
        func clearAll() { currentToken = nil; refreshToken = nil }
    }

    private final class ScreenViewModel: ObservableObject {}

    private func resetSharedState() {
        DI.shared.reset()
        AuthState.shared.reset()
    }

    private func makeSession() -> ExtendedStorage {
        resetSharedState()
        let storage = ExtendedStorage()
        DI.shared.registerSingleton(TokenStorage.self, instance: storage)
        storage.save(accessToken: "access", refreshToken: "refresh")
        AuthState.shared.checkAuthStatus()
        return storage
    }

    func testSessionExpiryClearsCachedViewModels() {
        defer { resetSharedState() }
        _ = makeSession()
        let before = DI.shared.viewModel(key: "profile") { ScreenViewModel() }

        AuthState.shared.onSessionExpired()

        let after = DI.shared.viewModel(key: "profile") { ScreenViewModel() }
        XCTAssertFalse(before === after, "the next user must not get the previous user's cached view model")
    }

    func testSessionExpiryClearsBothTokens() {
        defer { resetSharedState() }
        let storage = makeSession()

        AuthState.shared.onSessionExpired()

        XCTAssertNil(storage.currentToken)
        XCTAssertNil(storage.refreshToken)
        XCTAssertFalse(AuthState.shared.isLoggedIn)
    }

    func testLogoutClearsBothTokensAndViewModels() {
        defer { resetSharedState() }
        let storage = makeSession()
        let before = DI.shared.viewModel(key: "profile") { ScreenViewModel() }

        AuthState.shared.logout()

        XCTAssertNil(storage.currentToken)
        XCTAssertNil(storage.refreshToken)
        XCTAssertFalse(before === DI.shared.viewModel(key: "profile") { ScreenViewModel() })
    }

    // MARK: - A token refresh in flight (issue #55)

    /// A signed-in session whose access token has expired, with a refresh that waits for `release`.
    private func makeRefreshingSession(
        started: TestSignal,
        release: TestSignal
    ) -> (storage: MemoryTokenStorage, client: URLSessionNetworkClient) {
        resetSharedState()
        let storage = MemoryTokenStorage(accessToken: "expired", refreshToken: "refresh")
        DI.shared.registerSingleton(TokenStorage.self, instance: storage)
        AuthState.shared.checkAuthStatus()
        let handler = ScriptedRefreshHandler { _ in
            started.fire()
            await release.wait()
            return TokenPair(accessToken: "fresh", refreshToken: "rotated")
        }
        let server = TokenCheckingServer(validTokens: ["fresh", "token-b"])
        return (storage, makeRefreshingClient(server: server, storage: storage, handler: handler))
    }

    func testLogoutDuringRefreshStaysLoggedOut() async {
        defer { resetSharedState() }
        let started = TestSignal()
        let release = TestSignal()
        let (storage, client) = makeRefreshingSession(started: started, release: release)

        let request = Task { await client.outcome(of: "/a") }
        await started.wait()
        AuthState.shared.logout()
        release.fire()
        let outcome = await request.value

        XCTAssertTrue(outcome.isUnauthorized)
        XCTAssertNil(storage.currentToken, "a refresh that finishes after logout must not sign the user back in")
        XCTAssertNil(storage.refreshToken)
        XCTAssertFalse(AuthState.shared.isLoggedIn)
    }

    func testLoginDuringRefreshKeepsTheNewToken() async {
        defer { resetSharedState() }
        let started = TestSignal()
        let release = TestSignal()
        let (storage, client) = makeRefreshingSession(started: started, release: release)

        let request = Task { await client.outcome(of: "/a") }
        await started.wait()
        AuthState.shared.onLoginSuccess(token: "token-b", user: "B")
        release.fire()
        let outcome = await request.value

        XCTAssertTrue(outcome.isUnauthorized, "the previous session's request must not be retried with the new token")
        XCTAssertEqual(storage.currentToken, "token-b")
        XCTAssertTrue(AuthState.shared.isLoggedIn)
    }

    func testFailedLoginEndsThePreviousSession() {
        defer { resetSharedState() }
        let storage = makeSession()
        AuthState.shared.onLoginSuccess(token: "token-a", user: "A")
        let screen = DI.shared.viewModel(key: "profile") { ScreenViewModel() }
        var events: [AuthEvent] = []
        let subscription = AuthState.shared.authEvents.sink { events.append($0) }
        defer { subscription.cancel() }

        storage.acceptsNewTokens = false
        AuthState.shared.onLoginSuccess(token: "token-b", user: "B")

        XCTAssertNil(storage.currentToken, "requests must not go out as the previous user")
        XCTAssertNil(storage.refreshToken)
        XCTAssertFalse(AuthState.shared.isLoggedIn)
        XCTAssertNil(AuthState.shared.currentUser)
        XCTAssertEqual(events, [.loggedOut])
        XCTAssertFalse(screen === DI.shared.viewModel(key: "profile") { ScreenViewModel() })

        AuthState.shared.checkAuthStatus()
        XCTAssertFalse(AuthState.shared.isLoggedIn, "checking again must not bring the old session back")
    }

    func testFailedLoginWithNoPreviousSessionSendsNoEvent() {
        defer { resetSharedState() }
        let storage = makeSession()
        AuthState.shared.logout()
        storage.acceptsNewTokens = false
        var events: [AuthEvent] = []
        let subscription = AuthState.shared.authEvents.sink { events.append($0) }
        defer { subscription.cancel() }

        AuthState.shared.onLoginSuccess(token: "new-token", user: "Ada")

        XCTAssertFalse(AuthState.shared.isLoggedIn)
        XCTAssertNil(AuthState.shared.currentUser)
        XCTAssertTrue(events.isEmpty)
    }

    // MARK: - Refresh tokens (issue #62)

    func testLoginSavesBothTokens() {
        defer { resetSharedState() }
        let storage = makeSession()

        let signedIn = AuthState.shared.onLoginSuccess(tokens: TokenPair(accessToken: "a2", refreshToken: "r2"), user: "B")

        XCTAssertTrue(signedIn)
        XCTAssertEqual(storage.currentToken, "a2")
        XCTAssertEqual(storage.refreshToken, "r2")
        XCTAssertEqual(AuthState.shared.currentUser as? String, "B")
    }

    func testLoginThatCannotSaveBothTokensReportsFailure() {
        defer { resetSharedState() }
        let storage = makeSession()
        storage.acceptsNewTokens = false

        XCTAssertFalse(AuthState.shared.onLoginSuccess(tokens: TokenPair(accessToken: "a2", refreshToken: "r2")))

        XCTAssertNil(storage.currentToken)
        XCTAssertNil(storage.refreshToken)
        XCTAssertFalse(AuthState.shared.isLoggedIn)
    }

    func testLoginWithoutARefreshTokenDropsThePreviousUsers() {
        defer { resetSharedState() }
        let storage = makeSession()

        AuthState.shared.onLoginSuccess(token: "token-b", user: "B")

        XCTAssertEqual(storage.currentToken, "token-b")
        XCTAssertNil(storage.refreshToken, "a refresh would sign B in as the previous user")
    }

    func testLoginKeepsARefreshTokenTheAppSavedForIt() {
        defer { resetSharedState() }
        let storage = makeSession()
        storage.save(accessToken: "token-b", refreshToken: "refresh-b")

        AuthState.shared.onLoginSuccess(token: "token-b", user: "B")

        XCTAssertEqual(storage.refreshToken, "refresh-b")
    }

    func testCheckingTheStatusNoticesALogoutInAnotherProcess() {
        defer { resetSharedState() }
        resetSharedState()
        let item = MemorySecureItem(#"{"accessToken":"access","refreshToken":"refresh"}"#)
        let storage = KeychainExtendedTokenStorage(item: item)
        DI.shared.registerSingleton(TokenStorage.self, instance: storage)
        AuthState.shared.checkAuthStatus()
        XCTAssertTrue(AuthState.shared.isLoggedIn)

        item.delete()
        AuthState.shared.checkAuthStatus()

        XCTAssertFalse(AuthState.shared.isLoggedIn)
    }

    // MARK: - Events, plain storage and the login view model (#103)

    func testAuthEventsAnnounceEachChange() {
        defer { resetSharedState() }
        _ = makeSession()
        var events: [AuthEvent] = []
        let subscription = AuthState.shared.authEvents.sink { events.append($0) }
        defer { subscription.cancel() }

        AuthState.shared.onLoginSuccess(token: "t", user: "Ada")
        AuthState.shared.logout()
        AuthState.shared.onSessionExpired()

        XCTAssertEqual(events, [.loggedIn, .loggedOut, .sessionExpired])
    }

    func testLogoutWithPlainStorageClearsTheToken() {
        defer { resetSharedState() }
        resetSharedState()
        let storage = MockTokenStorage()
        storage.mockToken = "access"
        DI.shared.registerSingleton(TokenStorage.self, instance: storage)

        AuthState.shared.logout()

        XCTAssertNil(storage.currentToken)
        XCTAssertEqual(storage.clearCallCount, 1)
        XCTAssertFalse(AuthState.shared.isLoggedIn)
    }

    @MainActor
    private final class ProfileScreen: AuthAwareViewModel {}

    func testAuthAwareViewModelsSeeTheSharedState() {
        defer { resetSharedState() }
        _ = makeSession()
        let screen = ProfileScreen()

        XCTAssertTrue(screen.authState === AuthState.shared)
        XCTAssertTrue(screen.isLoggedIn)
        AuthState.shared.logout()
        XCTAssertFalse(screen.isLoggedIn)
    }

    private struct Credentials: Encodable {
        let password: String
    }

    private final class SignInScreen: AuthLoginViewModel<Credentials, TestUserResponse> {
        override func extractToken(from response: TestUserResponse) -> String? { "token-\(response.id)" }
        override func extractUser(from response: TestUserResponse) -> (any Sendable)? { response.name }
    }

    private func loginService() -> GenericMutationService<Credentials, TestUserResponse> {
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 7, name: "Ada", email: nil))
        let client = URLSessionNetworkClient(baseURL: URL(string: "https://api.test.com")!, session: session)
        return GenericMutationService(.post, "/login", requiresAuthentication: false, client: client)
    }

    func testLoginViewModelSignsInWithTheTokenItExtracts() async {
        defer { resetSharedState() }
        resetSharedState()
        let storage = MockTokenStorage()
        DI.shared.registerSingleton(TokenStorage.self, instance: storage)

        _ = await SignInScreen(service: loginService()).execute(Credentials(password: "secret"))

        XCTAssertEqual(storage.currentToken, "token-7")
        XCTAssertTrue(AuthState.shared.isLoggedIn)
        XCTAssertEqual(AuthState.shared.currentUser as? String, "Ada")
    }

    func testLoginViewModelWithoutATokenDoesNotSignIn() async {
        defer { resetSharedState() }
        resetSharedState()
        let storage = MockTokenStorage()
        DI.shared.registerSingleton(TokenStorage.self, instance: storage)
        let screen = AuthLoginViewModel<Credentials, TestUserResponse>(service: loginService())

        _ = await screen.execute(Credentials(password: "secret"))

        XCTAssertTrue(screen.isSuccess)
        XCTAssertNil(storage.currentToken, "the base class extracts no token")
        XCTAssertNil(screen.extractUser(from: TestUserResponse(id: 1, name: "x", email: nil)))
        XCTAssertFalse(AuthState.shared.isLoggedIn)
    }

    private final class TokenPairSignInScreen: AuthLoginViewModel<Credentials, TestUserResponse> {
        private(set) var failures: [NetworkError] = []
        override func extractTokens(from response: TestUserResponse) -> TokenPair? {
            TokenPair(accessToken: "access-\(response.id)", refreshToken: "refresh-\(response.id)")
        }
        override func onFailure(_ error: NetworkError) async { failures.append(error) }
    }

    func testLoginViewModelSavesTheRefreshToken() async {
        defer { resetSharedState() }
        let storage = makeSession()

        _ = await TokenPairSignInScreen(service: loginService()).execute(Credentials(password: "secret"))

        XCTAssertEqual(storage.currentToken, "access-7")
        XCTAssertEqual(storage.refreshToken, "refresh-7")
        XCTAssertTrue(AuthState.shared.isLoggedIn)
    }

    func testLoginViewModelFailsWhenTheTokensCannotBeSaved() async {
        defer { resetSharedState() }
        let storage = makeSession()
        storage.acceptsNewTokens = false
        let screen = TokenPairSignInScreen(service: loginService())

        let result = await screen.execute(Credentials(password: "secret"))

        guard case .failure(let error)? = result else { return XCTFail("signing in must not look successful") }
        XCTAssertEqual(screen.error, error)
        XCTAssertEqual(screen.failures, [error])
        XCTAssertFalse(screen.isSuccess)
        XCTAssertNil(screen.response)
        XCTAssertFalse(AuthState.shared.isLoggedIn)
        XCTAssertNil(storage.currentToken)
    }
}
