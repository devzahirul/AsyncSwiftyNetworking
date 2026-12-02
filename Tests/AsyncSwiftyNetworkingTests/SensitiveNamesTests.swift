import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Tests for the names `LoggingInterceptor` redacts (issue #60).
///
/// The names come from the experiment that chose the rules: 394 field, header and query names
/// from real APIs (OAuth 2.0 and OpenID Connect, AWS, Firebase, Auth0, Supabase, Plaid, Okta,
/// Stripe, Slack, Meta, X, Kubernetes, GitLab, LLM APIs, payments and identity data), each
/// labelled before the rules were scored against it.
@Suite("Sensitive name detection")
struct SensitiveNamesTests {

    /// Labelled sensitive: credentials, tokens, keys, sessions, payment and identity data.
    static let sensitiveNames: [String] = [
        "APIKey", "AccessToken", "AuthToken", "Authorization", "Cookie", "JOB-TOKEN", "JSESSIONID", "JWT",
        "Ocp-Apim-Subscription-Key", "PHPSESSID", "PRIVATE-TOKEN", "Proxy-Authorization", "SecretAccessKey", "SessionToken",
        "Set-Cookie", "X-API-Key", "X-Algolia-API-Key", "X-Amz-Credential", "X-Amz-Security-Token", "X-Amz-Signature",
        "X-CSRF-Token", "X-Goog-Api-Key", "X-Shopify-Access-Token", "X-Slack-Signature", "X-XSRF-TOKEN", "_authToken", "_csrf",
        "accessToken", "access_token", "account_number", "actor_token", "apiKey", "api_key", "api_secret", "apikey",
        "apns_token", "app_password", "app_secret", "app_token", "appsecret_proof", "assertion", "auth", "authToken",
        "auth_token", "authorization", "authorizationCode", "authorization_code", "aws_secret_access_key",
        "bank_account_number", "basic_auth", "bearer", "bearer_token", "binding_code", "birthDate", "birthdate",
        "bot_access_token", "cardCvc", "cardNumber", "card_no", "card_number", "client-key-data", "clientSecret",
        "client_assertion", "client_email", "client_secret", "code_verifier", "connect.sid", "cookie", "cookies", "credential",
        "credentials", "creditCardNumber", "csrf_token", "csrftoken", "current_password", "cvc", "cvv", "dateOfBirth",
        "date_of_birth", "deviceToken", "device_code", "dob", "driverLicenseNumber", "driver_license_no", "email",
        "emailAddress", "email_address", "encryption_key", "ephemeral_key", "fb_exchange_token", "fcm_token",
        "health_insurance_id", "iban", "idToken", "id_token", "identityToken", "identitytoken", "jwt", "license_key",
        "link_token", "master_key", "medical_record_number", "mfa_code", "mfa_token", "mobile_number", "nationalIdNumber",
        "national_id", "national_insurance_number", "newPassword", "new_password", "nhs_number", "oauth_signature",
        "oauth_token", "oauth_token_secret", "oauth_verifier", "oldPassword", "oobCode", "oob_code", "otp", "otp_code",
        "page_access_token", "pan", "passCode", "passcode", "passphrase", "passportNo", "passport_number", "passwd", "password",
        "passwordConfirmation", "passwordHash", "password_confirmation", "phone", "phoneNumber", "phone_number", "pin",
        "pinNumber", "pin_code", "privateKey", "private_key", "provider_refresh_token", "provider_token", "public_token",
        "push_token", "pwd", "recovery_code", "refreshToken", "refresh_token", "registrytoken", "routing_number",
        "runner_token", "secret", "secretKey", "secret_key", "security_answer", "security_code", "session", "sessionId",
        "sessionInfo", "sessionToken", "session_id", "session_key", "session_token", "sig", "signature", "signing_key",
        "signing_secret", "socialSecurityNumber", "social_security_number", "ssn", "stateToken", "subject_token", "tax_id",
        "taxpayerId", "token", "token_hash", "totp", "user_session", "verification_code", "verification_token",
        "x-amz-signature", "x-api-key", "x-functions-key"
    ]

    /// Labelled harmless, including names that share words with sensitive ones.
    static let harmlessNames: [String] = [
        "Accept-Language", "AccountSid", "Cache-Control", "Content-Type", "ETag", "Expiration", "Idempotency-Key",
        "If-None-Match", "MessageSid", "User-Agent", "X-Algolia-Application-Id", "X-Amz-Date", "X-Amz-SignedHeaders",
        "X-Correlation-ID", "X-Forwarded-For", "X-RateLimit-Remaining", "X-Request-Id", "X-Slack-Request-Timestamp",
        "acr_values", "act", "amount", "amount_due", "audience", "auth_method", "auth_provider", "auth_provider_x509_cert_url",
        "authenticated", "authenticator_type", "author", "authorName", "author_id", "author_name", "authority",
        "authorization_endpoint", "authorized", "authors", "authorship", "avatar_url", "backdrop_path", "billing_address",
        "cache_read_input_tokens", "card_holder_name", "certificate-authority-data", "channel", "client-certificate-data",
        "client_assertion_type", "client_id", "client_info", "client_user_id", "code", "code_challenge",
        "code_challenge_method", "commit_sha", "completion_tokens", "connection", "cookie_consent", "cookie_domain",
        "cookie_max_age", "country_code", "created_at", "currency", "currency_code", "data_access_expiration_time",
        "description", "domain_hint", "dsn", "email_count", "email_verified", "emergency_contact_name", "error_code",
        "exp_month", "expiresIn", "expires_at", "expires_in", "expiry_date", "ext_expires_in", "factorType", "fingerprint",
        "first_name", "grant_type", "graph_domain", "id", "image_url", "imdb_id", "input_tokens", "interval", "invite_code",
        "invoice_number", "is_authenticated", "issued_token_type", "item_id", "key", "key_id", "keyboard_layout", "keyword",
        "keywords", "kid", "language_code", "last4", "localId", "locale", "login_hint", "logprobs", "max_completion_tokens",
        "max_tokens", "monkey", "name", "nonce", "not-before-policy", "oauth_nonce", "oauth_provider", "oauth_signature_method",
        "oauth_timestamp", "oauth_version", "order_number", "original_language", "output_tokens", "overview", "page",
        "passport_expiry", "passwordPolicy", "password_changed_at", "password_min_length", "password_reset_required",
        "passwordless", "payment_method", "per_page", "phone_type", "pinned", "pinterest_url", "pipeline_id", "platform",
        "popularity", "poster_path", "price", "primary_key", "private_key_id", "promo_code", "prompt", "prompt_tokens",
        "providerId", "publicKey", "public_key", "publishable_key", "quantity", "realUserStatus", "redirect_uri",
        "refresh_expires_in", "refresh_token_expires_in", "release_date", "requestType", "request_id", "requested_token_type",
        "response_mode", "revocation_endpoint", "scope", "se", "secret_name", "secretariat", "secretary", "secretary_name",
        "serveraddress", "session_count", "session_duration", "session_state", "session_timeout", "sessions",
        "signature_version", "sort_code", "sort_key", "sp", "spinner", "state", "status", "status_code", "subject_token_type",
        "sv", "swift_code", "team_id", "timezone", "title", "tokenExpiresAt", "token_count", "token_endpoint", "token_expiry",
        "token_type", "token_type_hint", "token_uri", "tokenizer", "tokens_used", "total", "total_pages", "total_results",
        "total_tokens", "ui_locales", "user_code", "user_id", "verification_uri", "version", "vote_average", "writeKey",
        "x-amz-content-sha256", "x-goog-user-project", "zipCode", "zip_code"
    ]

    @Test("Sensitive names are recognised however they're spelled", arguments: sensitiveNames)
    func sensitiveName(_ name: String) {
        #expect(SensitiveNames.isSensitive(name))
    }

    @Test("Harmless names stay visible", arguments: harmlessNames)
    func harmlessName(_ name: String) {
        #expect(!SensitiveNames.isSensitive(name))
    }

    @Test("Known disagreements with the labels stay deliberate")
    func knownDisagreements() {
        // Identifiers of credentials, not credentials: an AWS access key ID and an OAuth 1.0a
        // consumer key are sent in clear by their own protocols.
        #expect(!SensitiveNames.isSensitive("AccessKeyId"))
        #expect(!SensitiveNames.isSensitive("oauth_consumer_key"))
        // Its value is a JWT, which LoggingInterceptor removes by shape whatever the name.
        #expect(!SensitiveNames.isSensitive("id_token_hint"))
        // Harmless values hidden because of the word they share; hiding them costs only detail.
        #expect(SensitiveNames.isSensitive("returnSecureToken"))
        #expect(SensitiveNames.isSensitive("email_hash"))
        #expect(SensitiveNames.isSensitive("phone_country_code"))
    }

    struct Split: Sendable, CustomTestStringConvertible {
        let name: String
        let words: [String]
        var testDescription: String { name }
    }

    static let splits: [Split] = [
        Split(name: "access_token", words: ["access", "token"]),
        Split(name: "accessToken", words: ["access", "token"]),
        Split(name: "X-API-Key", words: ["x", "api", "key"]),
        Split(name: "APIKey", words: ["api", "key"]),
        Split(name: "ip4Address", words: ["ip4", "address"]),
        Split(name: "PHPSESSID", words: ["phpsessid"]),
        Split(name: "connect.sid", words: ["connect", "sid"]),
        Split(name: "_authToken", words: ["auth", "token"]),
        Split(name: "", words: [])
    ]

    @Test("Names are split into words", arguments: splits)
    func wordSplitting(_ split: Split) {
        #expect(SensitiveNames.words(in: split.name) == split.words)
    }
}
