import SwiftUI

/// Movie posters in as many columns as fit, with `footer` after the last one.
struct MovieGrid<Footer: View>: View {
    let movies: [Movie]
    @ViewBuilder let footer: Footer

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16, alignment: .top)], spacing: 20) {
            Section {
                ForEach(movies) { movie in
                    NavigationLink(value: movie) { MovieCard(movie: movie) }
                        .buttonStyle(.plain)
                }
            } footer: {
                footer
            }
        }
        .padding()
    }
}

private struct MovieCard: View {
    let movie: Movie

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PosterView(movie: movie)
            Text(movie.title)
                .font(.headline)
            HStack {
                if let year = movie.year {
                    Text(year)
                }
                Spacer()
                RatingView(rating: movie.voteAverage)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        // One VoiceOver element: "The Glass Harbor, 2031, Rated 8.4 out of 10".
        .accessibilityElement(children: .combine)
    }
}

struct RatingView: View {
    let rating: Double?

    var body: some View {
        if let rating, rating > 0 {
            let text = rating.formatted(.number.precision(.fractionLength(1)))
            Label(text, systemImage: "star.fill")
                .labelStyle(.titleAndIcon)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Rated \(text) out of 10")
        }
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title)
                .font(.title2.bold())
            Text(message)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
