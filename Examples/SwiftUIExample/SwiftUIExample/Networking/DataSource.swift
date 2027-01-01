import Combine
import Foundation
import AsyncSwiftyNetworking

/// Whether the app shows TMDB's movies or the bundled demo ones.
@MainActor
final class DataSource: ObservableObject {
    @Published private(set) var isLive: Bool
    private let tokenStorage: TokenStorage

    init(tokenStorage: TokenStorage) {
        self.tokenStorage = tokenStorage
        isLive = tokenStorage.currentToken != nil
    }

    /// Saves a TMDB token and switches to live data.
    /// - Returns: `false` if the token is empty or couldn't be saved.
    func connect(token: String) -> Bool {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, tokenStorage.save(token) else { return false }
        isLive = true
        return true
    }

    /// Deletes the token and goes back to the demo data.
    func disconnect() {
        tokenStorage.clear()
        isLive = false
    }
}

/// Sends requests to TMDB once there's a token, and answers them from the demo data until then.
struct MovieSession: URLSessionProtocol {
    let tokenStorage: TokenStorage
    var demo = DemoSession()

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        if tokenStorage.currentToken == nil {
            return try await demo.data(for: request)
        }
        return try await URLSession.shared.data(for: request)
    }
}
