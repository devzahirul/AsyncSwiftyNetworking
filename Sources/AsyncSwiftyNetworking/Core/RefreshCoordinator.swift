import Foundation

// MARK: - Sent Token

/// Which access token a failed request carried.
enum SentToken: Sendable {
    /// The request isn't available, or it used a non-bearer `Authorization` header.
    case unknown
    /// The request carried this bearer token, or no token (`nil`).
    case known(String?)
}

// MARK: - Refresh Context

/// Marks work done inside a token refresh. Task-local values are inherited by the requests
/// the refresh handler makes, which lets the interceptor recognise them.
enum RefreshContext {
    @TaskLocal static var isRefreshing = false
}

// MARK: - Session Snapshot

/// The tokens a storage holds at one moment.
struct SessionSnapshot: Equatable, Sendable {
    let accessToken: String?
    let refreshToken: String?

    init(of storage: TokenStorage) {
        accessToken = storage.currentToken
        refreshToken = (storage as? ExtendedTokenStorage)?.refreshToken
    }
}

// MARK: - Refresh Coordinator

/// Coordinates token refreshes for one token storage, across every interceptor and client
/// that uses it. Storage objects for the same Keychain item share a coordinator.
///
/// - One refresh runs at a time. Requests that get a 401 meanwhile wait for it. A request that is
///   cancelled stops waiting, and the refresh goes on (issue #126).
/// - `endSession()` starts a new session. A refresh that is still running is cancelled and its
///   tokens are discarded, and requests sent in the old session are never retried (issue #55).
/// - A rejected refresh calls `onRefreshFailure` once and is remembered, so later 401s fail
///   without sending the same tokens to the refresh endpoint again. If another process replaced
///   the tokens meanwhile, requests are retried with those instead (issue #124). A refresh that fails for a
///   reason that may go away keeps the session (issue #54).
/// - Refreshed tokens that couldn't be saved are kept in memory and used until a save succeeds.
///
/// State changes happen under `lock`, never across an `await`.
final class RefreshCoordinator: @unchecked Sendable {

    /// What a request that got a 401 should do next.
    enum Resolution: Sendable {
        /// Retry the request. The request interceptor attaches the current token.
        case retry
        /// There's no session to refresh: it ended, or no token is stored. Report the 401.
        case noSession
        /// The refresh token was rejected. Fail with `NetworkError.unauthorized`.
        case sessionExpired
        /// The refresh failed in a way that may go away, such as a timeout. Fail with this error.
        case failed(Error)
        /// The request was cancelled while it waited. The refresh goes on for the others.
        case cancelled
    }

    /// One refresh: what it replaces, and who to ask.
    private struct Job: Sendable {
        let id: UInt64
        let session: UInt64
        let replacing: SessionSnapshot
        let storage: TokenStorage
        let handler: TokenRefreshHandler
    }

    private struct RunningRefresh {
        let id: UInt64
        let session: UInt64
        let task: Task<Resolution, Never>
    }

    /// Refreshed tokens that couldn't be saved yet.
    private struct UnsavedTokens {
        let tokens: TokenPair
        let session: UInt64
        /// The access token the new tokens replace.
        let replacing: String?

        /// Whether these tokens still belong to the session `stored` describes.
        func apply(to stored: SessionSnapshot, in session: UInt64) -> Bool {
            guard self.session == session, let access = stored.accessToken else { return false }
            return access == replacing || access == tokens.accessToken
        }
    }

    private let lock = NSLock()
    private var currentSession: UInt64 = 0
    private var nextRefreshID: UInt64 = 0
    private var running: RunningRefresh?
    /// The refresh whose handler call is in progress, so `endSession()` can cancel it.
    private var cancellableRefreshID: UInt64?
    /// Tokens whose refresh was rejected in the current session.
    private var rejected: SessionSnapshot?
    private var unsaved: UnsavedTokens?

    /// The current session. Requests carry it, so a 401 from an ended session is recognised.
    var session: UInt64 {
        withLock { currentSession }
    }

    // MARK: - Ending a Session

    /// Starts a new session: cancels a running refresh and forgets everything about the old one.
    func endSession() {
        let refreshToCancel = withLock { () -> Task<Resolution, Never>? in
            currentSession &+= 1
            rejected = nil
            unsaved = nil
            let task = running?.id == cancellableRefreshID ? running?.task : nil
            // Leave the old refresh to its waiters; a 401 in the new session starts its own.
            running = nil
            return task
        }
        refreshToCancel?.cancel()
    }

