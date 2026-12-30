import Foundation

// MARK: - API Error Response

/// Standard error response structure from APIs
internal struct APIErrorResponse: Decodable, Sendable {
    let message: String?
    let code: String?
    let details: [String: String]?
    let errors: [String: [String]]?

    private enum CodingKeys: String, CodingKey {
        case message, code, details, errors
    }

    /// Reads each field on its own. APIs differ in the types they use (a numeric `code`, a list of
    /// `errors`), and a field that can't be read mustn't hide the server's message.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        message = try? container.decode(String.self, forKey: .message)
        code = try? container.decode(String.self, forKey: .code)
        details = try? container.decode([String: String].self, forKey: .details)
        errors = try? container.decode([String: [String]].self, forKey: .errors)
    }

    var combinedMessage: String? {
        var parts: [String] = []

        if let message, !message.isEmpty {
            parts.append(message)
        }

        if let errors, !errors.isEmpty {
            let formatted = errors.keys.sorted().compactMap { key -> String? in
                guard let messages = errors[key], !messages.isEmpty else {
                    return nil
                }
                return "\(key): \(messages.joined(separator: " "))"
            }
            parts.append(contentsOf: formatted)
        }

        if let details, !details.isEmpty {
            let formatted = details.keys.sorted().map { key in
                let value = details[key] ?? ""
                return value.isEmpty ? key : "\(key): \(value)"
            }
            parts.append(contentsOf: formatted)
        }

        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }
}
