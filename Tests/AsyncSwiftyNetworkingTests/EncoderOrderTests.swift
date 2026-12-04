import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for #95: `encoder(_:)` must apply to the body whether it's called before
/// or after `body(_:)`.
@Suite("Body encoder order")
struct EncoderOrderTests {

    private struct Signup: Encodable {
        let firstName: String
        let createdAt: Date
    }

    private static func customEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = .sortedKeys
        return encoder
    }

    private let value = Signup(firstName: "Ada", createdAt: Date(timeIntervalSince1970: 100))

    private func text(_ builder: RequestBuilder) throws -> String {
        let data = try #require(builder.body)
        return try #require(String(bytes: data, encoding: .utf8))
    }

    @Test("Setting the encoder after the body re-encodes the body")
    func encoderAfterBody() throws {
        let after = RequestBuilder.post("/signup").body(value).encoder(Self.customEncoder())
        let before = RequestBuilder.post("/signup").encoder(Self.customEncoder()).body(value)

        #expect(try text(after) == #"{"created_at":100,"first_name":"Ada"}"#)
        #expect(try text(after) == text(before))
    }

    @Test("Other modifiers between body and encoder don't matter")
    func modifiersInBetween() throws {
        let builder = RequestBuilder.post("/signup")
            .body(value)
            .header("X-Trace", "1")
            .timeout(5)
            .encoder(Self.customEncoder())

        #expect(try text(builder) == #"{"created_at":100,"first_name":"Ada"}"#)
    }

    @Test("A raw Data body isn't re-encoded")
    func rawDataIsKept() throws {
        let raw = Data("q=swift".utf8)

        #expect(RequestBuilder.post("/x").body(raw).encoder(Self.customEncoder()).body == raw)
        #expect(RequestBuilder.post("/x").body(value).body(raw).encoder(Self.customEncoder()).body == raw)
    }

    @Test("A value the first encoder can't encode is sent once a later encoder can")
    func laterEncoderClearsEncodingError() async throws {
        let lenient = JSONEncoder()
        lenient.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")

        let failing = RequestBuilder.post("/x").body(["ratio": Double.nan])
        #expect(failing.bodyEncodingError != nil)

        let fixed = failing.encoder(lenient)
        #expect(fixed.bodyEncodingError == nil)
        #expect(try text(fixed) == #"{"ratio":"nan"}"#)
    }

    @Test("A later encoder that can't encode the value makes the request fail instead of sending stale bytes")
    func laterEncoderFailing() async {
        let lenient = JSONEncoder()
        lenient.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        let builder = RequestBuilder.post("/x").encoder(lenient).body(["ratio": Double.nan]).encoder(JSONEncoder())

        #expect(builder.body == nil)
        #expect(builder.bodyEncodingError != nil)

        let session = MockURLSession()
        let client = URLSessionNetworkClient(baseURL: URL(string: "https://api.test.com")!, session: session)
        await #expect(throws: NetworkError.self) {
            let _: TestUserResponse = try await client.request(builder)
        }
        #expect(session.capturedRequests.isEmpty)
    }
}