    // MARK: - Tokens for Requests

    /// The access token to send: refreshed tokens that couldn't be saved yet, while they still
    /// apply, otherwise the stored token. Tries to save the unsaved tokens again first.
    func accessToken(in storage: TokenStorage) -> String? {
        guard withLock({ unsaved != nil }) else {
            return storage.currentToken
        }
        let stored = SessionSnapshot(of: storage)
        return withLock {
            guard let pending = unsaved else {
                return stored.accessToken
            }
            guard pending.apply(to: stored, in: currentSession) else {
                // Logged out, or a new login replaced the tokens: the unsaved ones no longer apply.
                unsaved = nil
                return stored.accessToken
            }
            if Self.save(pending.tokens, to: storage) {
                unsaved = nil
            }
            return pending.tokens.accessToken
        }
    }

    // MARK: - Handling a 401

    /// Decides what a request that got a 401 should do, refreshing the tokens if needed.
    /// - Parameters:
    ///   - sentToken: The token the request carried.
    ///   - session: The session the request was sent in, if known.
    ///   - storage: The token storage.
    ///   - handler: Performs the refresh.
    func resolveUnauthorized(
        sentToken: SentToken,
        session: UInt64?,
        storage: TokenStorage,
        handler: TokenRefreshHandler
    ) async -> Resolution {
        let request = UnauthorizedRequest(sentToken: sentToken, session: session, storage: storage, handler: handler)
        let caching = storage as? CachingTokenStorage
        var mayBeStale = caching != nil
        while true {
            switch decide(request, stored: SessionSnapshot(of: storage), mayBeStale: mayBeStale) {
            case .resolved(let resolution):
                return resolution
            case .wait(let refresh):
                // A cancelled request stops waiting. The refresh goes on: other requests need it, and
                // the server may already have replaced the refresh token.
                return await refresh.valueUnlessCancelled() ?? .cancelled
            case .readAgain:
                // Another process may have replaced the tokens. Refreshing with a stale refresh
                // token could end the session, so check first.
                caching?.reload()
                mayBeStale = false
            }
        }
    }

    /// A request that got a 401.
    private struct UnauthorizedRequest {
        let sentToken: SentToken
        let session: UInt64?
        let storage: TokenStorage
        let handler: TokenRefreshHandler
    }

    private enum Decision {
        case resolved(Resolution)
        case wait(Task<Resolution, Never>)
        /// The answer depends on `stored`, which came from a cache.
        case readAgain
    }

    private func decide(_ request: UnauthorizedRequest, stored: SessionSnapshot, mayBeStale: Bool) -> Decision {
        withLock {
            // The request was sent in a session that has since ended (a logout or a new login).
            if let session = request.session, session != currentSession {
                return .resolved(.noSession)
            }
            // A refresh for this session is already running: wait for it.
            if let running, running.session == currentSession {
                return .wait(running.task)
            }
            // The token was replaced after the request was sent: retry with the current one.
            if case .known(let sent) = request.sentToken, stored.accessToken != nil, sent != effectiveAccessToken(stored) {
                return .resolved(.retry)
            }
            if mayBeStale {
                return .readAgain
            }
            // Nothing is stored: the session ended after the request was sent, or never began.
            if case .known = request.sentToken, stored.accessToken == nil {
                return .resolved(.noSession)
            }
            // These tokens were already rejected: don't send them to the refresh endpoint again.
            if rejected == stored {
                return .resolved(.sessionExpired)
            }
            return .wait(startRefresh(replacing: stored, storage: request.storage, handler: request.handler))
        }
    }

    /// The token requests are sent with: unsaved tokens while they apply, else the stored token.
    /// Call with `lock` held.
    private func effectiveAccessToken(_ stored: SessionSnapshot) -> String? {
        if let unsaved, unsaved.apply(to: stored, in: currentSession) {
            return unsaved.tokens.accessToken
        }
        return stored.accessToken
    }

    /// Starts a refresh for the current session. Call with `lock` held.
    private func startRefresh(
        replacing stored: SessionSnapshot,
        storage: TokenStorage,
        handler: TokenRefreshHandler
    ) -> Task<Resolution, Never> {
        nextRefreshID &+= 1
        let job = Job(id: nextRefreshID, session: currentSession, replacing: stored, storage: storage, handler: handler)
        // Unstructured, so one waiter being cancelled doesn't cancel the refresh the others need.
        let task = Task { await self.run(job) }
        running = RunningRefresh(id: job.id, session: job.session, task: task)
        return task
    }

