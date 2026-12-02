import Foundation

/// Turns requests and responses into log text with credentials and personal data removed.
///
/// A value is replaced with `REDACTED` when its name is listed explicitly, or when
/// `SensitiveNames` recognises it. Independently of names, anything shaped like a JWT is removed
/// from all text, and URL path segments that contain an `@` (email addresses) are hidden.
struct LogRedactor: Sendable {

    static let placeholder = "REDACTED"

    /// Bodies larger than this are summarised instead of parsed and logged.
    static let maxParsedBodyBytes = 256 * 1024

    /// Names that are always redacted, normalised with `normalized(_:)`.
    let redactedHeaders: Set<String>
    let redactedQueryItems: Set<String>
    let redactedBodyKeys: Set<String>
    /// Whether `SensitiveNames` rules apply in addition to the explicit names.
    let detectsSensitiveNames: Bool
    /// The longest body text logged, in characters.
    let maxBodyLength: Int

    /// Lowercased, without `_` and `-`, so `access_token`, `accessToken` and `Access-Token` match.
    static func normalized(_ name: String) -> String {
        name.lowercased().filter { $0 != "_" && $0 != "-" }
    }

    private func isSensitive(_ name: String, listedIn names: Set<String>) -> Bool {
        names.contains(Self.normalized(name)) || (detectsSensitiveNames && SensitiveNames.isSensitive(name))
    }

    /// OAuth sends its one-time authorization code as `code`, next to `grant_type` (token requests)
    /// or `state` (redirects). Elsewhere `code` is usually a status, error or country code, so it's
    /// only redacted in that company.
    private func isOAuthContext<Names: Sequence>(_ names: Names) -> Bool where Names.Element == String {
        detectsSensitiveNames && names.contains { ["granttype", "state"].contains(Self.normalized($0)) }
    }

    private static func isOAuthCode(_ name: String) -> Bool {
        normalized(name) == "code"
    }

    // MARK: - URLs

    /// The URL in two parts: the origin (scheme, host and port), which is safe to show anywhere,
    /// and the rest (path and query), which can identify a person and is logged privately.
    func urlParts(of url: URL?) -> (origin: String, rest: String) {
        guard let url else { return ("<no url>", "") }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = components.host else {
            return ("", Self.removingTokens(from: url.absoluteString))
        }

        var origin = components.scheme.map { "\($0)://" } ?? ""
        if components.user != nil || components.password != nil {
            origin += "\(Self.placeholder)@"
        }
        origin += host
        if let port = components.port {
            origin += ":\(port)"
        }

        // Email addresses in the path, such as /users/jane@example.com/settings.
        components.percentEncodedPath = components.percentEncodedPath
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { segment in
                (segment.removingPercentEncoding ?? String(segment)).contains("@") ? Self.placeholder : String(segment)
            }
            .joined(separator: "/")
        if let items = components.queryItems {
            let oauth = isOAuthContext(items.map(\.name))
            let redacts = { (name: String) in
                isSensitive(name, listedIn: redactedQueryItems) || (oauth && Self.isOAuthCode(name))
            }
            if items.contains(where: { redacts($0.name) }) {
                components.queryItems = items.map { item in
                    redacts(item.name) ? URLQueryItem(name: item.name, value: Self.placeholder) : item
                }
            }
        }

        var rest = components.percentEncodedPath
        if let query = components.percentEncodedQuery {
            rest += "?\(query)"
        }
        return (origin, Self.removingTokens(from: rest))
    }

    // MARK: - Headers

    /// Header names the client uses internally; they're removed before sending, so never shown.
    private static let internalHeaders = Set(URLSessionNetworkClient.internalHeaderNames.map(normalized))

    /// Whether `headers` has anything to log once internal headers are left out.
    func hasLoggableHeaders(_ headers: [String: String]) -> Bool {
        headers.keys.contains { !Self.internalHeaders.contains(Self.normalized($0)) }
    }

    /// `Name: value` pairs sorted by name, with sensitive values redacted.
    func headerText(_ headers: [String: String]) -> String {
        let text = headers
            .filter { !Self.internalHeaders.contains(Self.normalized($0.key)) }
            .sorted { $0.key.lowercased() < $1.key.lowercased() }
            .map { name, value in
                "\(name): \(isSensitiveHeader(name) ? Self.placeholder : value)"
            }
            .joined(separator: ", ")
        return Self.removingTokens(from: text)
    }

    /// Header words that make a `…-Key` header harmless: `Idempotency-Key`, `Sec-WebSocket-Key`
    /// (split into `web`, `socket`).
    private static let harmlessKeyHeaderWords: Set<String> = ["idempotency", "socket", "cache"]

