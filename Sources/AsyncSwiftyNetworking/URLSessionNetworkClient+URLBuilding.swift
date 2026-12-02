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

    /// Percent-encodes the characters of `text` that `allowed` doesn't contain, keeping escapes
    /// that are already there: a space becomes "%20", but "%20" stays "%20" instead of becoming
    /// "%2520", and a "%" that doesn't start an escape becomes "%25".
    ///
    /// The result only contains allowed characters and valid escapes, so it's always safe to
    /// assign to `URLComponents.percentEncodedPath` / `percentEncodedQuery`, which raise an
    /// exception for anything else.
    static func encodingKeepingEscapes<Text: StringProtocol>(_ text: Text, allowed: CharacterSet) -> String {
        let scalars = Array(text.unicodeScalars)
        var encoded = ""
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "%", index + 2 < scalars.count,
               scalars[index + 1].properties.isASCIIHexDigit, scalars[index + 2].properties.isASCIIHexDigit {
                encoded.unicodeScalars.append(contentsOf: scalars[index...index + 2])
                index += 3
                continue
            }
            if scalar != "%", allowed.contains(scalar) {
                encoded.unicodeScalars.append(scalar)
            } else {
                for byte in String(scalar).utf8 {
                    encoded += "%" + (byte < 16 ? "0" : "") + String(byte, radix: 16, uppercase: true)
                }
            }
            index += 1
        }
        return encoded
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
