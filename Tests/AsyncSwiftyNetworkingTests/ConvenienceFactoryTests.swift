import XCTest
@testable import AsyncSwiftyNetworking

// MARK: - Convenience Factory Tests (TDD - RED Phase)

/// Tests for convenience factory methods on URLSessionNetworkClient
/// These tests are written FIRST, before the implementation
final class ConvenienceFactoryTests: XCTestCase {

    // MARK: - Quick Setup Tests

    func testQuickSetupCreatesClient() throws {
        // When
        let client = URLSessionNetworkClient.quick(baseURL: "https://api.example.com")

        // Then
        XCTAssertNotNil(client)
        XCTAssertEqual(client.baseURL, "https://api.example.com")
    }

    func testQuickSetupWithLogging() throws {
        // When
        let client = URLSessionNetworkClient.quick(
            baseURL: "https://api.example.com",
            logging: true
        )

        // Then
        XCTAssertNotNil(client)
        XCTAssertTrue(client.hasLoggingInterceptor)
    }

    func testQuickSetupWithoutLogging() throws {
        // When
        let client = URLSessionNetworkClient.quick(
            baseURL: "https://api.example.com",
            logging: false
        )

        // Then
        XCTAssertFalse(client.hasLoggingInterceptor)
    }

    // MARK: - Auth Setup Tests

    func testWithAuthSetupCreatesClient() throws {
        // Given
        let mockStorage = MockTokenStorage()
        let mockHandler = MockTokenRefreshHandler()

        // When
        let client = URLSessionNetworkClient.withAuth(
            baseURL: "https://api.example.com",
            tokenStorage: mockStorage,
            refreshHandler: mockHandler
        )

        // Then
        XCTAssertNotNil(client)
        XCTAssertTrue(client.hasAuthInterceptor)
        XCTAssertTrue(client.hasRefreshInterceptor)
    }

    // MARK: - BaseURL Convenience Tests

    func testRequestWithoutBaseURLUsesConfigured() async throws {
        // Given
        let mockSession = MockURLSession()
        mockSession.requestHandler = { request in
            // Verify the URL uses the configured baseURL
            XCTAssertTrue(request.url?.absoluteString.starts(with: "https://api.example.com") == true)

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: nil
            )!
            return (Data("{\"id\": 1, \"name\": \"Test\", \"email\": \"test@test.com\"}".utf8), response)
        }

        let client = URLSessionNetworkClient.quick(
            baseURL: "https://api.example.com",
            session: mockSession
        )

        // When - using request without baseUrl parameter
        let result: TestUserResponse = try await client.request(TestEndpoint.getUser(id: 1))

        // Then
        XCTAssertEqual(result.id, 1)
    }

    // requestData and requestVoid are covered in ResponseDecodingTests.

    // MARK: - Mobile Configuration Preset

    func testMobilePreset() throws {
        // When
        let client = URLSessionNetworkClient.mobile(baseURL: "https://api.example.com")

        // Then
        XCTAssertNotNil(client)
        // Mobile preset should have retry policy and longer timeout
    }

    // MARK: - Result-Based API Tests

    func testRequestResultReturnsSuccess() async throws {
        // Given
        let mockSession = MockURLSession()
        mockSession.mockSuccess(TestUserResponse(id: 1, name: "Test", email: "test@test.com", statusCode: nil))

        let client = URLSessionNetworkClient.quick(
            baseURL: "https://api.example.com",
            session: mockSession
        )

        // When
        let result: Result<TestUserResponse, NetworkError> = await client.requestResult(TestEndpoint.getUser(id: 1))

        // Then
        switch result {
        case .success(let user):
            XCTAssertEqual(user.id, 1)
        case .failure(let error):
            XCTFail("Expected success but got \(error)")
        }
    }

    func testRequestResultReturnsFailure() async throws {
        // Given
        let mockSession = MockURLSession()
        mockSession.mockError(statusCode: 404)

        let client = URLSessionNetworkClient.quick(
            baseURL: "https://api.example.com",
            session: mockSession
        )

        // When
        let result: Result<TestUserResponse, NetworkError> = await client.requestResult(TestEndpoint.getUser(id: 999))

        // Then
        switch result {
        case .success:
            XCTFail("Expected failure but got success")
        case .failure(let error):
            XCTAssertEqual(error, .notFound)
        }
    }

    // MARK: - Introspection reflects the real interceptors (issue #34)

    func testCustomClientReportsItsInterceptors() {
        let logging = LoggingInterceptor(level: .basic)
        let client = URLSessionNetworkClient.custom(
            baseURL: "https://api.example.com",
            requestInterceptors: [AuthInterceptor(storage: MockTokenStorage()), logging],
            responseInterceptors: [logging]
        )
        XCTAssertTrue(client.hasLoggingInterceptor)
        XCTAssertTrue(client.hasAuthInterceptor)
        XCTAssertFalse(client.hasRefreshInterceptor)
    }

    func testPublicInitializerReportsItsInterceptors() {
        let refresh = RefreshTokenInterceptor(tokenStorage: MockTokenStorage(), refreshHandler: MockTokenRefreshHandler())
        let client = URLSessionNetworkClient(requestInterceptors: [refresh], responseInterceptors: [refresh])
        XCTAssertTrue(client.hasRefreshInterceptor)
        XCTAssertFalse(client.hasLoggingInterceptor)
    }

    func testDefaultInterceptorsFactoryReportsAuthButNoLogging() {
        // An explicit storage, so this test never reads the global TokenStorageContainer.shared,
        // which TokenStorageTests replaces (#89).
        let storage = MockTokenStorage()
        let client = URLSessionNetworkClient.withDefaultInterceptors(tokenStorage: storage)
        XCTAssertTrue(client.hasAuthInterceptor)
        XCTAssertFalse(client.hasLoggingInterceptor, "logging is off unless asked for")
        XCTAssertTrue(URLSessionNetworkClient.withDefaultInterceptors(enableLogging: true, tokenStorage: storage).hasLoggingInterceptor)
    }
}

// Note: MockTokenStorage and MockTokenRefreshHandler are defined in Mocks/Mocks.swift