    // MARK: - Running a Refresh

    private func run(_ job: Job) async -> Resolution {
        defer { finish(job) }
        let tokens: TokenPair
        do {
            setCancellable(job.id, true)
            defer { setCancellable(job.id, false) }
            // Requests the handler makes inherit this value, so a 401 on them fails fast.
            tokens = try await RefreshContext.$isRefreshing.withValue(true) {
                try await job.handler.refreshTokens()
            }
        } catch {
            return await fail(job, with: error)
        }
        return commit(tokens, for: job)
    }

    private func fail(_ job: Job, with error: Error) async -> Resolution {
        // The session ended while refreshing; `endSession()` cancelled the call. Nothing to report.
        guard isCurrent(job.session) else {
            return .noSession
        }
        guard job.handler.shouldEndSession(after: error) else {
            return .failed(Self.requestError(for: error))
        }
        if let resolution = recordRejection(of: job) {
            return resolution
        }
        // Called once, by the refresh rather than by each waiting request. Requests the app makes
        // here (for example, to a logout endpoint) fail fast on a 401 instead of waiting for this
        // refresh, which is still running.
        await RefreshContext.$isRefreshing.withValue(true) {
            await job.handler.onRefreshFailure(error)
        }
        return .sessionExpired
    }

    /// Remembers that the job's tokens were rejected, or returns what to do instead when they are no
    /// longer the current ones, so the session must not end.
    private func recordRejection(of job: Job) -> Resolution? {
        withLock {
            // Logged out, or a new login started, since the refresh was rejected.
            guard job.session == currentSession else {
                return .noSession
            }
            // Another process may have used the refresh token first, which is why ours was
            // rejected. Then its new tokens are stored: retry with them (issue #124).
            // A missing token isn't a replacement: the handler may clear the storage itself, and
            // the app still has to hear that the session ended.
            (job.storage as? CachingTokenStorage)?.reload()
            if let current = job.storage.currentToken, current != job.replacing.accessToken {
                return .retry
            }
            rejected = job.replacing
            return nil
        }
    }

    private func commit(_ tokens: TokenPair, for job: Job) -> Resolution {
        withLock {
            // Logged out, or a new login started, while refreshing: discard the tokens.
            guard job.session == currentSession else {
                return .noSession
            }
            (job.storage as? CachingTokenStorage)?.reload()
            let now = SessionSnapshot(of: job.storage)
            if now != job.replacing {
                // Cleared directly, without `endSession()`: the session is over.
                if job.replacing.accessToken != nil && now.accessToken == nil {
                    return .noSession
                }
                // Someone else replaced the tokens meanwhile (a login, or a refresh through another
                // storage instance). Keep theirs, and retry with them.
                return .retry
            }
            rejected = nil
            if Self.save(tokens, to: job.storage) {
                unsaved = nil
            } else {
                // Keep them for this process, so the retry works and a rotated refresh token isn't
                // lost. `accessToken(in:)` tries to save them again.
                unsaved = UnsavedTokens(tokens: tokens, session: job.session, replacing: job.replacing.accessToken)
            }
            return .retry
        }
    }

    // MARK: - Helpers

    private func finish(_ job: Job) {
        withLock {
            if running?.id == job.id {
                running = nil
            }
        }
    }

    private func setCancellable(_ id: UInt64, _ cancellable: Bool) {
        withLock {
            if cancellable {
                cancellableRefreshID = id
            } else if cancellableRefreshID == id {
                cancellableRefreshID = nil
            }
        }
    }

    private func isCurrent(_ session: UInt64) -> Bool {
        withLock { session == currentSession }
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// Saves both tokens when the server rotated the refresh token, else the access token.
    private static func save(_ tokens: TokenPair, to storage: TokenStorage) -> Bool {
        if let refreshToken = tokens.refreshToken, let extendedStorage = storage as? ExtendedTokenStorage {
            // The server rotated the refresh token: the old one may already be invalid.
            return extendedStorage.save(accessToken: tokens.accessToken, refreshToken: refreshToken)
        }
        return storage.save(tokens.accessToken)
    }

    /// The error a waiting request fails with after a refresh that may work later.
    static func requestError(for refreshError: Error) -> Error {
        switch refreshError {
        case let urlError as URLError:
            return NetworkError.from(urlError)
        case is CancellationError:
            return NetworkError.cancelled
        default:
            return refreshError
        }
    }
}
