import Combine
import Foundation
import AsyncSwiftyNetworking

/// Loads popular movies, or search results, one page at a time.
@MainActor
final class MovieListViewModel: ObservableObject {
    @Published private(set) var movies: [Movie] = []
    @Published private(set) var error: NetworkError?
    @Published private(set) var isLoading = false
    /// The search whose results are in `movies`. Empty for popular movies, `nil` until loaded.
    @Published private(set) var loadedQuery: String?

    private let client: URLSessionNetworkClient
    private let searchDelay: TimeInterval
    private var query = ""
    private var page = 0
    private var totalPages = 1
    /// Identifies the newest request, so an older one that finishes later changes nothing.
    private var newestRequest = 0

    init(client: URLSessionNetworkClient = DI.shared.resolve(URLSessionNetworkClient.self), searchDelay: TimeInterval = 0.3) {
        self.client = client
        self.searchDelay = searchDelay
    }

    var hasMorePages: Bool { page < totalPages }

    /// Shows the results for `text`, or popular movies if it's empty. Call it from
    /// `.task(id:)`: typing another letter then cancels the search for the previous text.
    func search(_ text: String) async {
        let newQuery = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard newQuery != loadedQuery else { return }
        if !newQuery.isEmpty {
            // Wait until the user stops typing.
            do { try await Task.sleep(nanoseconds: UInt64(searchDelay * 1_000_000_000)) } catch { return }
        }
        query = newQuery
        loadedQuery = nil
        movies = []
        await load(page: 1)
    }

    func reload() async {
        await load(page: 1)
    }

    func loadNextPage() async {
        guard hasMorePages, !isLoading else { return }
        await load(page: page + 1)
    }

    private func load(page number: Int) async {
        newestRequest += 1
        let request = newestRequest
        isLoading = true
        error = nil
        defer {
            if request == newestRequest { isLoading = false }
        }

        do {
            let result: MoviePage = try await client.send(endpoint(page: number))
            guard request == newestRequest else { return }
            // Popular movies can move between pages while the user scrolls.
            let known = number == 1 ? [] : Set(movies.map(\.id))
            movies = (number == 1 ? [] : movies) + result.results.filter { !known.contains($0.id) }
            page = result.page
            totalPages = result.totalPages
            loadedQuery = query
        } catch is CancellationError {
            // The user typed on or left the screen: not an error.
        } catch {
            guard request == newestRequest else { return }
            self.error = error as? NetworkError ?? .underlying(error.localizedDescription)
        }
    }

    private func endpoint(page: Int) -> RequestBuilder {
        let builder = query.isEmpty
            ? RequestBuilder.get("/movie/popular")
            : RequestBuilder.get("/search/movie").query("query", query)
        return builder.query("page", String(page))
    }
}
