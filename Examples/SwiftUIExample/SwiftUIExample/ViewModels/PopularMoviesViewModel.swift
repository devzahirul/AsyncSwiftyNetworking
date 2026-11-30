import SwiftUI
import AsyncSwiftyNetworking

@MainActor
final class PopularMoviesViewModel: ObservableObject, DefaultInitializable {

    enum ListMode {
        case popular
        case search(String)
    }

    @Published var movies: [Movie] = []
    @Published var sections: [(genre: String, movies: [Movie])] = []
    @Published var isLoading = false
    @Published var error: NetworkError?
    @Published var errorMessage: String?
    @Published var debugInfo: String = ""
    @Published var searchQuery: String = ""

    // Pagination
    var currentPage = 1
    var totalPages = 1
    private var isFetching = false

    // Search
    private(set) var mode: ListMode = .popular
    private var searchTask: Task<Void, Never>?

    required init() {}

    // MARK: - API

    func search(query: String) {
        self.searchQuery = query
        searchTask?.cancel()

        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if case .popular = mode { return } // Already popular
            self.mode = .popular
            self.resetPagination()
            Task { await load() }
            return
        }

        searchTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000) // 0.5s Debounce
            if Task.isCancelled { return }

            await MainActor.run {
                self.mode = .search(query)
                self.resetPagination()
            }
            await self.fetchPage(page: 1)
        }
    }

    func load() async {
        guard !isFetching else { return }
        await fetchPage(page: 1)
    }

    func loadNextPage() async {
        guard !isFetching, currentPage < totalPages else { return }
        await fetchPage(page: currentPage + 1)
    }

    private func resetPagination() {
        self.movies = []
        self.sections = []
        self.currentPage = 1
        self.isFetching = false
    }

    private func fetchPage(page: Int) async {
        guard !isFetching else { return }
        isFetching = true
        isLoading = true

        do {
            // Resolve Client using DI
            let client = DI.shared.resolve(URLSessionNetworkClient.self)
            let data = try await client.requestData(makeRequest(page: page))
            let response = try decodeMovies(from: data)
            apply(response, page: page)
        } catch {
            self.error = error as? NetworkError ?? .unknown
            self.errorMessage = error.localizedDescription
            self.isLoading = false
        }

        isFetching = false
    }

    /// The request for one page of popular movies or search results.
    private func makeRequest(page: Int) -> RequestBuilder {
        let endpointPath: String
        var queryItems: [String: String] = [
            "language": "en-US",
            "page": "\(page)"
        ]

        switch mode {
        case .popular:
            endpointPath = "/movie/popular"
        case .search(let query):
            endpointPath = "/search/movie"
            queryItems["query"] = query
        }

        var builder = RequestBuilder.get(endpointPath)
        for (key, value) in queryItems {
            builder = builder.query(key, value)
        }
        return builder
    }

    /// Decodes a TMDB movie list, trying snake_case keys first.
    private func decodeMovies(from data: Data) throws -> PopularMoviesResponse {
        let decoder = JSONDecoder()
        do {
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            return try decoder.decode(PopularMoviesResponse.self, from: data)
        } catch {
            print("SnakeCase failed, trying default: \(error)")
            decoder.keyDecodingStrategy = .useDefaultKeys
            return try decoder.decode(PopularMoviesResponse.self, from: data)
        }
    }

    /// Replaces the list for page 1, or appends new movies for later pages.
    private func apply(_ response: PopularMoviesResponse, page: Int) {
        if page == 1 {
            movies = response.results ?? []
        } else if let newMovies = response.results {
            let currentIds = Set(movies.map { $0.id })
            movies.append(contentsOf: newMovies.filter { !currentIds.contains($0.id) })
        }

        updateSections()

        currentPage = response.page ?? 1
        totalPages = response.totalPages ?? 1
        isLoading = false
    }

    private func updateSections() {
        // If Search Mode: Show all results in one section or keep categorized?
        // Usually Search Results are flat. But we can still categorize them if we want.
        // For distinct UI, let's keep them categorized if possible, OR just one "Results" section.
        // User said "show same view".

        switch mode {
        case .popular:
            let grouped = Dictionary(grouping: movies) { movie in
                guard let genreId = movie.genreIds?.first else { return "Other" }
                return GenreUtils.genreName(for: genreId)
            }
            self.sections = grouped
                .map { (genre: $0.key, movies: $0.value) }
                .sorted { $0.genre < $1.genre }

        case .search:
            // For search, usually flat list is better.
            // But to reuse the "Rows" UI, we could put them in one "Results" section?
            // OR we switch UI to Grid.
            // View will decide. But let's populate 'sections' just in case View uses it.
            // Let's create one section "Top Results"
             self.sections = [(genre: "Results", movies: self.movies)]
        }
    }
}
