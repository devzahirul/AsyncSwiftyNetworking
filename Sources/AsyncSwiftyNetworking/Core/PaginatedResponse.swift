import Foundation

// MARK: - Paginated Response

/// A generic paginated response wrapper.
public struct PaginatedResponse<T: Decodable>: HTTPResponseDecodable {
    public let data: [T]
    public let page: Int
    public let totalPages: Int
    public let totalItems: Int

    public var hasNextPage: Bool {
        return page < totalPages
    }

    // HTTPResponseDecodable
    public var statusCode: Int?
}

// Decoding lives in an extension so the memberwise initializer stays available.
public extension PaginatedResponse {
    /// Accepts `totalPages` / `total_pages` and `totalItems` / `total_items` / `total`, so it
    /// decodes with the client's default snake_case decoder and with a plain `JSONDecoder`.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: FlexibleCodingKey.self)
        self.init(
            data: try container.decode([T].self, forFirstOf: ["data"]),
            page: try container.decode(Int.self, forFirstOf: ["page"]),
            totalPages: try container.decode(Int.self, forFirstOf: ["totalPages", "total_pages"]),
            totalItems: try container.decode(Int.self, forFirstOf: ["totalItems", "total_items", "total"]),
            statusCode: nil
        )
    }
}

// MARK: - Pagination Request

/// Parameters for paginated requests.
public struct PaginationParams {
    public let page: Int
    public let pageSize: Int

    public init(page: Int = 1, pageSize: Int = 20) {
        self.page = page
        self.pageSize = pageSize
    }

    public var queryItems: [URLQueryItem] {
        return [
            URLQueryItem(name: "page", value: "\(page)"),
            URLQueryItem(name: "per_page", value: "\(pageSize)")
        ]
    }
}
