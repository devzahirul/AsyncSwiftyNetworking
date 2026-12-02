import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #56: `send(_:as:)` handles the types that don't come from JSON the
/// way `request(_:)` does, instead of losing the body or failing on an empty one.
@Suite("send(_:as:) with raw and empty bodies")
struct SendBodyTypesTests {

    /// "%PDF-1.7", a newline and a byte that isn't valid UTF-8: not JSON, not text.
    static let pdf = Data([0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x37, 0x0A, 0xFF])
    static let json = Data(#"{"name": "invoice", "pages": 3}"#.utf8)

    private func client(status: Int = 200, body: Data) -> URLSessionNetworkClient {
        let session = MockURLSession()
        session.requestHandler = { request in
            let url = try #require(request.url)
            return (body, HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        return URLSessionNetworkClient(baseURL: URL(string: "https://api.test.com")!, session: session)
    }

    @Test("RawDataResponse gets the whole body, JSON or not", arguments: [json, pdf])
    func rawDataResponseGetsTheBody(_ body: Data) async throws {
        let raw = try await client(body: body).send(.get("/file"), as: RawDataResponse.self)

        #expect(raw.data == body, "before the fix, a JSON body came back as empty data")
        #expect(raw.statusCode == 200)
    }

    @Test("Data means the raw bytes, not a base64 JSON string")
    func dataGetsTheRawBytes() async throws {
        let body = try await client(body: Self.pdf).send(.get("/file"), as: Data.self)

        #expect(body == Self.pdf)
    }

    @Test("VoidResponse accepts a 204 with no body")
    func voidResponseAcceptsNoContent() async throws {
        let empty = try await client(status: 204, body: Data()).send(.delete("/sessions/current"), as: VoidResponse.self)

        #expect(empty.statusCode == 204)
    }

    @Test("An empty body decoded as a model gets an error that says so")
    func emptyBodyErrorExplainsItself() async {
        do {
            _ = try await client(status: 204, body: Data()).send(.get("/me"), as: TestUserResponse.self)
            Issue.record("expected a decoding error")
        } catch NetworkError.decodingError(let message) {
            #expect(message.contains("no body"), "got: \(message)")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test("Decoding RawDataResponse from JSON throws instead of returning empty data")
    func rawDataResponseFromJSONThrows() {
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(RawDataResponse.self, from: Data("{}".utf8))
        }
    }
}
