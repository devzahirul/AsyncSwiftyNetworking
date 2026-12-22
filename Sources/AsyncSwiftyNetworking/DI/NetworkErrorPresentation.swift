import Foundation

// What `NetworkErrorView` shows for an error, kept out of the view so it can be tested.
extension NetworkError {

    /// The SF Symbol for this kind of error.
    var iconName: String {
        switch self {
        case .noConnection, .timeout:
            return "wifi.exclamationmark"
        case .unauthorized:
            return "lock.circle"
        case .sslError:
            return "lock.slash"
        default:
            return "exclamationmark.triangle"
        }
    }

    /// The action the error view's button offers, or `nil` for no button.
    ///
    /// A view that can only retry offers a retry instead of a "Sign In" or "Contact Support"
    /// button it can't honour, so the user can still reload, for example after signing in.
    func offeredAction(handlesEveryAction: Bool) -> RecoveryAction? {
        guard recoveryAction != .none else { return nil }
        return handlesEveryAction ? recoveryAction : .retry
    }
}
