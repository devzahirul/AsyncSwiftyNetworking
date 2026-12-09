import Foundation
import os.log

/// An interceptor that logs requests and responses through OSLog.
/// Thread-safe implementation suitable for concurrent use.
///
/// Sensitive values are replaced with `REDACTED` before anything is logged:
/// - header values, query parameters and JSON or form-encoded body fields whose names look
///   sensitive (`Authorization`, `refresh_token`, `apiKey`, `session_id`, `password`, `card_number`,
///   `email`, …), however they're spelled; see `redactsSensitiveNames`;
/// - names listed in `redactedHeaders`, `redactedQueryItems` and `redactedBodyKeys`;
/// - anything shaped like a JWT, wherever it appears, and URL path segments with an `@`.
///
/// Multipart and binary bodies are never logged.
///
/// Each line keeps the method, status and host public, and marks everything else private, so
/// outside a debugger the system log shows `GET api.example.com <private>` and stores the path
/// only as a hash. Headers and bodies are formatted only if their debug-level message will
/// actually be recorded, so logging costs almost nothing when nobody is watching.
///
/// The interceptor's `level` is a ceiling. Each request can lower it, or turn logging off,
/// through `Endpoint.loggingEnabled` / `Endpoint.logLevel` (or `RequestBuilder.noLogging()` /
/// `.logLevel(_:)`), and the same setting applies to that request's response.
///
/// The client passes those settings in the `X-Logging-Enabled` and `X-Log-Level` request headers,
/// and removes both before the request goes over the network.
public final class LoggingInterceptor: RequestInterceptor, ResponseInterceptor, @unchecked Sendable {

    /// Header keys used for per-request logging configuration
    public static let loggingEnabledHeader = "X-Logging-Enabled"
    public static let logLevelHeader = "X-Log-Level"

    /// Headers whose values are always redacted. Most sensitive headers are also recognised by
    /// name; see `redactsSensitiveNames`.
    public static let defaultRedactedHeaders: Set<String> = [
        "Authorization", "Proxy-Authorization", "Cookie", "Set-Cookie",
        "X-API-Key", "X-Auth-Token", "X-Access-Token", "X-CSRF-Token"
    ]

    /// Query parameters whose values are always redacted.
    public static let defaultRedactedQueryItems: Set<String> = [
        "api_key", "access_token", "refresh_token", "id_token", "token",
        "password", "secret", "client_secret", "signature", "sig"
    ]

    /// JSON and form body fields whose values are always redacted.
    public static let defaultRedactedBodyKeys: Set<String> = [
        "password", "password_confirmation", "new_password", "current_password",
        "token", "access_token", "refresh_token", "id_token",
        "otp", "pin", "secret", "client_secret", "api_key",
        "card_number", "cvv", "cvc"
    ]

    /// The text that replaces redacted values.
    public static let redactedPlaceholder = LogRedactor.placeholder

    private let defaultLevel: LogLevel
    private let sink: LogSink
    let redactor: LogRedactor
    private let counterLock = NSLock()
    private var bodiesFormatted = 0

    /// Creates a new logging interceptor.
    /// - Parameters:
    ///   - level: The most detailed level this interceptor logs. Requests can lower it but not raise it.
    ///   - subsystem: The subsystem for OSLog. Defaults to bundle identifier.
    ///   - category: The category for OSLog. Defaults to "Network".
    ///   - redactedHeaders: Header names whose values are always replaced with `REDACTED`.
    ///   - redactedQueryItems: Query parameter names whose values are always replaced with `REDACTED`.
    ///   - redactedBodyKeys: JSON / form field names whose values are always replaced with `REDACTED`.
    ///   - redactsSensitiveNames: Also redact headers, parameters and fields whose names look
    ///     sensitive: credentials, tokens, keys, sessions, cookies, card and account numbers,
    ///     identity documents, email addresses and phone numbers. Turn it off only to see a value
    ///     these rules hide; to hide more, add names to the sets above instead.
    ///   - maxBodyLength: Maximum number of characters of a body to log.
    public convenience init(
        level: LogLevel = .verbose,
        subsystem: String = Bundle.main.bundleIdentifier ?? "AsyncSwiftyNetworking",
        category: String = "Network",
        redactedHeaders: Set<String> = LoggingInterceptor.defaultRedactedHeaders,
        redactedQueryItems: Set<String> = LoggingInterceptor.defaultRedactedQueryItems,
        redactedBodyKeys: Set<String> = LoggingInterceptor.defaultRedactedBodyKeys,
        redactsSensitiveNames: Bool = true,
        maxBodyLength: Int = 2000
    ) {
        self.init(
            level: level,
            sink: OSLogSink(logger: Logger(subsystem: subsystem, category: category)),
            redactor: LogRedactor(
                redactedHeaders: Set(redactedHeaders.map(LogRedactor.normalized)),
                redactedQueryItems: Set(redactedQueryItems.map(LogRedactor.normalized)),
                redactedBodyKeys: Set(redactedBodyKeys.map(LogRedactor.normalized)),
                detectsSensitiveNames: redactsSensitiveNames,
                maxBodyLength: max(0, maxBodyLength)
            )
        )
    }

