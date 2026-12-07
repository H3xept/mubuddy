import Foundation

/// A complete response. Every one closes the connection, so the head always carries `Connection: close`.
struct HTTPResponse: Sendable {
    var status: Int
    var headers: [(name: String, value: String)]
    var body: Data

    init(status: Int, headers: [(name: String, value: String)] = [], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    func header(_ name: String) -> String? {
        headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    /// Status line and headers, ending with the blank line. Adds `Content-Length` (except for `204`),
    /// `Cache-Control: no-store` and `Connection: close`.
    var head: Data {
        var text = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
        for (name, value) in headers {
            text += "\(name): \(value)\r\n"
        }
        if status != 204 {
            text += "Content-Length: \(body.count)\r\n"
        }
        text += "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        return Data(text.utf8)
    }

    /// Head and body as separate buffers, so the body is never copied.
    var wireParts: [Data] {
        body.isEmpty ? [head] : [head, body]
    }

    static func json(_ status: Int, _ value: some Encodable, headers: [(name: String, value: String)] = []) -> HTTPResponse {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        // Encoding these plain structs of strings, numbers and bools cannot fail.
        let body = (try? encoder.encode(value)) ?? Data("{}".utf8)
        return HTTPResponse(status: status, headers: [("Content-Type", "application/json")] + headers, body: body)
    }

    /// `{"error": message}`.
    static func error(_ status: Int, _ message: String, headers: [(name: String, value: String)] = []) -> HTTPResponse {
        json(status, ["error": message], headers: headers)
    }

    /// The head of an MJPEG stream. The body runs until the connection closes, so it has no `Content-Length`.
    static let streamHead = Data((
        "HTTP/1.1 200 OK\r\n"
            + "Content-Type: multipart/x-mixed-replace; boundary=frame\r\n"
            + "Cache-Control: no-store\r\n"
            + "Connection: close\r\n\r\n"
    ).utf8)

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 204: "No Content"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 413: "Content Too Large"
        case 431: "Request Header Fields Too Large"
        case 500: "Internal Server Error"
        case 501: "Not Implemented"
        case 503: "Service Unavailable"
        case 505: "HTTP Version Not Supported"
        default: "Status \(status)"
        }
    }
}
