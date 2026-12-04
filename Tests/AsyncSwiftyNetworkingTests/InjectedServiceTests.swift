import Testing
import Foundation
@testable import AsyncSwiftyNetworking

// MARK: - Services with an injected client or container (#88)

/// A `NetworkClient` that answers every request with `body` and records what it was asked.
private final class StubNetworkClient: NetworkClient, @unchecked Sendable {

    struct Call {
        let method: String
        let path: String
        let baseUrl: String
        let body: Data?
        let loggingEnabled: Bool
        let requiresAuthentication: Bool
    }

    private let lock = NSLock()
    private let body: Data
    private var storedCalls: [Call] = []

    init(body: String) {
        self.body = Data(body.utf8)
    }

    var calls: [Call] {
        lock.lock()
        defer { lock.unlock() }
        return storedCalls
    }

    private func record(_ endpoint: Endpoint, _ baseUrl: String) {
        lock.lock()
        storedCalls.append(Call(
            method: endpoint.method.rawValue, path: endpoint.path, baseUrl: baseUrl, body: endpoint.body,
            loggingEnabled: endpoint.loggingEnabled, requiresAuthentication: endpoint.requiresAuthentication
        ))
        lock.unlock()
    }

    func request<T: HTTPResponseDecodable>(_ endpoint: Endpoint, baseUrl: String) async throws -> T {
        record(endpoint, baseUrl)
        return try JSONDecoder().decode(T.self, from: body)
    }

    func requestPaginated<T: Decodable>(
        _ endpoint: Endpoint, baseUrl: String, pagination: PaginationParams
    ) async throws -> PaginatedResponse<T> {
        record(endpoint, baseUrl)
        return try JSONDecoder().decode(PaginatedResponse<T>.self, from: body)
    }

    func upload<T: HTTPResponseDecodable>(_ endpoint: Endpoint, baseUrl: String, formData: MultipartFormData) async throws -> T {
        record(endpoint, baseUrl)
        return try JSONDecoder().decode(T.self, from: body)
    }

    func requestWithMetadata<T: HTTPResponseDecodable>(_ endpoint: Endpoint, baseUrl: String) async throws -> NetworkResult<T> {
        record(endpoint, baseUrl)
        return NetworkResult(data: try JSONDecoder().decode(T.self, from: body), statusCode: 200, headers: [:], url: nil, duration: 0)
    }
}

private struct SignupRequest: Encodable {
    let name: String
}

@Suite("Services with an injected client")
struct InjectedServiceTests {

    private let user = #"{"id": 7, "name": "Ada"}"#

    @Test("GenericNetworkService sends through any NetworkClient, to the given base URL")
    func networkServiceWithAnyClient() async throws {
        let stub = StubNetworkClient(body: user)
        let service = GenericNetworkService<TestUserResponse>(.get("/me"), client: stub, baseURL: "https://api.test.com")

        let fetched = try await service.fetch()

        #expect(fetched.id == 7)
        #expect(stub.calls.map(\.path) == ["/me"])
        #expect(stub.calls.map(\.baseUrl) == ["https://api.test.com"])
    }

    @Test("GenericListService sends through any NetworkClient")
    func listServiceWithAnyClient() async throws {
        let stub = StubNetworkClient(body: "[\(user), \(user)]")
        let service = GenericListService<TestUserResponse>(.get("/users"), client: stub, baseURL: "https://api.test.com")

        let users = try await service.fetch()

        #expect(users.map(\.id) == [7, 7])
        #expect(stub.calls.map(\.path) == ["/users"])
    }

    @Test("GenericMutationService sends its body through any NetworkClient")
    func mutationServiceWithAnyClient() async throws {
        let stub = StubNetworkClient(body: user)
        let service = GenericMutationService<SignupRequest, TestUserResponse>(
            .post, "/signup", loggingEnabled: false, requiresAuthentication: false, client: stub, baseURL: "https://api.test.com"
        )

        let created = try await service.execute(SignupRequest(name: "Ada"))

        #expect(created.id == 7)
        let call = try #require(stub.calls.first)
        #expect(call.method == "POST")
        #expect(call.path == "/signup")
        #expect(call.body == Data(#"{"name":"Ada"}"#.utf8))
        #expect(!call.loggingEnabled, "signup carries personal data, so it mustn't be logged")
        #expect(!call.requiresAuthentication)
    }

    @Test("GenericMutationService accepts a URLSessionNetworkClient and uses its base URL")
    func mutationServiceWithURLSessionClient() async throws {
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 7, name: "Ada", email: nil))
        let client = URLSessionNetworkClient(baseURL: URL(string: "https://api.test.com")!, session: session)
        let service = GenericMutationService<SignupRequest, TestUserResponse>(.put, "/profile", client: client)

        _ = try await service.execute(SignupRequest(name: "Ada"))

        #expect(session.capturedRequests.first?.url?.absoluteString == "https://api.test.com/profile")
        #expect(session.capturedRequests.first?.httpMethod == "PUT")
    }

    @Test("Services resolve their client from the container they're given")
    func servicesUseTheirContainer() async throws {
        let session = MockURLSession()
        session.requestHandler = { request in
            let url = try #require(request.url)
            let body = url.path == "/users" ? "[\(self.user)]" : self.user
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let container = DI()
        container.registerSingleton(
            URLSessionNetworkClient.self,
            instance: URLSessionNetworkClient(baseURL: URL(string: "https://api.test.com")!, session: session)
        )

        _ = try await GenericNetworkService<TestUserResponse>(.get("/me"), container: container).fetch()
        _ = try await GenericListService<TestUserResponse>(.get("/users"), container: container).fetch()
        _ = try await GenericMutationService<SignupRequest, TestUserResponse>(.post, "/signup", container: container)
            .execute(SignupRequest(name: "Ada"))

        #expect(session.capturedRequests.compactMap(\.url?.path) == ["/me", "/users", "/signup"])
    }

    @Test("A service whose container has no client reports it, instead of crashing", arguments: [0, 1, 2])
    func missingClientIsAnError(_ kind: Int) async {
        let container = DI()
        let expected = NetworkError.underlying(DIError.notRegistered(type: "URLSessionNetworkClient").description)

        await #expect(throws: expected) {
            switch kind {
            case 0: _ = try await GenericNetworkService<TestUserResponse>(.get("/me"), container: container).fetch()
            case 1: _ = try await GenericListService<TestUserResponse>(.get("/users"), container: container).fetch()
            default:
                // This one used DI.resolve, which stopped the app (#90).
                _ = try await GenericMutationService<SignupRequest, TestUserResponse>(.post, "/signup", container: container)
                    .execute(SignupRequest(name: "Ada"))
            }
        }
    }
}
