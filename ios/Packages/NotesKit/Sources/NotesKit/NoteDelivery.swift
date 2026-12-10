import Foundation

/// A send happens only when the app calls send. No retries, background sync, or redirect forwarding.
public struct NoteDelivery: Sendable {
    public init() {}

    public func request(note: LocalNote, connection: NoteConnection, token: String) throws -> URLRequest {
        var request = URLRequest(url: try connection.endpoint())
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        request.httpBody = try encoder.encode(NotePayload(note: note))
        return request
    }

    public func send(note: LocalNote, connection: NoteConnection, token: String) async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 30
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: NoNoteRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        // Only the status is needed; don't accumulate an unbounded response from a user-configured service.
        let (_, response) = try await session.bytes(for: request(note: note, connection: connection, token: token))
        guard let http = response as? HTTPURLResponse else { throw NoteError.noResponse }
        guard (200..<300).contains(http.statusCode) else { throw NoteError.deliveryFailed(http.statusCode) }
    }
}

private final class NoNoteRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
