import Foundation
@testable import AsyncSwiftyNetworking

// Thread-safe test doubles for token refresh tests. A refresh runs in its own task, so every
// double here may be used from several threads at once.

// MARK: - Token Storage

/// Stores an access token and a refresh token in memory. Saves can be made to fail.
final class MemoryTokenStorage: ExtendedTokenStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var access: String?
    private var refresh: String?
    private var savesFail = false

    init(accessToken: String?, refreshToken: String? = nil) {
        access = accessToken
        refresh = refreshToken
    }

    var currentToken: String? { locked { access } }
    var refreshToken: String? { locked { refresh } }

    /// When `true`, saves fail and leave the tokens unchanged, like a locked Keychain.
    var failSaves: Bool {
        get { locked { savesFail } }
        set { locked { savesFail = newValue } }
    }

    @discardableResult func save(_ token: String) -> Bool {
        locked {
            guard !savesFail else { return false }
            access = token
            return true
        }
    }

    @discardableResult func save(accessToken: String, refreshToken: String) -> Bool {
        locked {
            guard !savesFail else { return false }
            access = accessToken
            refresh = refreshToken
            return true
        }
    }

    func clear() { locked { access = nil } }
    func clearAll() { locked { access = nil; refresh = nil } }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

// MARK: - Refresh Handler

/// A refresh handler that runs a script and records its calls and failures.
final class ScriptedRefreshHandler: TokenRefreshHandler, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    private var failures: [Error] = []
    private let script: @Sendable (Int) async throws -> TokenPair
    private let endsSession: (@Sendable (Error) -> Bool)?
    private let failureAction: (@Sendable () async -> Void)?

    /// - Parameters:
    ///   - endsSession: Overrides `shouldEndSession(after:)`; `nil` keeps the default rules.
    ///   - onFailure: Runs inside `onRefreshFailure(_:)`, after the failure is recorded.
    ///   - refresh: Performs refresh number 1, 2, 3…
    init(
        endsSession: (@Sendable (Error) -> Bool)? = nil,
        onFailure: (@Sendable () async -> Void)? = nil,
        refresh: @escaping @Sendable (Int) async throws -> TokenPair
    ) {
        self.endsSession = endsSession
        self.failureAction = onFailure
        self.script = refresh
    }

    var refreshCount: Int { locked { calls } }
    var failureCount: Int { locked { failures.count } }

    func refreshToken() async throws -> String {
        try await refreshTokens().accessToken
    }

    func refreshTokens() async throws -> TokenPair {
        let call = locked { () -> Int in
            calls += 1
            return calls
        }
        return try await script(call)
    }

    func shouldEndSession(after error: Error) -> Bool {
        endsSession?(error) ?? !RefreshTokenInterceptor.isTransientRefreshFailure(error)
    }

    func onRefreshFailure(_ error: Error) async {
        locked { failures.append(error) }
        await failureAction?()
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

// MARK: - Server

/// A server that accepts only its valid tokens, and records the token every request carried.
final class TokenCheckingServer: URLSessionProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private let validTokens: Set<String>
    private var log: [(path: String, token: String?)] = []
    private let beforeUnauthorized: (@Sendable (String) async -> Void)?

    /// - Parameters:
    ///   - validTokens: Access tokens the server accepts. Other requests get a 401.
    ///   - beforeUnauthorized: Runs before a 401 is returned, with the request's path, so a test
    ///     can hold the response back.
    init(validTokens: Set<String>, beforeUnauthorized: (@Sendable (String) async -> Void)? = nil) {
        self.validTokens = validTokens
        self.beforeUnauthorized = beforeUnauthorized
    }

    /// The tokens the requests to `path` carried, in order.
    func tokens(sentTo path: String) -> [String?] {
        lock.lock()
        defer { lock.unlock() }
        return log.filter { $0.path == path }.map(\.token)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        let token = request.value(forHTTPHeaderField: "Authorization").map { String($0.dropFirst("Bearer ".count)) }
        record(path: url.path, token: token)

        if let token, validTokens.contains(token) {
            return (Data(#"{"id": 1, "name": "Test"}"#.utf8), Self.response(url, statusCode: 200))
        }
        await beforeUnauthorized?(url.path)
        return (Data("{}".utf8), Self.response(url, statusCode: 401))
    }

    private func record(path: String, token: String?) {
        lock.lock()
        defer { lock.unlock() }
        log.append((path, token))
    }

    private static func response(_ url: URL, statusCode: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: nil)!
    }
}

// MARK: - Signal

/// A one-shot signal: `wait()` returns once `fire()` has been called.
/// Waiting ignores cancellation, like a refresh call that can't be cancelled.
final class TestSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func fire() {
        lock.lock()
        fired = true
        let pending = waiters
        waiters = []
        lock.unlock()
        pending.forEach { $0.resume() }
    }

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if fired {
                lock.unlock()
                continuation.resume()
            } else {
                waiters.append(continuation)
                lock.unlock()
            }
        }
    }
}

// MARK: - Locked Box

/// A value set from another task and read by the test.
final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?

    var value: Value? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func set(_ value: Value) {
        lock.lock()
        defer { lock.unlock() }
        stored = value
    }
}

/// Waits up to `seconds` for `box` to be filled, so a deadlock fails the test instead of
/// hanging the run.
func waitForValue<Value>(in box: LockedBox<Value>, seconds: TimeInterval = 10) async throws -> Value? {
    let deadline = Date().addingTimeInterval(seconds)
    while box.value == nil && Date() < deadline {
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    return box.value
}

// MARK: - Helpers

/// A client whose only interceptor is a `RefreshTokenInterceptor`.
func makeRefreshingClient(
    server: URLSessionProtocol,
    storage: TokenStorage,
    handler: TokenRefreshHandler
) -> URLSessionNetworkClient {
    let refresh = RefreshTokenInterceptor(tokenStorage: storage, refreshHandler: handler)
    return URLSessionNetworkClient(session: server, requestInterceptors: [refresh], responseInterceptors: [refresh])
}

extension URLSessionNetworkClient {
    /// The outcome of a GET to `path` on `https://api.test.com`, as a value.
    func outcome(of path: String) async -> Result<TestUserResponse, Error> {
        do {
            return .success(try await request(RequestBuilder.get(path), baseUrl: "https://api.test.com"))
        } catch {
            return .failure(error)
        }
    }
}

extension Result where Failure == Error {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }

    /// The `NetworkError` the request failed with, if it failed with one.
    var networkError: NetworkError? {
        if case .failure(let error) = self { return error as? NetworkError }
        return nil
    }

    var isUnauthorized: Bool { networkError == .unauthorized }
}
