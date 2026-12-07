import Foundation

/// An answer from the frame API with a status outside 200 to 299, and the text of its `{"error": ...}` body.
public struct FrameAPIError: Error, Equatable, Sendable {
    public let status: Int
    public let message: String
}

/// Calls the frame API (`docs/protocol.md` section 2). The app uses it over 127.0.0.1.
/// A call throws `URLError` when no server listens, which means that no broadcast runs.
public struct FrameClient: Sendable {
    /// Sent as `Authorization: Bearer`. `claim()` needs none.
    public var token: String?
    private let base: URL

    // No cache and no cookies: every answer is live state.
    private static let session = URLSession(configuration: .ephemeral)

    public init(host: String = "127.0.0.1", port: UInt16 = FrameServer.defaultPort, token: String? = nil) {
        base = URL(string: "http://\(host):\(port)")!
        self.token = token
    }

    public func status() async throws -> FrameStatus {
        try await decode(send("GET", "/status"))
    }

    /// Sends every config field and returns the config the server now has.
    public func configure(_ config: FrameConfig) async throws -> FrameConfig {
        try await decode(send("POST", "/config", body: JSONEncoder().encode(config)))
    }

    /// Claims the token of a server that runs with `.claim` auth. Throws a `403` error once the token is taken or the window is over.
    public func claim() async throws -> String {
        struct Claim: Decodable { let token: String }
        return try await (decode(send("POST", "/claim")) as Claim).token
    }

    private func decode<T: Decodable>(_ body: Data) throws -> T {
        try JSONDecoder().decode(T.self, from: body)
    }

    private func send(_ method: String, _ path: String, body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: base.appending(path: path))
        request.httpMethod = method
        request.httpBody = body
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await Self.session.data(for: request)
        let status = (response as! HTTPURLResponse).statusCode
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode([String: String].self, from: data))?["error"] ?? ""
            throw FrameAPIError(status: status, message: message)
        }
        return data
    }
}
