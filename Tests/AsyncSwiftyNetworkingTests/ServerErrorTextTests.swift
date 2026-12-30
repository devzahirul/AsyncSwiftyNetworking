import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Regression tests for issues #122 and #123: showing the error a server sent.
@Suite("Server error text")
struct ServerErrorTextTests {

    private func error(status: Int, body: String = "", headers: [String: String] = [:]) async -> NetworkError? {
        let session = MockURLSession()
        session.requestHandler = { request in
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers) else {
                throw URLError(.badURL)
            }
            return (Data(body.utf8), response)
        }
        do {
            try await URLSessionNetworkClient.quick(baseURL: "https://api.test.com", session: session).send(.post("/a"))
            return nil
        } catch {
            return error as? NetworkError
        }
    }

    // MARK: - Retry-After (#122)

    @Test("A Retry-After too large for an Int gives the general message instead of crashing")
    func hugeRetryAfter() async {
        let error = await error(status: 429, headers: ["Retry-After": "99999999999999999999"])
        #expect(error?.userMessage == "Too many requests. Please wait a moment before trying again.")
    }

    @Test(
        "A wait that isn't a usable number of seconds gives the general messages",
        arguments: [1e20, .infinity, -.infinity, .nan, -5] as [TimeInterval]
    )
    func unusableWait(seconds: TimeInterval) {
        let error = NetworkError.rateLimited(retryAfter: seconds)
        #expect(error.userMessage == "Too many requests. Please wait a moment before trying again.")
        #expect(error.localizedDescription == "Rate limited. Please try again later.")
        #expect(error.description == "NetworkError.rateLimited: Please try again later.")
    }

    @Test("A usable wait is shown in whole seconds", arguments: [(0, "0"), (30, "30"), (30.9, "30")] as [(TimeInterval, String)])
    func usableWait(seconds: TimeInterval, shown: String) {
        let error = NetworkError.rateLimited(retryAfter: seconds)
        #expect(error.userMessage == "Too many requests. Please wait \(shown) seconds.")
        #expect(error.localizedDescription == "Rate limited. Please retry after \(shown) seconds.")
        #expect(error.description == "NetworkError.rateLimited: Retry after \(shown) seconds.")
    }

    // MARK: - Error bodies (#123)

    @Test("The server's message is shown whatever type the other fields have", arguments: [
        #"{"message": "Email taken", "code": "E1"}"#,
        #"{"message": "Email taken", "code": 1001}"#,
        #"{"message": "Email taken", "errors": ["bad"]}"#,
        #"{"message": "Email taken", "errors": {"email": "taken"}}"#,
        #"{"message": "Email taken", "details": {"min": 8}}"#,
        #"{"message": "Email taken", "details": null}"#
    ])
    func messageSurvivesOtherFields(body: String) async {
        #expect(await error(status: 422, body: body)?.userMessage == "Email taken")
    }

    @Test("Field errors are shown when the message can't be read")
    func fieldErrorsSurviveMessage() async {
        let body = #"{"message": {"en": "Invalid"}, "errors": {"email": ["is taken"]}}"#
        #expect(await error(status: 422, body: body)?.userMessage == "email: is taken")
    }

    @Test("A body that isn't a JSON object has no message", arguments: ["", "[]", "<html>", #""text""#])
    func otherBodies(body: String) async {
        guard case .serverError(let status, let message, _) = await error(status: 422, body: body) else {
            Issue.record("expected a server error")
            return
        }
        #expect(status == 422)
        #expect(message == nil)
    }
}
