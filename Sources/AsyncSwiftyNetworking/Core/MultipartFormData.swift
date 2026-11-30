import Foundation

/// Helper class to build multipart/form-data request bodies.
public final class MultipartFormData {

    public struct FileData {
        public let data: Data
        public let name: String
        public let fileName: String
        public let mimeType: String

        public init(data: Data, name: String, fileName: String, mimeType: String) {
            self.data = data
            self.name = name
            self.fileName = fileName
            self.mimeType = mimeType
        }
    }

    private let boundary: String
    private var bodyData = Data()

    public init(boundary: String = UUID().uuidString) {
        self.boundary = boundary
    }

    public var contentType: String {
        return "multipart/form-data; boundary=\(boundary)"
    }

    // MARK: - Add Fields

    /// Adds a text field to the form data.
    public func addTextField(name: String, value: String) {
        bodyData.append("--\(boundary)\r\n")
        bodyData.append("Content-Disposition: form-data; name=\"\(Self.escaped(name))\"\r\n\r\n")
        bodyData.append("\(value)\r\n")
    }

    /// Adds a file to the form data.
    public func addFile(_ file: FileData) {
        bodyData.append("--\(boundary)\r\n")
        let disposition = "form-data; name=\"\(Self.escaped(file.name))\"; filename=\"\(Self.escaped(file.fileName))\""
        bodyData.append("Content-Disposition: \(disposition)\r\n")
        bodyData.append("Content-Type: \(Self.headerValue(file.mimeType))\r\n\r\n")
        bodyData.append(file.data)
        bodyData.append("\r\n")
    }

    /// Adds multiple files to the form data.
    public func addFiles(_ files: [FileData]) {
        files.forEach { addFile($0) }
    }

    // MARK: - Escaping

    /// Escapes a field or file name for a quoted `Content-Disposition` parameter, the way
    /// browsers do (WHATWG HTML): `"` becomes `%22`, CR `%0D` and LF `%0A`. Without this, a
    /// user-supplied file name could end the quoted value and inject headers or whole parts.
    static func escaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\"", with: "%22")
            .replacingOccurrences(of: "\r", with: "%0D")
            .replacingOccurrences(of: "\n", with: "%0A")
    }

    /// Removes line breaks from a header value, so it can't start a new header line.
    static func headerValue(_ value: String) -> String {
        value.components(separatedBy: CharacterSet.newlines).joined()
    }

    /// Finalizes and returns the body data.
    public func finalize() -> Data {
        var finalData = bodyData
        finalData.append("--\(boundary)--\r\n")
        return finalData
    }
}

// MARK: - Data Extension

private extension Data {
    mutating func append(_ string: String) {
        append(Data(string.utf8))
    }
}
