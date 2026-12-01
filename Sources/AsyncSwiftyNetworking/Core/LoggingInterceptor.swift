import Foundation
import os.log

/// An interceptor that logs requests and responses through OSLog.
/// Thread-safe implementation suitable for concurrent use.
///
/// Sensitive values are replaced with `REDACTED` before anything is logged:
/// - header values named in `redactedHeaders` (`Authorization`, cookies, API keys, …)
/// - query parameters named in `redactedQueryItems` (`api_key`, `access_token`, …)
/// - JSON and form-encoded body fields named in `redactedBodyKeys` (`password`, `token`, …)
///
/// Name matching ignores case, `_` and `-`, so `access_token`, `accessToken` and
/// `Access-Token` are treated alike. Multipart and binary bodies are never logged.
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

    /// Headers whose values are redacted by default.
    public static let defaultRedactedHeaders: Set<String> = [
        "Authorization", "Proxy-Authorization", "Cookie", "Set-Cookie",
        "X-API-Key", "X-Auth-Token", "X-Access-Token", "X-CSRF-Token"
    ]

    /// Query parameters whose values are redacted by default.
    public static let defaultRedactedQueryItems: Set<String> = [
        "api_key", "access_token", "refresh_token", "id_token", "token",
        "password", "secret", "client_secret", "signature", "sig"
    ]

    /// JSON and form body fields whose values are redacted by default.
    public static let defaultRedactedBodyKeys: Set<String> = [
        "password", "password_confirmation", "new_password", "current_password",
        "token", "access_token", "refresh_token", "id_token",
        "otp", "pin", "secret", "client_secret", "api_key",
        "card_number", "cvv", "cvc"
    ]

    /// The text that replaces redacted values.
    public static let redactedPlaceholder = "REDACTED"

    /// Bodies larger than this are summarised instead of parsed and logged.
    static let maxParsedBodyBytes = 256 * 1024

    private let defaultLevel: LogLevel
    private let logger: Logger
    private let redactedHeaders: Set<String>
    private let redactedQueryItems: Set<String>
    private let redactedBodyKeys: Set<String>
    private let maxBodyLength: Int

    /// Creates a new logging interceptor.
    /// - Parameters:
    ///   - level: The most detailed level this interceptor logs. Requests can lower it but not raise it.
    ///   - subsystem: The subsystem for OSLog. Defaults to bundle identifier.
    ///   - category: The category for OSLog. Defaults to "Network".
    ///   - redactedHeaders: Header names whose values are replaced with `REDACTED`.
    ///   - redactedQueryItems: Query parameter names whose values are replaced with `REDACTED`.
    ///   - redactedBodyKeys: JSON / form field names whose values are replaced with `REDACTED`.
    ///   - maxBodyLength: Maximum number of characters of a body to log.
    public init(
        level: LogLevel = .verbose,
        subsystem: String = Bundle.main.bundleIdentifier ?? "AsyncSwiftyNetworking",
        category: String = "Network",
        redactedHeaders: Set<String> = LoggingInterceptor.defaultRedactedHeaders,
        redactedQueryItems: Set<String> = LoggingInterceptor.defaultRedactedQueryItems,
        redactedBodyKeys: Set<String> = LoggingInterceptor.defaultRedactedBodyKeys,
        maxBodyLength: Int = 2000
    ) {
        self.defaultLevel = level
        self.logger = Logger(subsystem: subsystem, category: category)
        self.redactedHeaders = Set(redactedHeaders.map(Self.normalized))
        self.redactedQueryItems = Set(redactedQueryItems.map(Self.normalized))
        self.redactedBodyKeys = Set(redactedBodyKeys.map(Self.normalized))
        self.maxBodyLength = max(0, maxBodyLength)
    }

    // MARK: - RequestInterceptor

    public func intercept(_ request: URLRequest) async throws -> URLRequest {
        emit(requestLogLines(for: request))
        return request
    }

    // MARK: - ResponseInterceptor

    /// Logs a response using the interceptor's own level, because the request is unknown here.
    /// `URLSessionNetworkClient` calls `intercept(_:data:for:)` instead.
    public func intercept(_ response: HTTPURLResponse, data: Data) async throws -> Data {
        emit(responseLogLines(for: response, data: data, level: defaultLevel))
        return data
    }

    /// Logs a response using the logging settings of the request that produced it.
    public func intercept(_ response: HTTPURLResponse, data: Data, for request: URLRequest) async throws -> Data {
        emit(responseLogLines(for: response, data: data, request: request))
        return data
    }

    // MARK: - Formatting (internal for testing)

    /// The lines logged for a request. Empty when the request must not be logged.
    func requestLogLines(for request: URLRequest) -> [String] {
        let config = loggingConfig(from: request)
        guard config.enabled, config.level != .none else { return [] }

        let method = request.httpMethod ?? "GET"
        var lines = ["🚀 [REQUEST] \(method) \(redactedURL(request.url))"]
        guard config.level == .verbose else { return lines }

        let headers = formattedHeaders(request.allHTTPHeaderFields ?? [:])
        if !headers.isEmpty {
            lines.append("📋 Headers: \(headers)")
        }
        if let body = request.httpBody,
           let text = formatBody(body, contentType: request.value(forHTTPHeaderField: "Content-Type")) {
            lines.append("📦 Body: \(text)")
        }
        return lines
    }

    /// The lines logged for a response, following the logging settings of its request.
    func responseLogLines(for response: HTTPURLResponse, data: Data, request: URLRequest) -> [String] {
        let config = loggingConfig(from: request)
        guard config.enabled else { return [] }
        return responseLogLines(for: response, data: data, level: config.level)
    }

    /// The lines logged for a response at the given level.
    func responseLogLines(for response: HTTPURLResponse, data: Data, level: LogLevel) -> [String] {
        guard level != .none else { return [] }

        let statusCode = response.statusCode
        var lines = ["\(icon(for: statusCode)) [RESPONSE] \(statusCode) \(redactedURL(response.url))"]
        guard level == .verbose else { return lines }

        if let text = formatBody(data, contentType: response.value(forHTTPHeaderField: "Content-Type")) {
            lines.append("📦 Data: \(text)")
        }
        return lines
    }

    // MARK: - Private Helpers

    private func emit(_ lines: [String]) {
        for (index, line) in lines.enumerated() {
            if index == 0 {
                logger.info("\(line)")
            } else {
                logger.debug("\(line)")
            }
        }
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

    private static func normalized(_ name: String) -> String {
        name.lowercased().filter { $0 != "_" && $0 != "-" }
    }

    private func redactedURL(_ url: URL?) -> String {
        guard let url else { return "<no url>" }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }
        var changed = false
        if components.password != nil {
            components.password = Self.redactedPlaceholder
            changed = true
        }
        if let items = components.queryItems, items.contains(where: { redactedQueryItems.contains(Self.normalized($0.name)) }) {
            components.queryItems = items.map { item in
                redactedQueryItems.contains(Self.normalized(item.name))
                    ? URLQueryItem(name: item.name, value: Self.redactedPlaceholder)
                    : item
            }
            changed = true
        }
        return changed ? (components.string ?? url.absoluteString) : url.absoluteString
    }

    private func formattedHeaders(_ headers: [String: String]) -> String {
        // The client's internal headers are removed before sending, so don't show them.
        let internalHeaders = Set(URLSessionNetworkClient.internalHeaderNames.map(Self.normalized))
        return headers
            .filter { !internalHeaders.contains(Self.normalized($0.key)) }
            .sorted { $0.key.lowercased() < $1.key.lowercased() }
            .map { key, value in
                let shown = redactedHeaders.contains(Self.normalized(key)) ? Self.redactedPlaceholder : value
                return "\(key): \(shown)"
            }
            .joined(separator: ", ")
    }

    private func formatBody(_ data: Data, contentType: String?) -> String? {
        guard !data.isEmpty else { return nil }
        let type = contentType?.lowercased() ?? ""

        if type.contains("multipart/") {
            return "(\(data.count) bytes of multipart form data, not logged)"
        }
        guard data.count <= Self.maxParsedBodyBytes else {
            return "(\(data.count) bytes, too large to log)"
        }

        let text: String
        if let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            let redacted = redactJSON(object)
            if JSONSerialization.isValidJSONObject(redacted),
               let pretty = try? JSONSerialization.data(withJSONObject: redacted, options: [.prettyPrinted, .sortedKeys]),
               let string = String(data: pretty, encoding: .utf8) {
                text = string
            } else {
                text = String(describing: redacted)
            }
        } else if let string = String(data: data, encoding: .utf8) {
            text = type.contains("application/x-www-form-urlencoded") || looksFormEncoded(string)
                ? redactFormBody(string)
                : string
        } else {
            return "(\(data.count) bytes of binary data, not logged)"
        }

        guard text.count > maxBodyLength else { return text }
        return String(text.prefix(maxBodyLength)) + "… (truncated)"
    }

    private func redactJSON(_ value: Any) -> Any {
        if let dictionary = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (key, nested) in dictionary {
                result[key] = redactedBodyKeys.contains(Self.normalized(key))
                    ? Self.redactedPlaceholder
                    : redactJSON(nested)
            }
            return result
        }
        if let array = value as? [Any] {
            return array.map(redactJSON)
        }
        return value
    }

    private func looksFormEncoded(_ string: String) -> Bool {
        !string.isEmpty
            && !string.contains(" ")
            && !string.contains("\n")
            && string.split(separator: "&").allSatisfy { $0.contains("=") }
    }

    private func redactFormBody(_ body: String) -> String {
        body.split(separator: "&", omittingEmptySubsequences: false).map { pair -> String in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return String(pair) }
            let name = String(parts[0]).removingPercentEncoding ?? String(parts[0])
            return redactedBodyKeys.contains(Self.normalized(name))
                ? "\(parts[0])=\(Self.redactedPlaceholder)"
                : String(pair)
        }.joined(separator: "&")
    }

    private func icon(for statusCode: Int) -> String {
        switch statusCode {
        case 200...299: return "✅"
        case 300...399: return "↪️"
        case 400...499: return "⚠️"
        case 500...599: return "❌"
        default: return "❓"
        }
    }
}
