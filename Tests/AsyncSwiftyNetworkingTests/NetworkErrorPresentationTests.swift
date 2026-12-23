import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// What `NetworkErrorView` shows for each error.
@Suite("Error view content")
struct NetworkErrorPresentationTests {

    @Test("The icon matches the kind of error", arguments: [
        (NetworkError.noConnection, "wifi.exclamationmark"),
        (.timeout, "wifi.exclamationmark"),
        (.unauthorized, "lock.circle"),
        (.sslError, "lock.slash"),
        (.notFound, "exclamationmark.triangle")
    ])
    func icon(error: NetworkError, expected: String) {
        #expect(error.iconName == expected)
    }

    @Test("A view that handles every action offers the suggested one", arguments: [
        (NetworkError.timeout, RecoveryAction.retry),
        (.unauthorized, .reauthenticate),
        (.sslError, .contactSupport),
        (.decodingError("bad"), .contactSupport)
    ])
    func suggestedAction(error: NetworkError, expected: RecoveryAction) {
        #expect(error.offeredAction(handlesEveryAction: true) == expected)
    }

    @Test("A view that can only retry offers a retry, so the user is never stuck", arguments: [
        NetworkError.timeout, .unauthorized, .sslError, .decodingError("bad")
    ])
    func retryOnly(error: NetworkError) {
        #expect(error.offeredAction(handlesEveryAction: false) == .retry)
    }

    @Test("An error with no recovery action offers no button", arguments: [true, false])
    func noAction(handlesEveryAction: Bool) {
        #expect(NetworkError.notFound.offeredAction(handlesEveryAction: handlesEveryAction) == nil)
    }
}
