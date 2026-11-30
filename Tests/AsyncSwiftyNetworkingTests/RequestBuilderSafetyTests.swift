import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #35.
@Suite("RequestBuilder body encoding and query order")
struct RequestBuilderSafetyTests {

    /// JSONEncoder refuses NaN by default, so encoding this always fails.
    private struct NotEncodable: Encodable {
        let value = Double.nan
    }

    @Test("A body that fails to encode fails the request instead of sending it without a body")
    func encodingFailureIsReported() async throws {
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 1, name: "Test", email: nil))
        let client = URLSessionNetworkClient(session: session)

        do {
            let _: TestUserResponse = try await client.request(
                RequestBuilder.post("/orders").body(NotEncodable()), baseUrl: "https://api.test.com"
            )
            Issue.record("Expected an encoding error")
        } catch let NetworkError.underlying(message) {
            #expect(message.contains("encode"))
        }
        #expect(session.capturedRequests.isEmpty, "nothing must be sent")
    }

    @Test("A later valid body clears an earlier encoding failure")
    func validBodyClearsError() async throws {
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 1, name: "Test", email: nil))
        let client = URLSessionNetworkClient(session: session)

        let builder = RequestBuilder.post("/orders").body(NotEncodable()).body(["item": "book"])
        let _: TestUserResponse = try await client.request(builder, baseUrl: "https://api.test.com")
        #expect(session.capturedRequests.count == 1)
    }

    @Test("Dictionary query parameters are added in a stable, sorted order")
    func dictionaryQueryOrderIsStable() {
        let builder = RequestBuilder.get("/search").queryItems(["sort": "new", "page": "2", "q": "swift", "a": "1"])
        #expect(builder.queryItems?.map(\.name) == ["a", "page", "q", "sort"])
    }
}
