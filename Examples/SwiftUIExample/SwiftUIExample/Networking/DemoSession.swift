import Foundation
import AsyncSwiftyNetworking

/// Answers TMDB requests from `DemoData/movies.json`, so the app runs without an account.
///
/// It replaces only the network. Building requests, interceptors, status codes, decoding and
/// errors all go through the real client. Tests can use the same technique.
struct DemoSession: URLSessionProtocol {
    /// The `UserDefaults` key of the "Simulate no connection" setting.
    static let offlineKey = "simulateOffline"
    static let pageSize = 8

    var bundle: Bundle = .main
    /// How long a response takes, so the loading states are visible.
    var delay: TimeInterval = 0.3

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        if UserDefaults.standard.bool(forKey: Self.offlineKey) {
            throw URLError(.notConnectedToInternet)
        }
        guard let url = request.url, let file = bundle.url(forResource: "movies", withExtension: "json") else {
            throw URLError(.fileDoesNotExist)
        }
        let movies = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]] ?? []
        let answer = Self.answer(to: url, movies: movies)
        guard let response = HTTPURLResponse(
            url: url,
            statusCode: answer == nil ? 404 : 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        ) else {
            throw URLError(.badServerResponse)
        }
        return (try JSONSerialization.data(withJSONObject: answer ?? [:]), response)
    }

    /// The JSON body TMDB would send, or `nil` for "not found".
    private static func answer(to url: URL, movies: [[String: Any]]) -> [String: Any]? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        let page = value("page").flatMap(Int.init) ?? 1

        switch url.lastPathComponent {
        case "popular":
            return list(movies, page: page)
        case "movie" where url.path.hasSuffix("/search/movie"):
            let query = value("query") ?? ""
            return list(movies.filter { ($0["title"] as? String)?.localizedCaseInsensitiveContains(query) == true }, page: page)
        default:
            return movies.first { $0["id"] as? Int == Int(url.lastPathComponent) }
        }
    }

    private static func list(_ movies: [[String: Any]], page: Int) -> [String: Any] {
        [
            "page": page,
            "results": Array(movies.dropFirst((page - 1) * pageSize).prefix(pageSize)),
            "total_pages": max(1, (movies.count + pageSize - 1) / pageSize)
        ]
    }
}