    /// Creates a new logging interceptor that also redacts sensitive-looking names.
    ///
    /// Kept with its 2.0.0 signature, so code that refers to it by name still compiles (#71).
    public convenience init(
        level: LogLevel = .verbose,
        subsystem: String = Bundle.main.bundleIdentifier ?? "AsyncSwiftyNetworking",
        category: String = "Network",
        redactedHeaders: Set<String> = LoggingInterceptor.defaultRedactedHeaders,
        redactedQueryItems: Set<String> = LoggingInterceptor.defaultRedactedQueryItems,
        redactedBodyKeys: Set<String> = LoggingInterceptor.defaultRedactedBodyKeys,
        maxBodyLength: Int = 2000
    ) {
        self.init(
            level: level,
            subsystem: subsystem,
            category: category,
            redactedHeaders: redactedHeaders,
            redactedQueryItems: redactedQueryItems,
            redactedBodyKeys: redactedBodyKeys,
            redactsSensitiveNames: true,
            maxBodyLength: maxBodyLength
        )
    }

    /// Creates an interceptor that writes to `sink`. For tests.
    init(level: LogLevel, sink: LogSink, redactor: LogRedactor) {
        self.defaultLevel = level
        self.sink = sink
        self.redactor = redactor
    }

    // MARK: - RequestInterceptor

    public func intercept(_ request: URLRequest) async throws -> URLRequest {
        logRequest(request, to: sink)
        return request
    }

    // MARK: - ResponseInterceptor

    /// Logs a response using the interceptor's own level, because the request is unknown here.
    /// `URLSessionNetworkClient` calls `intercept(_:data:for:)` instead.
    public func intercept(_ response: HTTPURLResponse, data: Data) async throws -> Data {
        logResponse(response, data: data, level: defaultLevel, to: sink)
        return data
    }

    /// Logs a response using the logging settings of the request that produced it.
    public func intercept(_ response: HTTPURLResponse, data: Data, for request: URLRequest) async throws -> Data {
        let config = loggingConfig(from: request)
        if config.enabled {
            logResponse(response, data: data, level: config.level, to: sink)
        }
        return data
    }

    // MARK: - Writing Log Lines

    private func logRequest(_ request: URLRequest, to sink: LogSink) {
        let config = loggingConfig(from: request)
        guard config.enabled, config.level != .none else { return }

        let url = redactor.urlParts(of: request.url)
        sink.summary("🚀 [REQUEST] \(request.httpMethod ?? "GET") \(url.origin)", url.rest)
        guard config.level == .verbose else { return }

        let headers = request.allHTTPHeaderFields ?? [:]
        if redactor.hasLoggableHeaders(headers) {
            sink.detail("📋 Headers: \(self.redactor.headerText(headers))")
        }
        if let body = request.httpBody, !body.isEmpty {
            let contentType = request.value(forHTTPHeaderField: "Content-Type")
            sink.detail("📦 Body: \(self.formattedBody(body, contentType: contentType))")
        }
    }

    private func logResponse(_ response: HTTPURLResponse, data: Data, level: LogLevel, to sink: LogSink) {
        guard level != .none else { return }

        let statusCode = response.statusCode
        let url = redactor.urlParts(of: response.url)
        sink.summary("\(Self.icon(for: statusCode)) [RESPONSE] \(statusCode) \(url.origin)", url.rest)
        guard level == .verbose, !data.isEmpty else { return }

        let contentType = response.value(forHTTPHeaderField: "Content-Type")
        sink.detail("📦 Data: \(self.formattedBody(data, contentType: contentType))")
    }

