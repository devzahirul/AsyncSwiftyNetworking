<p align="center">
  <a href="https://github.com/devzahirul/AsyncSwiftyNetworking/actions/workflows/ci.yml"><img src="https://github.com/devzahirul/AsyncSwiftyNetworking/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/devzahirul/AsyncSwiftyNetworking/releases"><img src="https://img.shields.io/github/v/release/devzahirul/AsyncSwiftyNetworking?sort=semver" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/Swift-5.9+-orange.svg" alt="Swift 5.9+">
  <img src="https://img.shields.io/badge/Platforms-iOS%2015%20|%20macOS%2012%20|%20tvOS%2015%20|%20watchOS%208%20|%20visionOS%201-blue.svg" alt="Platforms">
  <img src="https://img.shields.io/badge/License-MIT-lightgrey.svg" alt="MIT License">
  <a href="https://scorecard.dev/viewer/?uri=github.com/devzahirul/AsyncSwiftyNetworking"><img src="https://api.scorecard.dev/projects/github.com/devzahirul/AsyncSwiftyNetworking/badge" alt="OpenSSF Scorecard"></a>
</p>

# AsyncSwiftyNetworking

An async/await networking library for Apple platforms. It handles token refresh, safe retries and log redaction for you, and includes optional SwiftUI building blocks and lightweight dependency injection.

```swift
let client = URLSessionNetworkClient(baseURL: URL(string: "https://api.example.com")!)
let users: [User] = try await client.send(.get("/users"))
```

