import XCTest
@testable import AsyncSwiftyNetworking

/// Tests for issue #62: a login saves the refresh token too, never keeps the previous user's, and
/// fails if the tokens can't be saved.
///
/// XCTest cases that reset the shared state, for the reasons in `AuthStateSessionTests`.
@MainActor
final class AuthStateLoginTokenTests: XCTestCase {

    private struct Credentials: Encodable {
        let password: String
    }

    private func resetSharedState() {
        DI.shared.reset()
        AuthState.shared.reset()
    }

    /// A signed-in previous user.
    private func makeSession() -> MemoryTokenStorage {
        resetSharedState()
        let storage = MemoryTokenStorage(accessToken: "access", refreshToken: "refresh")
        DI.shared.registerSingleton(TokenStorage.self, instance: storage)
        AuthState.shared.checkAuthStatus()
        return storage
    }

    private func loginService() -> GenericMutationService<Credentials, TestUserResponse> {
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 7, name: "Ada", email: nil))
        let client = URLSessionNetworkClient(baseURL: URL(string: "https://api.test.com")!, session: session)
        return GenericMutationService(.post, "/login", requiresAuthentication: false, client: client)
    }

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
        storage.failSaves = true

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
        storage.failSaves = true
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
