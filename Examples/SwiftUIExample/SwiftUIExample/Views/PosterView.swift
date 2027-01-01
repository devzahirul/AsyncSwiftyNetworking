import SwiftUI

/// A movie's poster from TMDB, or drawn artwork when it has none. The demo movies have none.
struct PosterView: View {
    let movie: Movie

    var body: some View {
        // The artwork gives the poster its size; the image fills it once it has loaded.
        PosterArtwork(movie: movie)
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                if let path = movie.posterPath {
                    AsyncImage(url: URL(string: "https://image.tmdb.org/t/p/w342\(path)")) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.clear
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            // The title is always next to the poster.
            .accessibilityHidden(true)
    }
}

private struct PosterArtwork: View {
    let movie: Movie

    var body: some View {
        // Spreads consecutive ids around the color wheel.
        let hue = (Double(movie.id) * 0.38).truncatingRemainder(dividingBy: 1)
        LinearGradient(
            colors: [
                Color(hue: hue, saturation: 0.55, brightness: 0.85),
                Color(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.35)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            GeometryReader { geometry in
                Image(systemName: symbol)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: geometry.size.width * 0.45, height: geometry.size.width * 0.45)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
        }
    }

    /// A symbol for the movie's first genre, by TMDB's genre ids.
    private var symbol: String {
        switch movie.genreIds?.first {
        case 28: return "bolt.fill"
        case 12: return "map.fill"
        case 16: return "paintpalette.fill"
        case 35: return "theatermasks.fill"
        case 18: return "drop.fill"
        case 14: return "wand.and.stars"
        case 878: return "sparkles"
        case 9648: return "key.fill"
        case 10402: return "music.note"
        case 10749: return "heart.fill"
        case 53: return "eye.fill"
        default: return "film.fill"
        }
    }
}