    private func isSensitiveHeader(_ name: String) -> Bool {
        if isSensitive(name, listedIn: redactedHeaders) {
            return true
        }
        // In headers, unlike bodies (`sort_key`), a name ending in "key" is almost always a
        // credential: `X-Stripe-Key`, `X-Functions-Key`, `Ocp-Apim-Subscription-Key`.
        let words = SensitiveNames.words(in: name)
        return detectsSensitiveNames && words.last == "key" && !words.contains(where: Self.harmlessKeyHeaderWords.contains)
    }

    // MARK: - Bodies

    /// The body as text with sensitive fields redacted, or `nil` for an empty body.
    func bodyText(_ data: Data, contentType: String?) -> String? {
        guard !data.isEmpty else { return nil }
        let type = contentType?.lowercased() ?? ""

        if type.contains("multipart/") {
            return "(\(data.count) bytes of multipart form data, not logged)"
        }
        guard data.count <= Self.maxParsedBodyBytes else {
            return "(\(data.count) bytes, too large to log)"
        }

        // Bodies repeat the same field names (a list of 200 items has 200 `id`s), so each name
        // is checked once per body.
        var decisions: [String: Bool] = [:]
        let text: String
        if let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            let redacted = redactJSON(object, decisions: &decisions)
            if JSONSerialization.isValidJSONObject(redacted),
               let pretty = try? JSONSerialization.data(withJSONObject: redacted, options: [.prettyPrinted, .sortedKeys]),
               let string = String(data: pretty, encoding: .utf8) {
                text = string
            } else {
                text = String(describing: redacted)
            }
        } else if let string = String(data: data, encoding: .utf8) {
            text = type.contains("application/x-www-form-urlencoded") || Self.looksFormEncoded(string)
                ? redactFormBody(string, decisions: &decisions)
                : string
        } else {
            return "(\(data.count) bytes of binary data, not logged)"
        }

        // Remove tokens before truncating, so a token cut in half can't slip through.
        let safe = Self.removingTokens(from: text)
        guard safe.count > maxBodyLength else { return safe }
        return String(safe.prefix(maxBodyLength)) + "… (truncated)"
    }

    private func isSensitiveBodyKey(_ key: String, decisions: inout [String: Bool]) -> Bool {
        if let decision = decisions[key] {
            return decision
        }
        let decision = isSensitive(key, listedIn: redactedBodyKeys)
        decisions[key] = decision
        return decision
    }

    private func redactJSON(_ value: Any, decisions: inout [String: Bool]) -> Any {
        if let dictionary = value as? [String: Any] {
            let oauth = isOAuthContext(dictionary.keys)
            var result: [String: Any] = [:]
            for (key, nested) in dictionary {
                let redacts = (oauth && Self.isOAuthCode(key)) || isSensitiveBodyKey(key, decisions: &decisions)
                result[key] = redacts ? Self.placeholder : redactJSON(nested, decisions: &decisions)
            }
            return result
        }
        if let array = value as? [Any] {
            return array.map { redactJSON($0, decisions: &decisions) }
        }
        return value
    }

    private static func looksFormEncoded(_ string: String) -> Bool {
        !string.isEmpty
            && !string.contains(" ")
            && !string.contains("\n")
            && string.split(separator: "&").allSatisfy { $0.contains("=") }
    }

    private func redactFormBody(_ body: String, decisions: inout [String: Bool]) -> String {
        let fields = body.split(separator: "&", omittingEmptySubsequences: false)
        let oauth = isOAuthContext(fields.map { String($0.split(separator: "=", maxSplits: 1).first ?? "") })
        var pairs: [String] = []
        for pair in fields {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = parts.count == 2 ? (String(parts[0]).removingPercentEncoding ?? String(parts[0])) : nil
            if let name, (oauth && Self.isOAuthCode(name)) || isSensitiveBodyKey(name, decisions: &decisions) {
                pairs.append("\(parts[0])=\(Self.placeholder)")
            } else {
                pairs.append(String(pair))
            }
        }
        return pairs.joined(separator: "&")
    }

    // MARK: - Tokens

    /// A JWT: three base64url parts, the first of which starts with `{"` encoded (`eyJ`).
    /// The signature may be empty (`alg: none`).
    private static let jwtPattern = try? NSRegularExpression(
        pattern: #"eyJ[A-Za-z0-9_-]{2,}\.[A-Za-z0-9_-]{2,}\.[A-Za-z0-9_-]*"#
    )

    /// `text` with every JWT replaced, whatever field, header or parameter it was in.
    static func removingTokens(from text: String) -> String {
        guard let jwtPattern, text.contains("eyJ") else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return jwtPattern.stringByReplacingMatches(in: text, range: range, withTemplate: placeholder)
    }
}
