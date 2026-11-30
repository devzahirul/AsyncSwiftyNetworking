import XCTest
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #14: ending a session, for any reason, must not leave the
/// previous user's tokens or cached screens behind.
///
/// AuthState is a shared singleton that resolves its storage from `DI.shared`, so these are
/// XCTest cases (run one at a time) and reset the shared state around each test.
@MainActor
final class AuthStateSessionTests: XCTestCase {

    private final class ExtendedStorage: ExtendedTokenStorage, @unchecked Sendable {
        var currentToken: String?
        var refreshToken: String?
        @discardableResult func save(_ token: String) -> Bool { currentToken = token; return true }
        @discardableResult func save(accessToken: String, refreshToken: String) -> Bool {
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
}
