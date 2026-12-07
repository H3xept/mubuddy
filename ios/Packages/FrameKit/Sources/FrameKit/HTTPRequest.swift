import Foundation

struct HTTPRequest: Sendable {
    var method: String
    /// The request target as sent, for example `/frame.jpg?after=3&wait=2000`.
    var target: String
    /// The percent-decoded path, without the query.
    var path: String
    /// Decoded query parameters. For a repeated name the first value wins.
    var query: [String: String]
    /// Header values by lowercased name. Repeated headers are joined with `", "`.
    var headers: [String: String]
    var body: Data

    func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

/// Incremental HTTP/1.x request parser. Feed it bytes as they arrive until it returns something other than `needMore`;
/// after that, stop feeding it.
///
/// Limits: the head (request line and headers, including the blank line) may be 8 KB, else `431`;
/// the body 4 KB by `Content-Length`, else `413`. Malformed requests get `400`, a `Transfer-Encoding` `501`,
/// and an HTTP version other than 1.0 or 1.1 `505`.
struct HTTPRequestParser {
    static let maxHeadBytes = 8 * 1024
    static let maxBodyBytes = 4 * 1024
    private static let headEnd = Data("\r\n\r\n".utf8)

    enum Outcome: Sendable {
        case needMore
        case request(HTTPRequest)
        case failure(status: Int)
    }

    private struct Head {
        var request: HTTPRequest
        var bodyStart: Int
        var bodyLength: Int
    }

    private struct Failure: Error {
        let status: Int
    }

    private var buffer = Data()
    /// Bytes already searched for the head terminator, so each search only covers new bytes.
    private var scanned = 0
    private var head: Head?

    mutating func feed(_ bytes: Data) -> Outcome {
        buffer.append(bytes)
        if head == nil {
            let from = buffer.startIndex + max(0, scanned - 3)
            guard let end = buffer.range(of: Self.headEnd, in: from..<buffer.endIndex) else {
                if buffer.count >= Self.maxHeadBytes { return .failure(status: 431) }
                scanned = buffer.count
                return .needMore
            }
            if end.upperBound - buffer.startIndex > Self.maxHeadBytes { return .failure(status: 431) }
            do {
                let (request, bodyLength) = try Self.parseHead(buffer[buffer.startIndex..<end.lowerBound])
                if bodyLength > Self.maxBodyBytes { return .failure(status: 413) }
                head = Head(request: request, bodyStart: end.upperBound, bodyLength: bodyLength)
            } catch {
                return .failure(status: error.status)
            }
        }
        guard let head else { return .needMore }
        guard buffer.endIndex - head.bodyStart >= head.bodyLength else { return .needMore }
        var request = head.request
        request.body = buffer.subdata(in: head.bodyStart..<head.bodyStart + head.bodyLength)
        return .request(request)
    }

    private static func parseHead(_ bytes: Data) throws(Failure) -> (HTTPRequest, bodyLength: Int) {
        guard let text = String(data: bytes, encoding: .utf8) else { throw Failure(status: 400) }
        let lines = text.components(separatedBy: "\r\n")

        let parts = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3 else { throw Failure(status: 400) }
        let method = String(parts[0])
        let target = String(parts[1])
        guard !method.isEmpty, method.allSatisfy(isTokenCharacter), target.hasPrefix("/"),
              target.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value != 0x7F }) else { throw Failure(status: 400) }
        let version = parts[2]
        guard version == "HTTP/1.1" || version == "HTTP/1.0" else {
            let isVersion = version.count == 8 && version.hasPrefix("HTTP/")
                && version.dropFirst(5).enumerated().allSatisfy { index, c in index == 1 ? c == "." : c.isASCII && c.isNumber }
            throw Failure(status: isVersion ? 505 : 400)
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw Failure(status: 400) }
            let name = line[..<colon]
            // An empty name or a name with spaces also rejects obsolete line folding (a line starting with SP or HTAB).
            guard !name.isEmpty, name.allSatisfy(isTokenCharacter) else { throw Failure(status: 400) }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            guard !value.unicodeScalars.contains(where: { $0.value < 0x20 && $0 != "\t" || $0.value == 0x7F }) else {
                throw Failure(status: 400)
            }
            let key = name.lowercased()
            headers[key] = headers[key].map { "\($0), \(value)" } ?? value
        }

        if headers["transfer-encoding"] != nil { throw Failure(status: 501) }
        var bodyLength = 0
        if let raw = headers["content-length"] {
            // Repeated Content-Length headers arrive joined with ", " and must all agree.
            let values = Set(raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
            guard values.count == 1, let value = values.first, !value.isEmpty,
                  value.allSatisfy({ $0.isASCII && $0.isNumber }) else { throw Failure(status: 400) }
            bodyLength = Int(value) ?? Int.max
        }

        let queryStart = target.firstIndex(of: "?")
        guard let path = target[..<(queryStart ?? target.endIndex)].removingPercentEncoding else { throw Failure(status: 400) }
        var query: [String: String] = [:]
        if let queryStart {
            guard let parsed = parseQuery(target[target.index(after: queryStart)...]) else { throw Failure(status: 400) }
            query = parsed
        }
        let request = HTTPRequest(method: method, target: target, path: path, query: query, headers: headers, body: Data())
        return (request, bodyLength)
    }

    /// Parses `a=1&b=x%20y`, with `+` as a space. `nil` on bad percent-encoding.
    static func parseQuery(_ query: Substring) -> [String: String]? {
        var result: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let name = decodeQueryComponent(kv[0]),
                  let value = decodeQueryComponent(kv.count > 1 ? kv[1] : "") else { return nil }
            if result[name] == nil { result[name] = value }
        }
        return result
    }

    private static func decodeQueryComponent(_ component: Substring) -> String? {
        component.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
    }

    /// RFC 9110 `tchar`.
    private static func isTokenCharacter(_ c: Character) -> Bool {
        guard c.isASCII else { return false }
        return c.isLetter || c.isNumber || "!#$%&'*+-.^_`|~".contains(c)
    }
}
