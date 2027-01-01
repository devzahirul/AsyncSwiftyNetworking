# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/). Issue numbers refer to this repository.

## [Unreleased]

### Fixed
- Clients whose storage objects used the same Keychain item refreshed separately, so the same
  refresh token could be sent twice. They now share one refresh, and ending the session through one
  storage object applies to all of them. (#125)
- Cancelling a request that was waiting for a token refresh didn't end it until the refresh finished.
  It now throws `CancellationError` at once, and the refresh goes on for other requests. (#126)
- With `withAuth`, a request to a host that doesn't get the access token was sent twice when it got a
  401, even a POST. It's now sent once. (#127)

### Changed
- The example app was rebuilt. It runs on bundled demo data without a TMDB account, has working
  search, paging, favorites and error states, and keeps an optional TMDB token in the Keychain.

## [2.2.0] - 2026-12-24

### Fixed
- A very large `Retry-After` in a 429 response crashed the app when the error's `userMessage`,
  `localizedDescription` or `description` was read. (#122)
- The server's error message was replaced by a general one when another field of the error body had
  an unexpected type, such as a numeric `code` or a list of `errors`. (#123)
- A rejected token refresh signed the user out even if another process, such as an app extension,
  had already saved new tokens. Requests are now retried with those tokens. (#124)
- `KeychainTokenStorage` and `KeychainExtendedTokenStorage` read the Keychain on every request,
  twice with `withAuth`, blocking one of Swift's few concurrency threads each time. They now read
  it once and share the result between instances. The Keychain is read again before a token
  refresh, by `checkAuthStatus()`, and after `reload()`. Items with an `accessGroup` aren't
  cached. (#61)
- `KeychainExtendedTokenStorage` could store a new access token next to an old refresh token if
  the second of its two writes failed. Both are now in one Keychain item. (#62)
- `AuthState.onLoginSuccess(token:user:)` and `LoginMutationViewModel` kept the previous user's
  refresh token, so the next refresh could continue as that user. (#62)
- `AuthLoginViewModel` and `LoginMutationViewModel` reported success when the token couldn't be
  saved. The mutation now fails, and no earlier session is left behind. (#62)
- `NetworkError.errorDescription` now returns `localizedDescription` instead of the debug-prefixed
  `description`, so catching `Error` and `NetworkError` produce the same message.
- `NetworkErrorView(error:onRetry:)` showed a "Sign In" or "Contact Support" button that only
  retried. Its button now says "Try Again", and the icon matches the kind of error.
- `RetryPolicy.isSafeToRetry` rejects empty or whitespace-only `Idempotency-Key` headers instead
  of treating them as safe to retry.
- `URLSessionNetworkClient.withAuth` fails closed (allows no hosts) when `baseURL` is malformed
  or has no host, instead of widening `allowedHosts` to all HTTPS hosts.
- `KeychainTokenStorage.save(_:)` retries `SecItemUpdate` once if `SecItemAdd` returns
  `errSecDuplicateItem` due to a concurrent writer.
- `AuthState.onLoginSuccess` marked the user logged in even if the token couldn't be saved, and
  requests kept using the previous user's token. Now nobody is signed in: the previous session's
  tokens and cached view models are cleared, and `.loggedOut` is sent if someone was logged in.
- `UserDefaultsTokenStorage.save(_:)` no longer calls deprecated `UserDefaults.synchronize()`.
- `DI.viewModel(_:factory:)` keys cached ViewModels by type identity (`ObjectIdentifier`), keeping
  same-named types in different modules separate while preserving name-based
  `clearViewModel(key:)` and `clearViewModels(withPrefix:)`. A view model cached by type is no
  longer returned for a custom key that equals the type's name, or the other way round.
- `requestResult` reported a cancelled call as `.failure(.underlying("… CancellationError …"))`,
  so screens showed an error when the user navigated away. It now returns `.failure(.cancelled)`.
  (#64)
- A `304 Not Modified` reply to `ifNoneMatch(_:)` was shown to users as "Something went wrong".
  It's now recognisable with `NetworkError.isNotModified`, and its `userMessage` says the content
  hasn't changed. (#64)
- A header set in a different spelling from one already there, such as
  `.header("content-type", "application/xml")` on a builder whose default is `Content-Type`,
  was sent or dropped at random: about half the requests sent the default. `RequestBuilder` now
  treats header names case-insensitively and the last value set wins, as with `URLRequest`. An
  `Endpoint` whose own `headers` hold two spellings of one name now sends the same one every
  time: the spelling that sorts last. (#93)
- `encoder(_:)` called after `body(_:)` was ignored, so the body kept the default encoding (for
  example, dates as seconds since 2001). The body is now encoded again with the new encoder. If
  that encoder can't encode it, the request fails instead of sending the earlier bytes. (#95)
- The DI container keyed registrations by bare type name, so two types with the same name in
  different modules (such as `Profile`) shared one: registering the second replaced the first,
  resolving one could find the other's factory, and resolving one from the other's factory
  was reported as a dependency cycle. Registrations are now keyed by the type itself; messages
  still show the name. The view-model cache's keys are unchanged. (#98)
- Signatures that 2.1.0, and the unreleased changes since, replaced with versions taking an extra
  defaulted parameter are back alongside the new ones: `LoggingInterceptor`'s 2.0.0 initializer,
  the services' and `GenericMutationService`'s 2.1.0 initializers, and the 2.1.0 forms of
  `withDefaultInterceptors`, `withAuth`, `mobile` and `custom`. Calls compiled either way;
  references to them by name (such as `GenericNetworkService.init`) compile again.
  `GenericMutationViewModel.init(container:)` is a convenience initializer, so the open class
  gains no designated initializer. Found by the new API check. (#71)

### Added
- `AuthState.onLoginSuccess(tokens:user:)`, which also saves a refresh token and returns whether
  the user is signed in, and `extractTokens(from:)` on both login view models. (#62)
- `reload()` on both Keychain storages, for when another process may have changed the tokens. (#61)
- `PrivacyInfo.xcprivacy` bundled with the package declaring `UserDefaults` API usage (`CA92.1`).
- `NetworkErrorView.init(error:onAction:)` for handling all `RecoveryAction` cases, and an
  `onAction:` parameter on `NetworkDataView` and `NetworkListDataView` for handling "Sign In" and
  "Contact Support" in their error state.
- `URLSessionNetworkClient.withAuth(..., configuration:, session:)` overload accepting a custom
  `NetworkConfiguration`.
- `DI.clearViewModel(_:)` for clearing a cached ViewModel by exact type identity.
- `DIError` now conforms to `LocalizedError`.
- `DI.resolveOrThrow(_:)` and `DIError`: a missing registration or a dependency cycle can be
  handled instead of stopping the app. `register(_:factory:)` accepts throwing factories, so a
  factory can resolve its dependencies with `resolveOrThrow`. (#90)
- `DI.init()` is public, for containers of your own, for example in tests that run in parallel.
  The generic services and view models take a `container:` (default `DI.shared`). (#88)
- `GenericNetworkService`, `GenericListService` and `GenericMutationService` accept any
  `NetworkClient` with a `baseURL:`, and `GenericMutationService` also accepts a
  `URLSessionNetworkClient`, like the other two. (#88)
- `session:` on `withAuth`, `withDefaultInterceptors`, `mobile` and `custom`, and `tokenStorage:`
  on `withDefaultInterceptors`, so they can be tested without the network or the global token
  storage. (#89)
- `NetworkError.isNotModified`. (#64)
- `NetworkResult.value(forHTTPHeaderField:)`, a case-insensitive header lookup. HTTP/2 sends
  header names in lowercase, so `headers["ETag"]` could miss. (#64)

### Changed
- `KeychainExtendedTokenStorage` moves tokens from its two old Keychain items to a new one the
  first time it reads them. Code that reads the old items directly no longer finds them, and
  going back to 2.1 signs users out. (#62)
- `withAuth` clients have one request interceptor fewer: `RefreshTokenInterceptor` attaches the
  token, without an `AuthInterceptor`. `hasAuthInterceptor` is still `true`. (#61)
- `NetworkError`'s classification now agrees with the client's own retries (#94):
  - `isRetryable` is true exactly for what the client retries: timeouts, no connection, rate
    limiting, and the statuses 408, 429, 500, 502, 503 and 504. It was true for every 5xx
    (including 501 and 505, which a retry can't fix) and false for 408 and `.rateLimited`;
    it disagreed with the client in 100 of 512 cases checked. `RetryPolicy` now uses it, so
    the two can't drift apart.
  - `recoveryAction` is `.retry` exactly when `isRetryable` is true, so "Try Again" is no
    longer offered for 501, 505 and similar statuses.
  - `isClientError` includes `.rateLimited` (a 429), as it already did for `.serverError(429)`.
  - An empty server message counts as no message in `description` and `localizedDescription`,
    which were empty strings.
- `GenericMutationService.execute(_:)` without a registered `URLSessionNetworkClient`, and
  `GenericMutationViewModel.execute(_:)` without a registered service, stopped the app. They now
  report `NetworkError.underlying` with the `DIError` message, like the other generic services
  and view models. Their message for a missing registration changed to the `DIError` wording. (#90)
- `RequestBuilder.headers` keeps one entry per header name, in the spelling set last. After
  `.header("content-type", ...)` it has a `content-type` entry and no `Content-Type` entry, so
  look headers up case-insensitively. (#93)

### Deprecated
- `NetworkError.noData`, `NetworkError.retryExhausted` and `RefreshTokenError.maxRetriesExceeded`,
  which the library never produces; they will be removed in 3.0. Matching them in a `switch`
  doesn't warn, so exhaustive switches are unaffected. (#64)

## [2.1.0] - 2026-12-02

A security and reliability release, source-compatible with 2.0. Token refresh now handles
logouts and failures correctly, logs keep credentials and personal data out, and requests,
retries and view models behave correctly in cases that used to fail. Each fix comes with a
regression test that fails on 2.0.0.

**Upgrading:** no code changes are needed. Review the **Changed** section: requests waiting on
a refresh that failed for a temporary reason now fail with that error instead of
`.unauthorized`, more log fields are redacted, and 501/505 responses are no longer retried
while 408 is.

### Highlights
- Logging out while a token is being refreshed can no longer sign the user back in, and a
  timeout during a refresh no longer logs the user out. (#55, #54)
- `LoggingInterceptor` recognises sensitive fields however they're spelled and removes JWTs
  anywhere, and costs microseconds per response when nothing is being logged. (#60)
- `send(_:)` and `data(_:)` for responses without a body and for raw bytes. (#56)

### Fixed
- Logging out while a token refresh was running signed the user back in: the refresh saved
  new tokens after the logout. A refresh that finishes after the session ended is now
  discarded, a new login is never overwritten by the previous session's refresh, and requests
  from an ended session are never retried. (#55)
- A refresh that failed for a temporary reason, such as a timeout, a lost connection or a 5xx,
  ended the session. Now only a rejected refresh token does. (#54)
- `onRefreshFailure` was called once for every request waiting on a failed refresh. It's now
  called once per refresh. (#54)
- After a refresh token was rejected, every later 401 sent it to the refresh endpoint again.
  It's now sent once, until new tokens are saved. (#54)
- Refreshed tokens that couldn't be saved were dropped, so the retry failed with
  `.unauthorized` and a rotated refresh token was lost. They're now kept in memory and saved
  on a later request. (#54)
- `LoggingInterceptor` let most credentials and personal data through: its exact-name lists
  matched 7% of the sensitive field names in a sample of real APIs (Firebase, Auth0, AWS,
  Stripe, Okta and others). Names are now split into words and matched by what they hold, which
  caught about four in five sensitive names in API vocabularies the rules weren't tuned on,
  while leaving `token_type`, `max_tokens` or `author` visible. JWTs are removed by their shape
  wherever they appear, and so are email addresses in URL paths and OAuth authorization codes. (#60)
- `LoggingInterceptor` formatted every request and response body, up to 256 KB, even when no
  debug message was being recorded: about 60 ms of CPU for a 115 KB response in a Linux benchmark.
  Headers and bodies are now formatted only when their message will be recorded. (#60)
- `AuthInterceptor` and `RefreshTokenInterceptor` replaced an `Authorization` header the request
  set itself, which could send the user's token to a third-party API. A request's own
  `Authorization` header is now kept, and a 401 on it doesn't start a token refresh. (#63)
- `GenericNetworkViewModel` and `GenericListViewModel` showed whichever load finished last, so a
  slow, older load could replace newer data (user 1's profile on user 2's screen). Starting a
  load now cancels the one in progress, only the newest load's result is published, and
  cancelling the caller (such as SwiftUI cancelling a view's `.task`) cancels the request. (#59)
- `send(_:as:)` returned empty data for `RawDataResponse` when the body was JSON, and failed for
  `VoidResponse` on a 204 and for `Data`. It now handles them as `request(_:)` does: `Data` and
  `RawDataResponse` get the raw body, and `VoidResponse` accepts any body or none. Decoding an
  empty body into a model explains the problem, and decoding `RawDataResponse` directly from
  JSON throws instead of returning empty data. (#56)
- Percent-escapes in an endpoint path were encoded a second time (`a%20b` was sent as
  `a%2520b`), so a path segment couldn't contain a literal `?` or `%`, and a base URL's own
  escapes (`/a%2Fb`) were decoded. Paths now keep valid escapes and encode only what needs it. A
  query written in the path is never dropped: on iOS 15 and 16 it was lost if it contained a
  character such as a space. (#57)
- DNS failures, unreachable hosts and failed TLS connections were never retried, even with
  `.mobile`, because the transport error code was lost before the retry decision. A 408 wasn't
  retried, while a 501 or 505 was. Retries now cover the transport errors and statuses that
  Alamofire's default policy retries (plus 429), and callers still get the same `NetworkError`.
  (#58)
- A `Retry-After` longer than 60 seconds was cut to 60, so the request was retried before the
  server allowed it. Such a request now fails at once with the server's delay. A 503's
  `Retry-After` was ignored; it's now honoured like a 429's. (#58)

### Added
- `RetryPolicy.retryableStatusCodes` and `RetryPolicy.retryableURLErrorCodes`, the failures that
  are retried. (#58)
- `send(_:)` with no result, for responses without a body, and `data(_:)`, which returns the raw
  body and the `HTTPURLResponse`. Both have `baseUrl:` variants and use the same interceptors,
  retries and status checks as `send(_:as:)`. (#56)
- `LoggingInterceptor(redactsSensitiveNames:)`, on by default, controls the name rules. (#60)
- `TokenRefreshHandler.shouldEndSession(after:)` decides which refresh errors end the session.
  `RefreshTokenInterceptor.isTransientRefreshFailure(_:)` holds the default rules. (#54)
- `RefreshTokenInterceptor.endSession(for:)` ends a session for apps that clear or replace
  tokens without `AuthState`. (#55)

### Changed
- `LoggingInterceptor` marks each line for the system log: method, status code and host are
  public, the URL path and query are private and stored as a hash, and headers and bodies are
  private. Before, every line was private as a whole. (#60)
- `LoggingInterceptor` doesn't show the client's internal headers, such as
  `X-Skip-Authentication`, which are never sent. (#60)
- When a refresh fails for a temporary reason, the waiting requests now fail with that error
  (for example `.timeout`) instead of `.unauthorized`, and `onRefreshFailure` isn't called. (#54)
- `AuthState` and `LoginMutationViewModel` end the previous session before clearing or saving
  tokens. (#55)

## [2.0.0] - 2026-11-30

A security and reliability release. It fixes credential leaks in logs and requests, token refresh
races and deadlocks, unsafe retries, and decoding and URL bugs, and adds a simpler way to build
clients and decode responses.

**Upgrading:** 2.0 is a major version because of one source-breaking change: `AuthService` now
requires a `baseUrl`. Everything else is source-compatible, but some defaults changed. See
[Upgrading from 1.x](README.md#upgrading-from-1x) for what to check.

### Highlights
- `URLSessionNetworkClient(baseURL:)` and `send(_:)`: create a client for your API once, then
  decode any `Decodable`, with no `statusCode` boilerplate.
- Credentials stay out of logs, out of plain-HTTP requests and away from third-party hosts.
- Token refresh is correct under concurrency, supports rotating refresh tokens and can't deadlock.
- Retries never repeat a POST or PATCH unless you say it's safe.

### Security
- The access token is sent only over HTTPS (plain `http` only to `localhost`), and only to
  `allowedHosts` when set. `withAuth(baseURL:)` scopes it to the base URL's host. (#5)
- Per-endpoint logging opt-outs (`loggingEnabled`, `logLevel`) are now honoured; they were
  silently ignored. (#2)
- `LoggingInterceptor` redacts `Authorization`, cookies, API keys, sensitive query parameters
  and JSON or form fields such as `password` and `token`. Responses follow their request's logging
  settings, and the interceptor's level is a ceiling. Multipart and binary bodies are never logged. (#3)
- The client's internal `X-Log-*` / `X-Skip-Authentication` / `X-Token-Refresh-Retry` headers are
  never sent to servers. (#4)
- Multipart field names, file names and MIME types are escaped, so user-supplied names can't
  inject headers or parts. (#36)
- The example app's TMDB token was removed from source; it is read from `TMDB_BEARER_TOKEN`. (#1)

### Added
- `URLSessionNetworkClient(baseURL:session:configuration:decoder:requestInterceptors:responseInterceptors:)`.
  The public initializer can now set a base URL. (#33)
- `send(_:as:)` and `send(_:baseUrl:as:)` decode any `Decodable`, including arrays, scalars and
  models without a `statusCode` property, through the same pipeline as `request`. (#23)
- `.get(_:)`, `.post(_:)`, `.put(_:)`, `.delete(_:)` and `.patch(_:)` shorthand wherever an
  `Endpoint` is expected, so `client.send(.get("/users"))` compiles. Before, it didn't.
- `Endpoint.requiresAuthentication` and `RequestBuilder.noAuthentication()`: endpoints such as
  login send no bearer token, and their 401s don't start a token refresh. (#10)
- `RequestBuilder.noLogging()` and `.logLevel(_:)`. (#2)
- `TokenRefreshHandler.refreshTokens()` returning a `TokenPair`, for servers that rotate refresh
  tokens. The default implementation calls `refreshToken()`. (#11)
- `ResponseInterceptor.intercept(_:data:for:)`, which also receives the request. The default
  implementation calls the existing method. (#3)
- `AuthInterceptor` / `RefreshTokenInterceptor` `allowedHosts:`. (#5)
- `KeychainTokenStorage.lastFailureStatus` and a configurable `accessible:` class. (#13)
- `RetryPolicy.maximumDelay`, `idempotentMethods`, `isSafeToRetry(_:)`,
  `retryAfterInterval(from:now:)`. (#19)
- `GenericMutationService` `loggingEnabled:` and `requiresAuthentication:` options.
- `GenericMutationViewModel.execute(_:)` returns the call's result (`@discardableResult`). (#29)
- A release workflow: pushing a version tag on `main`, or running the workflow manually from
  `main`, runs CI and publishes the GitHub release.

### Changed
- **Breaking:** `AuthService` no longer defaults to a hard-coded `http://` backend; `baseUrl` is
  required. (#6)
- `withDefaultInterceptors(enableLogging:)` no longer logs by default.
- Retries apply only to idempotent methods, or to requests with an `Idempotency-Key` header.
  429 responses are retried after `Retry-After`, given as seconds or as an HTTP date. Backoff
  gets jitter, and every delay is capped at 60 seconds. (#19)
- `NetworkConfiguration.mobile` uses `.useProtocolCachePolicy` and a 20-second timeout. (#20)
- A `RequestBuilder` body that fails to encode fails the request instead of sending it without
  a body. Dictionary query parameters are added in name order. (#35)
- Clients that share a token storage share one refresh, and a 401 on a token that was already
  replaced retries without refreshing again. (#7, #8)
- `hasLoggingInterceptor` / `hasAuthInterceptor` / `hasRefreshInterceptor` reflect the
  client's real interceptors. (#34)

### Fixed
- DI deadlocked when a factory resolved another dependency. (#26)
- Token refresh deadlocked when the refresh call itself got a 401. (#9)
- A wrong password at login started a token refresh. (#10)
- `requestVoid` failed on 204 No Content and other empty bodies. (#15)
- `PaginatedResponse` and `AuthResponse` couldn't be decoded with the default decoder. (#16)
- URL building: double slashes, lost base-URL queries, `?` in paths, unencoded `+`. (#18)
- Cancellation surfaced as an error and left `isLoading` stuck. (#21)
- `@HiltViewModel` didn't re-render views. (#27)
- `AuthView` could report a stale success after a failed submit. (#29)
- Session expiry didn't clear cached view models; logout left the refresh token. (#14)
- `KeychainTokenStorage` saved non-atomically and read a locked device as "logged out". (#13)
- The Combine `dataTaskPublisher(for:)` ran eagerly and ignored cancellation. (#38)
- Data races in the generic services, the DI container's configuration and test mocks. (#24)

### Deprecated
- `AuthService`, `AuthEndpoint`, the auth request and response models and `UserProfile`
  storage, which model one app's domain; they will be removed in a future major release (#6, #50).
- `RefreshTokenInterceptor.init(...maxRetryAttempts:...)`; the argument never had an effect. (#11)

### Documentation
- The README is rewritten for 2.0: a quick start, endpoints, authentication, logging and privacy,
  retries, errors, uploads, SwiftUI and DI, testing, and an upgrade guide. Every non-SwiftUI
  example was compiled against the library.
- The example app reads its TMDB token from the environment, and its README explains the setup.

### Infrastructure
- CI runs on every push on macOS runners:
  - SwiftPM build and tests;
  - Thread Sanitizer;
  - app-hosted iOS Simulator tests;
  - iOS, tvOS, watchOS and visionOS builds;
  - the example app;
  - strict SwiftLint;
  - actionlint.

## [1.0.4] and earlier

See the [tags](https://github.com/devzahirul/AsyncSwiftyNetworking/tags) for earlier releases.

[Unreleased]: https://github.com/devzahirul/AsyncSwiftyNetworking/compare/2.2.0...HEAD
[2.2.0]: https://github.com/devzahirul/AsyncSwiftyNetworking/compare/2.1.0...2.2.0
[2.1.0]: https://github.com/devzahirul/AsyncSwiftyNetworking/compare/2.0.0...2.1.0
[2.0.0]: https://github.com/devzahirul/AsyncSwiftyNetworking/compare/1.0.4...2.0.0
[1.0.4]: https://github.com/devzahirul/AsyncSwiftyNetworking/releases/tag/1.0.4
