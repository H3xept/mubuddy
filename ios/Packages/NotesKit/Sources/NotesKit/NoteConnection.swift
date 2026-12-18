import Foundation

public struct NoteConnection: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case webhook, shortcut

        public var title: String { self == .webhook ? "URL / webhook" : "iOS Shortcut" }
        public var symbol: String { self == .webhook ? "link" : "square.stack.3d.up" }
    }

    public var id: UUID
    public var name: String
    public var kind: Kind
    /// A webhook URL, or the exact Shortcut name. Authentication is stored separately in Keychain.
    public var destination: String

    public init(id: UUID = UUID(), name: String, kind: Kind, destination: String) {
        self.id = id
        self.name = name
        self.kind = kind
        self.destination = destination
    }

    public func validate() throws {
        switch kind {
        case .webhook: _ = try endpoint()
        case .shortcut:
            guard !destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw NoteError.shortcutNameMissing
            }
        }
    }

    public func endpoint() throws -> URL {
        guard let url = URL(string: destination.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.fragment == nil,
              url.scheme?.lowercased() == "https" || (url.scheme?.lowercased() == "http" && Self.isLocal(host))
        else { throw NoteError.invalidEndpoint }
        return url
    }

    public func shortcutURL(text: String) throws -> URL {
        try validate()
        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "run-shortcut"
        components.queryItems = [
            URLQueryItem(name: "name", value: destination.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "input", value: "text"),
            URLQueryItem(name: "text", value: text),
        ]
        guard let url = components.url, url.absoluteString.utf8.count <= 16_000 else { throw NoteError.shortcutTooLong }
        return url
    }

    private static func isLocal(_ value: String) -> Bool {
        let host = value.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") || host == "::1" { return true }
        let components = host.split(separator: ".", omittingEmptySubsequences: false)
        let bytes = components.compactMap { UInt8($0) }
        if components.count == 4, bytes.count == 4 {
            return bytes[0] == 10 || bytes[0] == 127
                || (bytes[0] == 192 && bytes[1] == 168)
                || (bytes[0] == 172 && (16...31).contains(bytes[1]))
                || (bytes[0] == 169 && bytes[1] == 254)
        }
        // IPv6 unique-local and link-local addresses, not arbitrary names beginning with these letters.
        return host.contains(":") && (host.hasPrefix("fc") || host.hasPrefix("fd")
            || host.hasPrefix("fe8") || host.hasPrefix("fe9") || host.hasPrefix("fea") || host.hasPrefix("feb"))
    }
}

public struct NotePayload: Encodable, Sendable {
    public let version = 1
    public let event = "note.send"
    public let note: LocalNote

    public init(note: LocalNote) { self.note = note }
}
