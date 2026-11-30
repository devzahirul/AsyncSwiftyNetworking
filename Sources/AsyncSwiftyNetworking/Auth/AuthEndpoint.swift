import Foundation

@available(*, deprecated, message: "App-specific auth code; it will be removed in a future major release. Copy it into your app if you use it. See https://github.com/devzahirul/AsyncSwiftyNetworking/issues/6")
public enum AuthEndpoint: Endpoint {
    case login(request: LoginRequest)
    case signupStart(request: SignupStartRequest)
    case validateOtp(request: ValidateOtpRequest)
    case signupComplete(request: SignupCompleteRequest)

    public var path: String {
        switch self {
        case .login:
            return "/login"
        case .signupStart:
            return "/signup"
        case .validateOtp:
            return "/validate-otp"
        case .signupComplete:
            return "/signup/complete"
        }
    }

    public var method: HTTPMethod {
        switch self {
        case .login, .signupStart, .validateOtp, .signupComplete:
            return .post
        }
    }

    /// Auth requests and responses carry passwords, OTPs and tokens, so they are never logged.
    public var loggingEnabled: Bool {
        false
    }

    /// Login and signup authenticate with credentials, not the access token.
    public var requiresAuthentication: Bool {
        false
    }

    public var body: Data? {
        let encoder = URLSessionNetworkClient.defaultEncoder
        switch self {
        case .login(let request):
            return try? encoder.encode(request)
        case .signupStart(let request):
            return try? encoder.encode(request)
        case .validateOtp(let request):
            return try? encoder.encode(request)
        case .signupComplete(let request):
            return try? encoder.encode(request)
        }
    }
}