[Watch the demo](https://youtube.com/shorts/VkT4XkWIoAs?si=_gnR1KXTNG1qT1Lk) · [Changelog](CHANGELOG.md) · [Upgrading from 1.x](#upgrading-from-1x)

## Contents

- [Features](#features)
- [Installation](#installation)
- [Example app](#example-app)
- [Quick start](#quick-start)
- [Endpoints and requests](#endpoints-and-requests)
- [Authentication](#authentication)
- [Logging and privacy](#logging-and-privacy)
- [Retries and timeouts](#retries-and-timeouts)
- [Errors](#errors)
- [Uploads, pagination and raw responses](#uploads-pagination-and-raw-responses)
- [SwiftUI and dependency injection](#swiftui-and-dependency-injection)
- [Testing your code](#testing-your-code)
- [Upgrading from 1.x](#upgrading-from-1x)
- [Contributing and releases](#contributing-and-releases)

## Features

- **async/await from end to end.** Cancellation is propagated: cancelling a task cancels the request and surfaces as `CancellationError`.
- **Decode any `Decodable`.** Plain models, arrays and scalars, with snake_case keys converted for you.
- **Token refresh that holds up under load.**
  - concurrent 401s share a single refresh;
  - rotated refresh tokens are saved;
  - a 401 from the refresh call itself never hangs.
- **Secure by default:**
  - the token is only sent over HTTPS, and optionally only to your API's hosts;
  - logs redact credentials;
  - the library's internal headers never reach the server.
- **Safe retries.** Only idempotent requests are retried, with jittered exponential backoff, a delay cap and `Retry-After` support.
- **Interceptors** for headers, auth, logging and anything else, with access to the request that produced each response.
- **Optional SwiftUI layer:** generic view models, `NetworkDataView`, `@HiltViewModel`, `AuthState` and a small DI container.
- **Tested on every push:** macOS with Thread Sanitizer, the iOS Simulator, and builds for tvOS, watchOS and visionOS.

## Installation

Add the package with Swift Package Manager:

```swift
dependencies: [
    .package(url: "https://github.com/devzahirul/AsyncSwiftyNetworking.git", from: "2.1.0")
]
```

Then add `"AsyncSwiftyNetworking"` to your target's dependencies. In Xcode, choose **File › Add Package Dependencies…** and paste the URL.

**Requirements:** Swift 5.9+, iOS 15, macOS 12, tvOS 15, watchOS 8 or visionOS 1. Tested on Xcode 16.0, 26.6 and 27.2.

## Example app

[`Examples/SwiftUIExample`](Examples/SwiftUIExample) is a small movie browser built with this package. It runs as it is, with no account or token: demo data answers the requests, and everything else goes through the real client.

| Paged list | Search | Detail | No connection |
|---|---|---|---|
| <img src="docs/images/example-movies.png" width="200" alt="A grid of movies with posters, years and ratings"> | <img src="docs/images/example-search.png" width="200" alt="Two search results for the word harbor"> | <img src="docs/images/example-detail.png" width="200" alt="A movie's poster, rating, length, genres and overview"> | <img src="docs/images/example-offline.png" width="200" alt="An error message with a Try Again button"> |

## Quick start

```swift
import AsyncSwiftyNetworking

struct User: Decodable {
    let id: Int
    let fullName: String   // decoded from "full_name"
}

let client = URLSessionNetworkClient(baseURL: URL(string: "https://api.example.com/v1")!)

let me: User = try await client.send(.get("/me"))
let team = try await client.send(.get("/teams/42/members"), as: [User].self)
try await client.send(.delete("/sessions/current"))           // no body needed: succeeds on 204 No Content
let (pdf, response) = try await client.data(.get("/invoices/7.pdf"))   // raw bytes
```

`send` decodes any `Decodable`; `Data` means the raw body. Without a result type it checks the status and ignores the body, and `data(_:)` returns the bytes with the `HTTPURLResponse`. All of them run through the same interceptors, retries and status checks, and each has a `baseUrl:` variant. The older `request(_:)` API still works for models that conform to `HTTPResponseDecodable`.

## Endpoints and requests

### RequestBuilder

For one-off requests, build them inline:

```swift
let results: SearchResults = try await client.send(
    .get("/search")
        .query("q", "swift concurrency")
        .header("Accept-Language", "en")
)

let created: Order = try await client.send(
    .post("/orders")
        .header("Idempotency-Key", UUID().uuidString)   // lets the client retry it safely
        .body(NewOrder(items: cart.items))
)
```

- **Builder methods:** `header`, `headers`, `query`, `queryItems`, `body`, `timeout`, `encoder`, `authorize`, `formURLEncoded`, `ifNoneMatch`, `acceptLanguage`, `logLevel`, `noLogging` and `noAuthentication`.
- **Encoding failures:** a body that can't be encoded fails the request instead of sending it empty.

### Endpoint enums

For an API you call often, describe it once:

```swift
enum AccountEndpoint: Endpoint {
    case login(Credentials)
    case profile
    case updateProfile(ProfileUpdate)

    var path: String {
        switch self {
        case .login: "/auth/login"
        case .profile, .updateProfile: "/me"
        }
    }

    var method: HTTPMethod {
        switch self {
        case .login: .post
        case .profile: .get
        case .updateProfile: .patch
        }
    }

    var body: Data? {
        switch self {
        case .login(let credentials): try? JSONEncoder().encode(credentials)
        case .updateProfile(let update): try? JSONEncoder().encode(update)
        case .profile: nil
        }
    }

    // Login sends credentials, not the access token, and must never be logged.
    var requiresAuthentication: Bool { if case .login = self { false } else { true } }
    var loggingEnabled: Bool { if case .login = self { false } else { true } }
}
```

All properties except `path` and `method` have defaults:

| Property | Default |
|---|---|
| `headers` | JSON `Content-Type` and `Accept` |
| `queryItems` | `nil` |
| `body` | `nil` |
| `timeoutInterval` | `nil` (use the client's) |
| `loggingEnabled` | `true` |
| `logLevel` | `.verbose` |
| `requiresAuthentication` | `true` |

### URL building

- **Paths** are joined to the base URL with exactly one slash.
- **A query in the path**, such as `"/search?q=swift"`, becomes query items.
- **Escapes are kept.** A path can already be percent-encoded: `"/files/a%20b.txt"` is sent as is, and `%3F` puts a literal `?` inside a path segment. Characters that aren't allowed in a URL, such as spaces, are encoded.
- **The base URL's own query** (for example `?api_key=…`) is kept.
- **A `+` in a query value** is encoded, so `C++` and `+8801…` arrive intact.

## Authentication

### Bearer tokens

```swift
let storage = KeychainTokenStorage()   // or UserDefaultsTokenStorage, or your own TokenStorage

let client = URLSessionNetworkClient(
    baseURL: URL(string: "https://api.example.com")!,
    requestInterceptors: [AuthInterceptor(storage: storage, allowedHosts: ["api.example.com"])]
)
```

The token is only sent where it can't leak:
- **HTTPS only.** It's never sent over plain `http`, except to `localhost` during development.
- **Allowed hosts only.** When `allowedHosts` is set, only those hosts get it.
- **Opt-out endpoints.** Requests whose endpoint sets `requiresAuthentication = false` don't get it.
- **Requests with their own credentials.** A request that sets its own `Authorization` header, with `.authorize(_:)` or in its endpoint's `headers`, keeps it. The user's token never replaces it, and a 401 on it doesn't start a token refresh.

### Automatic token refresh

```swift
struct SessionRefresher: TokenRefreshHandler {
    let authAPI: AuthAPI

    // Return both tokens if your server rotates refresh tokens.
    func refreshTokens() async throws -> TokenPair {
        let session = try await authAPI.refresh()
        return TokenPair(accessToken: session.accessToken, refreshToken: session.refreshToken)
    }

    func refreshToken() async throws -> String { try await refreshTokens().accessToken }

    func onRefreshFailure(_ error: Error) async {
        await AuthState.shared.onSessionExpired()   // back to the login screen
    }
}

let client = URLSessionNetworkClient.withAuth(
    baseURL: "https://api.example.com",
    tokenStorage: KeychainExtendedTokenStorage(),
    refreshHandler: SessionRefresher(authAPI: authAPI)
)
```

`withAuth` sets up a `RefreshTokenInterceptor`, which attaches the token and refreshes it, and sends the token only to the base URL's host. When a request gets a 401:

1. **One refresh at a time.** The first 401 starts a refresh. Other requests that fail meanwhile wait for it, and so do requests on any other client that shares the same token storage, or uses another storage object for the same Keychain item. Cancelling a request ends its wait, but not the refresh.
2. **No repeat refreshes.** A 401 for a token that has already been replaced is retried with the new token, without refreshing again.
3. **Retry once.** The request is retried once with the new token. If that retry still gets a 401, the error is reported; there's no second refresh. A 401 from a host that isn't allowed to get the token is reported without a retry.
4. **Rejected refresh.** If the refresh token is rejected (a 401 or other 4xx from the refresh endpoint, or `RefreshTokenError.refreshTokenExpired`), `onRefreshFailure` is called once and every waiting request fails with `.unauthorized`. Later 401s fail the same way, without calling the refresh endpoint again, until new tokens are saved. If another process, such as an app extension, saved a new access token during the refresh, the session is still valid: the requests are retried with that token instead.
5. **Temporary failure.** If the refresh times out, can't connect or gets a 5xx, the user stays signed in: the waiting requests fail with that error (for example `.timeout`), the tokens are kept, and the next 401 tries again. To classify your own errors, implement `shouldEndSession(after:)` and fall back to `RefreshTokenInterceptor.isTransientRefreshFailure(_:)`.
6. **Logout.** `AuthState.logout()`, `onSessionExpired()` and `onLoginSuccess(tokens:user:)` stop a refresh that is still running, so it can't sign the user back in or overwrite a new login. If you clear or replace tokens yourself, call `RefreshTokenInterceptor.endSession(for: storage)` first.

If the refreshed tokens can't be saved (for example, while the Keychain is locked), they're kept in memory for this run of the app and saved on a later request.

### Signing in

Register the same storage your client uses as `TokenStorage` in `DI.shared`, then tell `AuthState` about the login:

```swift
let signedIn = AuthState.shared.onLoginSuccess(
    tokens: TokenPair(accessToken: session.accessToken, refreshToken: session.refreshToken),
    user: session.user
)
// `false` means the tokens couldn't be saved, so nobody is signed in.
```

With `AuthLoginViewModel` or `LoginMutationViewModel`, override `extractTokens(from:)` instead. If the tokens can't be saved, the mutation fails and `error` is set. If your server issues no refresh token, `onLoginSuccess(token:user:)` and `extractToken(from:)` are enough.

### Keychain storage

- **`KeychainTokenStorage`** stores an access token.
- **`KeychainExtendedTokenStorage`** stores an access and a refresh token in one Keychain item, so a save replaces both or neither. Use it with `withAuth`. Tokens that version 2.1 saved in two items are moved the first time they're read.

Both read the Keychain once and then keep the tokens in memory, so requests don't wait for it. Before refreshing a token, the client reads the Keychain again in case another process changed it. If an app extension can sign the user in or out, call `reload()` or `AuthState.shared.checkAuthStatus()` when the app becomes active. A `KeychainTokenStorage` with an `accessGroup` is never cached.

`KeychainTokenStorage` saves atomically by updating the item in place. If the Keychain is locked (for example during a background launch before first unlock), it returns the last known token instead of reporting the user as logged out. `lastFailureStatus` tells you why a Keychain call failed, and `accessible:` sets the accessibility class.

## Logging and privacy

```swift
#if DEBUG
let logging = LoggingInterceptor(level: .verbose)
let client = URLSessionNetworkClient(
    baseURL: apiURL,
    requestInterceptors: [auth, logging],
    responseInterceptors: [logging]
)
#endif
```

Before anything reaches OSLog, these values are replaced with `REDACTED`:

- **Sensitive names, however they're spelled.** Header, query and JSON or form field names are split into words, so `access_token`, `accessToken` and `X-Access-Token` are treated alike. Values are redacted when the name holds credentials (`password`, `refresh_token`, `client_secret`, `apiKey`, `session_id`, `Cookie`, `code_verifier`), payment or identity data (`card_number`, `cvv`, `iban`, `ssn`, `passport_number`, `date_of_birth`), or contact details (`email`, `phone`). Names that only describe such a value stay visible: `token_type`, `max_tokens`, `expires_in`, `author`, `session_count`.
- **JWTs, by their shape**, wherever they appear: in any field, header, query parameter or path.
- **Email addresses in URL paths**, and an OAuth authorization `code` next to `grant_type` or `state`.
- **Names you list** in `redactedHeaders`, `redactedQueryItems` and `redactedBodyKeys`.

Name rules can't know every API, so add your own sensitive names to those sets. To see a value the rules hide, pass `redactsSensitiveNames: false`; only the listed names are then redacted.

- **System log privacy:** each line's method, status code and host are public. The path and query are private, stored as a hash, and headers and bodies are private. Outside a debugger, the log shows `GET https://api.example.com <mask.hash: …>`.
- **No cost when nobody's watching:** headers and bodies are formatted only if their debug-level message is actually recorded, for example while Xcode or Console is attached. Otherwise logging a response costs microseconds, whatever its size.
- **What's never logged:** multipart and binary bodies.
- **Long bodies** are truncated.
- **Per request:** the interceptor's `level` is a ceiling. A request can lower it or turn logging off with `.noLogging()` / `loggingEnabled = false`, and its response follows the same setting.

## Retries and timeouts

```swift
let client = URLSessionNetworkClient(
    baseURL: apiURL,
    configuration: NetworkConfiguration(
        timeoutInterval: 20,
        retryPolicy: .exponentialBackoff(maxRetries: 3, baseDelay: 0.5)
    )
)
```

- **What's retried:** failures that can go away on their own, the same set as Alamofire's default policy:
  - transport errors such as timeouts, lost connections, failed DNS lookups and servers that can't be reached (`RetryPolicy.retryableURLErrorCodes`);
  - responses 408, 429, 500, 502, 503 and 504 (`RetryPolicy.retryableStatusCodes`). Statuses such as 501 Not Implemented won't change on a retry.
- **Which requests:** only safe ones, meaning GET, HEAD, OPTIONS, PUT, DELETE and TRACE. POST and PATCH are retried only if they carry an `Idempotency-Key` header, so an order or payment is never sent twice.
- **Delays:**
  - a 429 or a 503 waits for its `Retry-After` time, given in seconds or as an HTTP date;
  - when `Retry-After` asks for more than 60 seconds, the request isn't retried: it fails at once, and a 429 reports the delay in `.rateLimited(retryAfter:)`, so you can schedule the next attempt;
  - backoff delays get random jitter, and are capped at 60 seconds.
- **Presets:** `NetworkConfiguration.default` doesn't retry. `.mobile` retries three times with backoff, uses a 20-second timeout and follows the server's cache headers.

## Errors

Every failure is a `NetworkError`:

```swift
do {
    let me: User = try await client.send(.get("/me"))
} catch let error as NetworkError {
    switch error {
    case .unauthorized:                      showLogin()
    case .notFound:                          showEmptyState()
    case .rateLimited(let retryAfter):       scheduleRetry(after: retryAfter)
    case .serverError(let status, let message, _): report(status, message)
    case .timeout, .noConnection:            showOffline()
    default:                                 showAlert(error.userMessage)
    }
} catch is CancellationError {
    // The task was cancelled, for example because the view disappeared.
}
```

- **`userMessage`** is text you can show to users.
- **`recoveryAction`** (with `buttonTitle`) suggests what to do next.
- **`isNotModified`** is `true` for a `304` reply to a conditional request (`.ifNoneMatch(etag)`): keep the copy you have.
- **`isRetryable`** tells you whether trying again could help.

## Uploads, pagination and raw responses

```swift
// Multipart upload (field and file names are escaped)
let form = MultipartFormData()
form.addTextField(name: "caption", value: caption)
form.addFile(.init(data: jpeg, name: "photo", fileName: "photo.jpg", mimeType: "image/jpeg"))
let photo: UploadedPhoto = try await client.upload(.post("/photos"), formData: form)

// Pagination: accepts total_pages/totalPages and total/totalItems
let page: PaginatedResponse<Article> = try await client.requestPaginated(
    .get("/articles"),
    pagination: PaginationParams(page: 2, pageSize: 20)
)

// Raw bytes, or no body at all
let (pdf, _) = try await client.data(.get("/invoices/7.pdf"))
try await client.send(.delete("/drafts/7"))
```

`upload` and `request` return types that conform to `HTTPResponseDecodable`.

## SwiftUI and dependency injection

The SwiftUI layer is optional. It gives you generic view models and views, so a screen needs only a service registration.

```swift
// Models conform to HTTPResponseDecodable for the generic layer
struct Profile: Decodable, HTTPResponseDecodable {
    var statusCode: Int?
    let name: String
    let email: String
}

typealias ProfileService = GenericNetworkService<Profile>
typealias ProfileViewModel = GenericNetworkViewModel<Profile>

// Register once at launch
@main
struct MyApp: App {
    init() {
        DI.configure { container in
            let storage = KeychainExtendedTokenStorage()
            container.registerSingleton(TokenStorage.self, instance: storage)
            // A singleton, so every service shares one client and one refresh coordinator
            container.registerSingleton(URLSessionNetworkClient.self, instance: .withAuth(
                baseURL: "https://api.example.com",
                tokenStorage: storage,
                refreshHandler: SessionRefresher(authAPI: AuthAPI())
            ))
            container.register(ProfileService.self) { ProfileService(.get("/me")) }
        }
    }

    var body: some Scene { WindowGroup { ProfileView() } }
}

// Use it in a view
struct ProfileView: View {
    @HiltViewModel(ProfileViewModel.self) var vm

    var body: some View {
        NetworkDataView(vm) { profile in
            VStack {
                Text(profile.name).font(.title)
                Text(profile.email).foregroundStyle(.secondary)
            }
        }
    }
}
```

- **`NetworkDataView` / `NetworkListDataView`** show the loading, error (with retry) and content states. Pass `onAction:` to also handle "Sign In" and "Contact Support".
- **Cancellation:** when a view disappears mid-load, the request is cancelled quietly, with no error and no stuck spinner.
- **`@HiltViewModel`** re-renders the view when the view model changes. The view model is cached by type until logout.
- **`GenericMutationService` / `GenericMutationViewModel`** handle POST, PUT and DELETE. `execute(_:)` returns that call's result.
- **`AuthState.shared`** publishes login, logout and session-expiry events. Ending a session clears all tokens, including the refresh token, and the cached view models.
- **Dependency resolution:** factories can resolve their own dependencies. `resolveOrThrow(_:)` reports a missing registration or a dependency cycle as a `DIError`; `resolve(_:)` stops the app with the same message.

```swift
// Login: don't log the password, and report a wrong password instead of refreshing a token
container.register(LoginService.self) {
    LoginService(.post, "/auth/login", loggingEnabled: false, requiresAuthentication: false)
}
```

## Testing your code

`URLSessionNetworkClient` accepts any `URLSessionProtocol`, so tests can supply responses without a network:

```swift
final class StubSession: URLSessionProtocol, @unchecked Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let body = Data(#"{"id": 1, "full_name": "Test User"}"#.utf8)
        return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

let client = URLSessionNetworkClient(baseURL: URL(string: "https://api.test")!, session: StubSession())
let user: User = try await client.send(.get("/me"))
```

The factories (`withAuth`, `withDefaultInterceptors`, `mobile`, `custom`) take a `session:` too. The generic services accept any `NetworkClient` with a base URL, and the services and view models accept a `DI` container of their own, so tests running in parallel don't share `DI.shared`:

```swift
let container = DI()
container.registerSingleton(URLSessionNetworkClient.self, instance: client)
container.register(GenericNetworkService<User>.self) { GenericNetworkService(.get("/me"), container: container) }
let viewModel = GenericNetworkViewModel<User>(container: container)
```

## Upgrading from 1.x

2.0 removes nothing. Most apps upgrade by changing the version. Check these points:

| Change | What to do |
|---|---|
| `AuthService` no longer defaults to a hard-coded `http://` server. | Pass your own `baseUrl`. `AuthService` and the other app-specific auth types are deprecated; copy them into your app if you use them. |
| The token is never sent over plain `http` to a remote host. | Use HTTPS. `localhost` still works for development. |
| `withDefaultInterceptors()` no longer logs. | Pass `enableLogging: true`, ideally in debug builds only. |
| POST and PATCH are no longer retried automatically. | Add an `Idempotency-Key` header to requests that are safe to repeat. |
| `.mobile` follows cache headers and uses a 20-second timeout. | Nothing, unless you relied on it serving stale cached data. |
| A `RequestBuilder` body that fails to encode now throws instead of sending an empty body. | Nothing, unless a request was silently going out without its body. |
| `Endpoint` and `TokenRefreshHandler` have new members (`requiresAuthentication`, `refreshTokens()`). | Nothing: both have defaults. |
| `RefreshTokenInterceptor(…, maxRetryAttempts:)` is deprecated. | Remove the argument; it never had an effect. |
| New in 2.0: `init(baseURL:)` and `send(_:)`. | Optional. New code can use them instead of the per-call `baseUrl` and `HTTPResponseDecodable` models. |

See the [changelog](CHANGELOG.md) for every change.

## Contributing and releases

See [CONTRIBUTING.md](CONTRIBUTING.md) for building, testing and the release steps. In short:
- Every pull request runs CI: SwiftPM tests on macOS (also under Thread Sanitizer), the full
  suite on the iOS Simulator, builds for every platform, UI tests of the example app, SwiftLint in strict
  mode, and actionlint.
- CI requires 100% line coverage of in-scope code. Out-of-scope code is listed, each with a
  reason, in `.github/coverage/exclusions.txt`.
- A release is a semantic-version tag on `main` (no `v` prefix), or a run of **Actions → Release**.
  The release workflow runs the full CI on that commit and publishes the release with that
  version's [CHANGELOG](CHANGELOG.md) section as its notes.

## License

MIT. See [LICENSE](LICENSE).
