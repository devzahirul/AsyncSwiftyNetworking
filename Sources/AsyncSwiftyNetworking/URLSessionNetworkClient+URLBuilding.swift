import Foundation

// MARK: - URL Building

extension URLSessionNetworkClient {

    /// Joins a base path and an endpoint path with exactly one slash between them.
    static func joinPaths(_ base: String, _ path: String) -> String {
        let trimmedBase = base.hasSuffix("/") ? String(base.dropLast()) : base
        let trimmedPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        if trimmedPath.isEmpty {
            return base.isEmpty ? "" : trimmedBase + "/"
        }
        return trimmedBase + "/" + trimmedPath
    }

    /// Sets `items` as the query (no "?" when empty) and percent-encodes "+".
    /// URLComponents leaves "+" as is, and most servers read it as a space, so
    /// "C++" or "+8801…" would arrive wrong.
    static func setQueryItems(_ items: [URLQueryItem], on components: inout URLComponents) {
        components.queryItems = items.isEmpty ? nil : items
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
    }
}
