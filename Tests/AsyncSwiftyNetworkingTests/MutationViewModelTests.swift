import XCTest
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #29: a failed mutation after an earlier success must report the
/// failure, not the earlier response.
///
/// The service is given its client directly (#88), so these tests don't touch `DI.shared`.
@MainActor
final class MutationViewModelTests: XCTestCase {

    private struct Credentials: Encodable { let password: String }

    /// Answers successive requests with the given status codes.
    private final class ScriptedSession: URLSessionProtocol, @unchecked Sendable {
        private let lock = NSLock()
        private var statuses: [Int]
        init(statuses: [Int]) { self.statuses = statuses }
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            lock.lock()
            let status = statuses.isEmpty ? 200 : statuses.removeFirst()
            lock.unlock()
            let body = status == 200 ? #"{"id": 1, "name": "Sam"}"# : #"{"message": "Wrong password"}"#
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (Data(body.utf8), response)
        }
    }

    private func makeViewModel(statuses: [Int]) -> GenericMutationViewModel<Credentials, TestUserResponse> {
        let client = URLSessionNetworkClient(
            session: ScriptedSession(statuses: statuses),
            baseURL: "https://api.test.com"
        )
        return GenericMutationViewModel(service: GenericMutationService(.post, "/login", client: client))
    }

    func testFailureAfterSuccessReportsTheFailure() async throws {
        let vm = makeViewModel(statuses: [200, 422])

        let first = await vm.execute(Credentials(password: "right"))
        guard case .success(let user)? = first else {
            return XCTFail("expected the first call to succeed, got \(String(describing: first))")
        }
        XCTAssertEqual(user.id, 1)

        let second = await vm.execute(Credentials(password: "wrong"))
        guard case .failure(let error)? = second else {
            return XCTFail("expected the second call to fail, got \(String(describing: second))")
        }
        XCTAssertEqual(error, .serverError(statusCode: 422, message: "Wrong password", data: Data(#"{"message": "Wrong password"}"#.utf8)))
        XCTAssertNil(vm.response, "the earlier response must not survive a failed call")
        XCTAssertFalse(vm.isSuccess)
        XCTAssertFalse(vm.isLoading)
    }

    func testSuccessClearsThePreviousError() async throws {
        let vm = makeViewModel(statuses: [422, 200])

        _ = await vm.execute(Credentials(password: "wrong"))
        XCTAssertNotNil(vm.error)

        let result = await vm.execute(Credentials(password: "right"))
        guard case .success? = result else { return XCTFail("expected success") }
        XCTAssertNil(vm.error)
        XCTAssertNotNil(vm.response)
        XCTAssertTrue(vm.isSuccess)
    }

    // MARK: - Cancellation, the default container and the login view model (#103)

    /// Fails every request with `error`.
    private final class FailingSession: URLSessionProtocol, @unchecked Sendable {
        let error: Error
        init(error: Error) { self.error = error }
        func data(for request: URLRequest) async throws -> (Data, URLResponse) { throw error }
    }

    private func viewModel(failingWith error: Error) -> GenericMutationViewModel<Credentials, TestUserResponse> {
        let client = URLSessionNetworkClient(session: FailingSession(error: error), baseURL: "https://api.test.com")
        return GenericMutationViewModel(service: GenericMutationService(.post, "/login", client: client))
    }

    func testCancelledRequestIsNotAnError() async {
        // URLSession reports a cancelled task as URLError(.cancelled): NetworkError.cancelled.
        let vm = viewModel(failingWith: URLError(.cancelled))

        let result = await vm.execute(Credentials(password: "x"))

        XCTAssertNil(result)
        XCTAssertNil(vm.error)
        XCTAssertFalse(vm.isLoading)
    }

    func testCancellationErrorIsNotAnError() async {
        let vm = viewModel(failingWith: CancellationError())

        let result = await vm.execute(Credentials(password: "x"))

        XCTAssertNil(result)
        XCTAssertNil(vm.error)
    }

    func testDefaultInitResolvesFromTheSharedContainer() async {
        DI.shared.reset()
        defer { DI.shared.reset() }
        let vm = GenericMutationViewModel<Credentials, TestUserResponse>()

        let result = await vm.execute(Credentials(password: "x"))

        let expected = NetworkError.underlying(
            DIError.notRegistered(type: "GenericMutationService<Credentials, TestUserResponse>").description
        )
        XCTAssertEqual(vm.error, expected)
        XCTAssertEqual(result, .failure(expected))
    }

    private final class SignIn: LoginMutationViewModel<Credentials, TestUserResponse> {
        override func extractToken(from response: TestUserResponse) -> String? { "token-\(response.id)" }
    }

    func testLoginViewModelSavesTheTokenItExtracts() async {
        DI.shared.reset()
        defer { DI.shared.reset() }
        let storage = MockTokenStorage()
        DI.shared.registerSingleton(TokenStorage.self, instance: storage)
        let client = URLSessionNetworkClient(session: ScriptedSession(statuses: [200]), baseURL: "https://api.test.com")

        _ = await SignIn(service: GenericMutationService(.post, "/login", client: client)).execute(Credentials(password: "x"))

        XCTAssertEqual(storage.savedTokens, ["token-1"])
    }

    private final class PairSignIn: LoginMutationViewModel<Credentials, TestUserResponse> {
        override func extractTokens(from response: TestUserResponse) -> TokenPair? {
            TokenPair(accessToken: "access-\(response.id)", refreshToken: "refresh-\(response.id)")
        }
    }

    private func signInWithPair(into storage: TokenStorage) async -> PairSignIn {
        DI.shared.reset()
        defer { DI.shared.reset() }
        DI.shared.registerSingleton(TokenStorage.self, instance: storage)
        let client = URLSessionNetworkClient(session: ScriptedSession(statuses: [200, 200]), baseURL: "https://api.test.com")
        let viewModel = PairSignIn(service: GenericMutationService(.post, "/login", client: client))
        await viewModel.execute(Credentials(password: "x"))
        return viewModel
    }

    func testLoginViewModelSavesTheRefreshToken() async {
        let storage = MemoryTokenStorage(accessToken: "old", refreshToken: "old-refresh")

        let viewModel = await signInWithPair(into: storage)

        XCTAssertTrue(viewModel.isSuccess)
        XCTAssertEqual(storage.currentToken, "access-1")
        XCTAssertEqual(storage.refreshToken, "refresh-1")
    }

    func testLoginViewModelFailsAndSignsOutWhenTheTokensCannotBeSaved() async {
        let storage = MemoryTokenStorage(accessToken: "old", refreshToken: "old-refresh")
        storage.failSaves = true

        let viewModel = await signInWithPair(into: storage)

        XCTAssertFalse(viewModel.isSuccess)
        XCTAssertNil(viewModel.response)
        XCTAssertNotNil(viewModel.error)
        XCTAssertNil(storage.currentToken, "requests must not go out as the previous user")
        XCTAssertNil(storage.refreshToken)

        storage.failSaves = false
        let retry = await viewModel.execute(Credentials(password: "x"))
        guard case .success? = retry else { return XCTFail("the earlier failure must not stick") }
        XCTAssertEqual(storage.refreshToken, "refresh-1")
    }

    func testLoginViewModelWithoutATokenSavesNothing() async {
        DI.shared.reset()
        defer { DI.shared.reset() }
        let storage = MockTokenStorage()
        DI.shared.registerSingleton(TokenStorage.self, instance: storage)
        let client = URLSessionNetworkClient(session: ScriptedSession(statuses: [200, 422]), baseURL: "https://api.test.com")
        let vm = LoginMutationViewModel<Credentials, TestUserResponse>(service: GenericMutationService(.post, "/login", client: client))

        _ = await vm.execute(Credentials(password: "x"))
        let failure = await vm.execute(Credentials(password: "wrong"))

        XCTAssertTrue(storage.savedTokens.isEmpty, "the base class extracts no token")
        guard case .failure? = failure else { return XCTFail("expected the 422 to be reported") }
        XCTAssertNotNil(vm.error)
    }
}