    private func formattedBody(_ data: Data, contentType: String?) -> String {
        counterLock.lock()
        bodiesFormatted += 1
        counterLock.unlock()
        return redactor.bodyText(data, contentType: contentType) ?? ""
    }

    /// Reads the request's logging settings. The request can lower the interceptor's level, never raise it.
    private func loggingConfig(from request: URLRequest) -> (enabled: Bool, level: LogLevel) {
        if let enabledHeader = request.value(forHTTPHeaderField: Self.loggingEnabledHeader),
           enabledHeader.lowercased() == "false" {
            return (false, .none)
        }

        var requested = defaultLevel
        if let levelHeader = request.value(forHTTPHeaderField: Self.logLevelHeader) {
            switch levelHeader.lowercased() {
            case "none": requested = .none
            case "basic": requested = .basic
            case "verbose": requested = .verbose
            default: break
            }
        }
        return (true, min(requested, defaultLevel))
    }

    private static func icon(for statusCode: Int) -> String {
        switch statusCode {
        case 200...299: return "✅"
        case 300...399: return "↪️"
        case 400...499: return "⚠️"
        case 500...599: return "❌"
        default: return "❓"
        }
    }

    // MARK: - Testing

    /// How many bodies this interceptor has formatted, so tests can check that formatting is lazy.
    var formattedBodyCount: Int {
        counterLock.lock()
        defer { counterLock.unlock() }
        return bodiesFormatted
    }

    /// The lines logged for a request, every line rendered. Empty when the request must not be logged.
    func requestLogLines(for request: URLRequest) -> [String] {
        let recorder = RecordingLogSink()
        logRequest(request, to: recorder)
        return recorder.lines
    }

    /// The lines logged for a response, following the logging settings of its request.
    func responseLogLines(for response: HTTPURLResponse, data: Data, request: URLRequest) -> [String] {
        let config = loggingConfig(from: request)
        guard config.enabled else { return [] }
        return responseLogLines(for: response, data: data, level: config.level)
    }

    /// The lines logged for a response at the given level.
    func responseLogLines(for response: HTTPURLResponse, data: Data, level: LogLevel) -> [String] {
        let recorder = RecordingLogSink()
        logResponse(response, data: data, level: level, to: recorder)
        return recorder.lines
    }
}

// MARK: - Log Sinks

/// Where `LoggingInterceptor` writes. `OSLogSink` in production; `RecordingLogSink` in tests.
protocol LogSink: Sendable {
    /// A one-line summary: `visible` is safe to show anywhere, `sensitive` may identify a person.
    func summary(_ visible: String, _ sensitive: String)
    /// Headers or a body. `text` is only evaluated if the message will actually be recorded.
    func detail(_ text: @escaping @autoclosure () -> String)
}

/// Writes to the unified logging system.
///
/// Arguments of a `Logger` call are autoclosures that run only when that level is enabled, so
/// `detail` formats nothing unless debug messages are being collected (for example, while Xcode
/// or Console is attached).
struct OSLogSink: LogSink {
    let logger: Logger

    func summary(_ visible: String, _ sensitive: String) {
        logger.info("\(visible, privacy: .public)\(sensitive, privacy: .private(mask: .hash))")
    }

    func detail(_ text: @escaping @autoclosure () -> String) {
        logger.debug("\(text(), privacy: .private)")
    }
}

/// Keeps every line, fully rendered. For tests.
final class RecordingLogSink: LogSink, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    private var recordedSummaries: [(visible: String, sensitive: String)] = []
    /// When `false`, details are dropped without being evaluated, like a disabled debug level.
    let recordsDetails: Bool

    init(recordsDetails: Bool = true) {
        self.recordsDetails = recordsDetails
    }

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    /// Each summary's public and private parts.
    var summaries: [(visible: String, sensitive: String)] {
        lock.lock()
        defer { lock.unlock() }
        return recordedSummaries
    }

    func summary(_ visible: String, _ sensitive: String) {
        lock.lock()
        recordedSummaries.append((visible, sensitive))
        lock.unlock()
        append(visible + sensitive)
    }

    func detail(_ text: @escaping @autoclosure () -> String) {
        guard recordsDetails else { return }
        append(text())
    }

    private func append(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(line)
    }
}
