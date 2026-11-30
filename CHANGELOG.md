# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/). Issue numbers refer to this repository.

## [Unreleased]

> **Versioning note:** one change below is source-breaking (`AuthService` requires a `baseUrl`),
> so under Semantic Versioning the next release is 2.0.0. Everything else is compatible.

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
- A release workflow: pushing a version tag on `main` runs CI and publishes the GitHub release.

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
  storage, which model one app's domain; they will be removed in 2.0. (#6)
- `RefreshTokenInterceptor.init(...maxRetryAttempts:...)`; the argument never had an effect. (#11)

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
