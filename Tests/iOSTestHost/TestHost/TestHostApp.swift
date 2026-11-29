import SwiftUI

/// Minimal app that hosts the unit tests on the iOS Simulator, so they run with
/// app entitlements (required by the Keychain). See ../project.yml.
@main
struct TestHostApp: App {
    var body: some Scene {
        WindowGroup {
            Text("AsyncSwiftyNetworking test host")
        }
    }
}
