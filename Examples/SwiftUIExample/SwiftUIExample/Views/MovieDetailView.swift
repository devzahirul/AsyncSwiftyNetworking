import SwiftUI
import AsyncSwiftyNetworking

/// `NetworkDataView` shows the loading and error states, so this only lays out the movie.
struct MovieDetailView: View {
    let movie: Movie
    @StateObject private var model: GenericNetworkViewModel<MovieDetail>
    @EnvironmentObject private var favorites: FavoritesStore

    init(movie: Movie) {
        self.movie = movie
        _model = StateObject(wrappedValue: GenericNetworkViewModel(service: GenericNetworkService(.get("/movie/\(movie.id)"))))
    }

    var body: some View {
        NetworkDataView(model) { detail in
            ScrollView {
                MovieDetailContent(movie: movie, detail: detail)
                    .padding()
            }
        }
        .navigationTitle(movie.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button {
                favorites.toggle(movie)
            } label: {
                if favorites.contains(movie) {
                    Label("Remove from Favorites", systemImage: "heart.fill")
                } else {
                    Label("Add to Favorites", systemImage: "heart")
                }
            }
        }
    }
}

private struct MovieDetailContent: View {
    let movie: Movie
    let detail: MovieDetail
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // Very large text doesn't fit next to the poster.
        let header = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))

        VStack(alignment: .leading, spacing: 24) {
            header {
                PosterView(movie: movie)
                    .frame(width: 140)
                facts
            }
            if let overview = detail.overview, !overview.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Overview")
                        .font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(overview)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(detail.title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            if let tagline = detail.tagline, !tagline.isEmpty {
                Text(tagline)
                    .italic()
                    .foregroundStyle(.secondary)
            }
            RatingView(rating: detail.voteAverage)
                .foregroundStyle(.orange)
            if let year = detail.year {
                Label(year, systemImage: "calendar")
            }
            if let length = detail.length {
                Label(length, systemImage: "clock")
            }
            if let genres = detail.genres, !genres.isEmpty {
                Label(genres.map(\.name).formatted(.list(type: .and, width: .narrow)), systemImage: "tag")
            }
        }
        .font(.subheadline)
    }
}
