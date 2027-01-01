import SwiftUI
import AsyncSwiftyNetworking

struct MovieListView: View {
    @StateObject private var model = MovieListViewModel()
    @State private var query = ""

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Movies")
                .navigationDestination(for: Movie.self) { MovieDetailView(movie: $0) }
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search movies")
                .task(id: query) { await model.search(query) }
        }
    }

    @ViewBuilder private var content: some View {
        if !model.movies.isEmpty {
            grid
        } else if let error = model.error {
            NetworkErrorView(error: error, onRetry: reload)
        } else if model.loadedQuery == nil {
            ProgressView("Loading movies")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            EmptyStateView(symbol: "magnifyingglass", title: "No Movies Found", message: "Check the spelling or try another title.")
        }
    }

    private var grid: some View {
        ScrollView {
            MovieGrid(movies: model.movies) {
                if let error = model.error {
                    VStack {
                        Text(error.userMessage)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                        Button("Try Again", action: loadMore)
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                } else if model.hasMorePages {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding()
                        // The grid is lazy, so this runs when the user reaches the end. The id
                        // makes it run again after each page.
                        .task(id: model.movies.count) { await model.loadNextPage() }
                }
            }
        }
        .refreshable { await model.reload() }
    }

    private func reload() {
        Task { await model.reload() }
    }

    private func loadMore() {
        Task {
            if model.hasMorePages {
                await model.loadNextPage()
            } else {
                await model.reload()
            }
        }
    }
}
