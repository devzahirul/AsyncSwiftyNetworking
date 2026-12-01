import Foundation

/// Recognises header, query and body field names that hold credentials or personal data,
/// however they're spelled: `access_token`, `accessToken`, `X-Access-Token`, `apiKey`,
/// `client-key-data`, `PHPSESSID`…
///
/// A name is split into words (`snake_case`, `kebab-case`, dotted and `camelCase`), and the
/// rules look at what the name *holds*, which is usually its last word: `refresh_token` holds a
/// token, but `token_type`, `max_tokens` and `refresh_token_expires_in` only describe one.
///
/// The rules were chosen by measurement (issue #60). On field names from real APIs they hadn't
/// been tuned on (OAuth, OpenID Connect, AWS, Firebase, Auth0, Stripe, Slack, Kubernetes, LLM
/// APIs…), they caught about four in five sensitive names while hiding about one in twenty
/// harmless ones. Substring matching caught about half and hid about a quarter, including every
/// LLM token count and every `author` field. No name rules are complete, so `LoggingInterceptor`
/// also removes JWTs by their shape, wherever they appear.
enum SensitiveNames {

    /// Whether a field, header or query parameter called `name` is likely to hold a secret or
    /// personal data.
    static func isSensitive(_ name: String) -> Bool {
        let words = words(in: name)
        guard let last = words.last else { return false }
        if exactNames.contains(words.joined()) {
            return true
        }
        // `password`, `client_secret`, `email`… except names that only describe the value:
        // `password_changed_at`, `email_verified`, `secret_name`.
        if !describingWords.contains(last), words.contains(where: holdsSecret) {
            return true
        }
        // `refresh_token`, `basic_auth`, `user_session`, `x-slack-signature`, `csrftoken`.
        if holdingLastWords.contains(last) || holdingSuffixes.contains(where: last.hasSuffix) {
            return true
        }
        // Identity and account numbers: `passport_number`, `card_no`, `national_id`.
        if identifierWords.contains(last), words.dropLast().contains(where: identifiedKinds.contains) {
            return true
        }
        return containsSensitivePair(words)
    }

    /// Splits a name into lowercase words: `X-APIKey_value` -> `x`, `api`, `key`, `value`.
    static func words(in name: String) -> [String] {
        var words: [String] = []
        var current = ""
        let characters = Array(name)
        for (index, character) in characters.enumerated() {
            guard character.isLetter || character.isNumber else {
                if !current.isEmpty { words.append(current) }
                current = ""
                continue
            }
            if let previous = current.last {
                let next = index + 1 < characters.count ? characters[index + 1] : nil
                // camelCase and digits before capitals: `accessToken`, `ip4Address`.
                let startsWord = (previous.isLowercase || previous.isNumber) && character.isUppercase
                // The last capital of an acronym starts a word: `APIKey` -> `API`, `Key`.
                let endsAcronym = previous.isUppercase && character.isUppercase && next?.isLowercase == true
                if startsWord || endsAcronym {
                    words.append(current)
                    current = ""
                }
            }
            current.append(character)
        }
        if !current.isEmpty { words.append(current) }
        return words.map { $0.lowercased() }
    }

    // MARK: - Rules

    private static func holdsSecret(_ word: String) -> Bool {
        (word.contains("password") && word != "passwordless")
            || word.contains("passwd")
            || word.hasSuffix("secret")
            || sensitiveWords.contains(word)
            || keyKinds.contains { word == $0 + "key" }
    }

    private static func containsSensitivePair(_ words: [String]) -> Bool {
        for index in words.indices.dropLast() {
            let first = words[index]
            let second = words[index + 1]
            if sensitivePairs.contains(first + " " + second) {
                return true
            }
            // One-time and authorization codes, not `status_code` or `country_code`.
            if second == "code", codeKinds.contains(first) {
                return true
            }
            // A key, not a key's identifier: `private_key` and `client-key-data`, not `private_key_id`.
            if second == "key", keyKinds.contains(first) {
                let next = index + 2 < words.count ? words[index + 2] : nil
                if next.map(keyPayloadWords.contains) ?? true {
                    return true
                }
            }
        }
        return false
    }

    /// Words that make a name sensitive wherever they appear.
    private static let sensitiveWords: Set<String> = [
        "passcode", "passphrase", "pwd", "credential", "credentials", "cookie", "cookies", "jwt",
        "bearer", "authorization", "csrf", "xsrf", "otp", "totp", "cvv", "cvc", "iban", "pin",
        "ssn", "dob", "birthdate", "birthday", "email", "phone"
    ]

    /// Last words that describe a value instead of holding it.
    private static let describingWords: Set<String> = [
        "required", "enabled", "disabled", "verified", "confirmed", "consent", "changed", "updated",
        "created", "at", "length", "policy", "strength", "type", "count", "expired", "expires",
        "expiry", "endpoint", "url", "uri", "domain", "path", "name", "age"
    ]

    /// Last words that hold a credential.
    private static let holdingLastWords: Set<String> = ["token", "auth", "session", "signature", "assertion", "verifier"]
    private static let holdingSuffixes = ["token", "sessid", "sessionid"]

    /// Names that are sensitive only on their own: `sig` (signed URLs) and `pan` (card number).
    private static let exactNames: Set<String> = ["sig", "pan"]

    private static let codeKinds: Set<String> = [
        "pin", "pass", "otp", "mfa", "verification", "security", "authorization", "auth", "oob",
        "recovery", "backup", "binding", "reset", "confirmation", "device", "sms", "access"
    ]

    private static let keyKinds: Set<String> = [
        "api", "private", "secret", "signing", "encryption", "access", "master", "license",
        "subscription", "functions", "ephemeral", "client"
    ]
    private static let keyPayloadWords: Set<String> = ["data", "value", "pem", "material"]

    private static let identifierWords: Set<String> = ["number", "no", "num", "id"]
    private static let identifiedKinds: Set<String> = [
        "passport", "license", "licence", "national", "insurance", "social", "tax", "taxpayer",
        "card", "account", "routing", "pin", "medical", "record", "nhs", "health", "patient",
        "driver", "mobile", "cell"
    ]

    private static let sensitivePairs: Set<String> = [
        "session id", "session key", "session info", "of birth", "birth date", "token hash",
        "security answer", "connect sid"
    ]
}
