import SwiftUI

struct FavoritesView: View {
    @EnvironmentObject private var favorites: FavoritesStore

    var body: some View {
        NavigationStack {
            Group {
                if favorites.movies.isEmpty {
                    EmptyStateView(symbol: "heart", title: "No Favorites Yet", message: "Tap the heart on a movie to keep it here.")
                } else {
                    ScrollView {
                        MovieGrid(movies: favorites.movies) { EmptyView() }
                    }
                }
            }
            .navigationTitle("Favorites")
            .navigationDestination(for: Movie.self) { MovieDetailView(movie: $0) }
        }
    }
}
