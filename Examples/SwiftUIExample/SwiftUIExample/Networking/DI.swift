import Foundation
import AsyncSwiftyNetworking

// MARK: - DI Configuration

enum AppDI {
    
    /// TMDB API read-access token.
    ///
    /// Never commit this value. Provide it through the `TMDB_BEARER_TOKEN` environment
    /// variable: in Xcode choose Product > Scheme > Edit Scheme > Run > Arguments and add it
    /// under Environment Variables. Keep the scheme unshared so it stays in the gitignored
    /// `xcuserdata/` folder.
    static var tmdbBearerToken: String {
        let token = ProcessInfo.processInfo.environment["TMDB_BEARER_TOKEN"] ?? ""
        if token.isEmpty {
            print("⚠️ TMDB_BEARER_TOKEN is not set. TMDB requests will fail with 401. See Examples/SwiftUIExample/README.md.")
        }
        return token
    }

    static func configure() {
        DI.configure { di in
            // Base URL
            di.baseURL = "https://api.themoviedb.org/3"
            
            // Token Storage (for session ID)
            let storage = UserDefaultsTokenStorage()
            di.registerSingleton(TokenStorage.self, instance: storage)
            
            // TMDB Bearer Token Interceptor
            let tmdbAuthInterceptor = TMDBAuthInterceptor(bearerToken: tmdbBearerToken)
            let loggingInterceptor = LoggingInterceptor(level: .verbose)
            
            // Network Client with TMDB auth
            di.register(URLSessionNetworkClient.self) {
                URLSessionNetworkClient.custom(
                    baseURL: di.baseURL,
                    requestInterceptors: [tmdbAuthInterceptor, loggingInterceptor],
                    responseInterceptors: [loggingInterceptor]
                )
            }
            
            // Services
            di.register(PopularMoviesService.self) {
                PopularMoviesService(.get("/movie/popular"))
            }
        }
    }
}

// MARK: - TMDB Auth Interceptor

class TMDBAuthInterceptor: RequestInterceptor {
    private let bearerToken: String
    
    init(bearerToken: String) {
        self.bearerToken = bearerToken
    }
    
    func intercept(_ request: URLRequest) async throws -> URLRequest {
        var req = request
        if !bearerToken.isEmpty {
            req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return req
    }
}


