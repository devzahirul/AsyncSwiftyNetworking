import Foundation

/// A coding key made from any string, so a model can accept a field under more than one name.
///
/// The client's default decoder uses `.convertFromSnakeCase`, which turns a JSON key such as
/// `total_pages` into `totalPages` *before* matching. A model that names its keys in snake_case
/// then never matches, while one that names them in camelCase breaks with a plain
/// `JSONDecoder`. Accepting both names works with either decoder.
struct FlexibleCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int? = nil

    init(_ name: String) {
        stringValue = name
    }

    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue: Int) {
        nil
    }
}

extension KeyedDecodingContainer where Key == FlexibleCodingKey {
    /// Decodes the value stored under the first of `names` that is present.
    /// Throws `keyNotFound` for the first name when none is present.
    func decode<T: Decodable>(_ type: T.Type, forFirstOf names: [String]) throws -> T {
        if let value = try decodeIfPresent(type, forFirstOf: names) {
            return value
        }
        let key = FlexibleCodingKey(names[0])
        throw DecodingError.keyNotFound(key, DecodingError.Context(
            codingPath: codingPath,
            debugDescription: "No value for any of \(names)."
        ))
    }

    /// Decodes the value stored under the first of `names` that is present, or `nil` if none is.
    func decodeIfPresent<T: Decodable>(_ type: T.Type, forFirstOf names: [String]) throws -> T? {
        for name in names {
            let key = FlexibleCodingKey(name)
            if contains(key) {
                return try decodeIfPresent(type, forKey: key)
            }
        }
        return nil
    }
}
