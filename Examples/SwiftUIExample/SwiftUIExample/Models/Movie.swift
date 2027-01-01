import Foundation
import AsyncSwiftyNetworking

// The client decodes snake_case keys by default, so `release_date` becomes `releaseDate`.

/// A movie in a list.
struct Movie: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let title: String
    var posterPath: String?
    var releaseDate: String?
    var voteAverage: Double?
    var genreIds: [Int]?

    var year: String? { releaseDate.year }
}

/// One page of `/movie/popular` or `/search/movie`.
struct MoviePage: Decodable, Sendable {
    let page: Int
    let results: [Movie]
    let totalPages: Int
}

/// The response of `/movie/{id}`. `HTTPResponseDecodable`, so the generic view model can load it.
struct MovieDetail: HTTPResponseDecodable, Sendable {
    var statusCode: Int?
    let id: Int
    let title: String
    let tagline: String?
    let overview: String?
    let releaseDate: String?
    let voteAverage: Double?
    let voteCount: Int?
    let runtime: Int?
    let genres: [Genre]?

    var year: String? { releaseDate.year }

    /// "2 hrs, 8 min", in the user's language.
    var length: String? {
        guard let runtime, runtime > 0 else { return nil }
        return Duration.seconds(runtime * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

struct Genre: Decodable, Hashable, Identifiable, Sendable {
    let id: Int
    let name: String
}

private extension Optional where Wrapped == String {
    /// The year of a "2024-05-31" date, or `nil` if there's none.
    var year: String? {
        guard let self, self.count >= 4 else { return nil }
        return String(self.prefix(4))
    }
}
