import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// The released signatures that later versions added parameters to still exist (#71). Each test
/// takes a reference to the old signature (which a default argument alone doesn't keep working)
/// and checks it behaves like the new one.
@Suite("Released signatures stay available")
struct APICompatibilityTests {

    private let baseURL = URL(string: "https://api.test.com")!

    @Test("GenericNetworkService.init(_:) and GenericListService.init(_:) from 2.1.0")
    func serviceInitialisers() async throws {
        let makeItem: (RequestBuilder) -> GenericNetworkService<TestUserResponse> = GenericNetworkService.init
        let makeList: (RequestBuilder) -> GenericListService<TestUserResponse> = GenericListService.init

        // Both resolve their client from DI.shared, which has none registered here: the same
        // error the container-based initializer reports for an empty container.
        let expected = NetworkError.underlying(DIError.notRegistered(type: "URLSessionNetworkClient").description)
        await #expect(throws: expected) { _ = try await makeItem(.get("/me")).fetch() }
        await #expect(throws: expected) { _ = try await makeList(.get("/users")).fetch() }
    }

    private struct Signup: Encodable {
        let name: String
    }

    @Test("GenericMutationService.init(_:_:loggingEnabled:requiresAuthentication:) from 2.1.0")
    func mutationServiceInitialiser() async {
        let make: (HTTPMethod, String, Bool, Bool) -> GenericMutationService<Signup, TestUserResponse> =
            GenericMutationService.init

        await #expect(throws: NetworkError.underlying(DIError.notRegistered(type: "URLSessionNetworkClient").description)) {
            _ = try await make(.post, "/signup", false, false).execute(Signup(name: "Ada"))
        }
    }

    @Test("The 2.1.0 factory signatures build the same clients as the new ones")
    func factories() {
        let storage = MockTokenStorage()
        let withDefaults: (Bool, NetworkConfiguration) -> URLSessionNetworkClient = URLSessionNetworkClient.withDefaultInterceptors
        let withAuth: (String, TokenStorage, TokenRefreshHandler, Bool) -> URLSessionNetworkClient = URLSessionNetworkClient.withAuth
        let mobile: (String) -> URLSessionNetworkClient = URLSessionNetworkClient.mobile
        let custom: (String, [RequestInterceptor], [ResponseInterceptor], NetworkConfiguration) -> URLSessionNetworkClient =
            URLSessionNetworkClient.custom

        let defaults = withDefaults(true, .default)
        #expect(defaults.requestInterceptors.contains { $0 is AuthInterceptor })
        #expect(defaults.requestInterceptors.contains { $0 is LoggingInterceptor })
        // Only the refresh interceptor: it attaches the token too (#61).
        #expect(withAuth("https://api.test.com", storage, MockTokenRefreshHandler(), false).requestInterceptors.count == 1)
        #expect(mobile("https://api.test.com").storedBaseURL == "https://api.test.com")
        #expect(custom("https://api.test.com", [], [], .default).storedBaseURL == "https://api.test.com")
    }

    @Test("LoggingInterceptor's 2.0.0 initializer still redacts sensitive names")
    func loggingInterceptorInitialiser() async throws {
        let make: (LogLevel, String, String, Set<String>, Set<String>, Set<String>, Int) -> LoggingInterceptor =
            LoggingInterceptor.init
        let interceptor = make(.verbose, "test", "Network", [], [], [], 2000)

        // It was public before redactsSensitiveNames existed, so it keeps the safe default.
        #expect(interceptor.redactor.detectsSensitiveNames)
        #expect(interceptor.redactor.maxBodyLength == 2000)
    }
}
