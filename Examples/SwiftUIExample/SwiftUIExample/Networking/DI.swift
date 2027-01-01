import Foundation
import AsyncSwiftyNetworking

enum AppDI {
    static let baseURL = "https://api.themoviedb.org/3"

    /// Registers what the screens need. Called once, at launch.
    @MainActor
    static func configure() -> DataSource {
        // The TMDB token is entered in Settings and kept in the Keychain, never in the project.
        let storage = KeychainTokenStorage(account: "tmdb_token")

        var requestInterceptors: [RequestInterceptor] = [
            // Sends the token to TMDB's API only, never to another host.
            AuthInterceptor(storage: storage, allowedHosts: ["api.themoviedb.org"])
        ]
        var responseInterceptors: [ResponseInterceptor] = []
        #if DEBUG
        let logging = LoggingInterceptor(level: .basic)
        requestInterceptors.append(logging)
        responseInterceptors.append(logging)
        #endif

        let client = URLSessionNetworkClient.custom(
            baseURL: baseURL,
            requestInterceptors: requestInterceptors,
            responseInterceptors: responseInterceptors,
            session: MovieSession(tokenStorage: storage)
        )
        DI.configure { container in
            container.registerSingleton(URLSessionNetworkClient.self, instance: client)
        }
        return DataSource(tokenStorage: storage)
    }
}
