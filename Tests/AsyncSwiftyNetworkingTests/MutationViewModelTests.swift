import XCTest
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #29: a failed mutation after an earlier success must report the
/// failure, not the earlier response.
///
/// GenericMutationService resolves its client from `DI.shared`, so these are XCTest cases
/// (run one at a time) and reset the container around each test.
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
        DI.shared.reset()
        let client = URLSessionNetworkClient(
            session: ScriptedSession(statuses: statuses),
            baseURL: "https://api.test.com",
            hasLoggingInterceptor: false,
            hasAuthInterceptor: false,
            hasRefreshInterceptor: false
        )
        DI.shared.registerSingleton(URLSessionNetworkClient.self, instance: client)
        return GenericMutationViewModel(service: GenericMutationService(.post, "/login"))
    }

    func testFailureAfterSuccessReportsTheFailure() async throws {
        defer { DI.shared.reset() }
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
        defer { DI.shared.reset() }
        let vm = makeViewModel(statuses: [422, 200])

        _ = await vm.execute(Credentials(password: "wrong"))
        XCTAssertNotNil(vm.error)

        let result = await vm.execute(Credentials(password: "right"))
        guard case .success? = result else { return XCTFail("expected success") }
        XCTAssertNil(vm.error)
        XCTAssertNotNil(vm.response)
        XCTAssertTrue(vm.isSuccess)
    }
}
