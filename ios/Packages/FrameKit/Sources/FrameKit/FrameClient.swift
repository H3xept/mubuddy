import Foundation

/// An answer from the frame API with a status outside 200 to 299, and the text of its `{"error": ...}` body.
public struct FrameAPIError: Error, Equatable, Sendable {
    public let status: Int
    public let message: String

    public init(status: Int, message: String) {
        self.status = status
        self.message = message
    }

    fileprivate init(status: Int, body: Data) {
        self.init(status: status, message: (try? JSONDecoder().decode([String: String].self, from: body))?["error"] ?? "")
    }
}

/// A JPEG from `/frame.jpg` with the values of its `X-Frame-*` headers.
public struct JPEGFrame: Sendable, Equatable {
    public var seq: UInt64
    /// Time from the capture to the answer, as the server measured it.
    public var ageMs: Int
    public var width: Int
    public var height: Int
    public var jpeg: Data

    public init(seq: UInt64, ageMs: Int, width: Int, height: Int, jpeg: Data) {
        self.seq = seq
        self.ageMs = ageMs
        self.width = width
        self.height = height
        self.jpeg = jpeg
    }

    /// Throws `URLError(.cannotParseResponse)` when a header is missing or is not a number.
    fileprivate init(jpeg: Data, response: HTTPURLResponse) throws {
        func header<T: LosslessStringConvertible>(_ name: String) throws -> T {
            guard let value = response.value(forHTTPHeaderField: "X-Frame-\(name)").flatMap(T.init) else {
                throw URLError(.cannotParseResponse)
            }
            return value
        }
        try self.init(seq: header("Seq"), ageMs: header("Age-Ms"), width: header("Width"), height: header("Height"), jpeg: jpeg)
    }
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

    /// The latest frame as a JPEG. Throws a `503` error while the broadcast has no frame yet.
    public func frame() async throws -> Data {
        try await send("GET", "/frame.jpg")
    }

    /// The long poll: the first frame with a seq above `seq`, or nil when none arrives within `wait`.
    /// The server answers with the latest frame, so frames that arrived before the call count too.
    /// `wait` is rounded up to whole milliseconds and must not exceed `maxWait`; the server rejects a longer one with `400`.
    /// `frame(after: 0, wait: .zero)` returns the latest frame with its headers, or nil before the first frame.
    public func frame(after seq: UInt64, wait: Duration) async throws -> JPEGFrame? {
        let (jpeg, response) = try await exchange("GET", "/frame.jpg?after=\(seq)&wait=\(wait.roundedUpMilliseconds)")
        return response.statusCode == 204 ? nil : try JPEGFrame(jpeg: jpeg, response: response)
    }

    /// The longest `wait` that the server accepts in one long poll.
    public static let maxWait = Duration.milliseconds(FrameService.maxWaitMs)

    /// The frames of `/stream` as JPEGs, at most `fps` per second. The call opens the connection.
    /// A reader that is slower than the stream gets the newest frame and skips the ones in between.
    /// URLSession holds a part shorter than 512 bytes until more bytes arrive; a JPEG from the encoder is longer.
    /// The sequence ends when the server closes the stream. It throws `FrameAPIError` when the server rejects the
    /// request and `URLError` when the connection fails. The connection closes when the reader stops.
    public func stream(fps: Int = 5) -> AsyncThrowingStream<Data, any Error> {
        var request = request("GET", "/stream?fps=\(fps)")
        // The server sends nothing while the screen does not change, so silence is not a failure.
        request.timeoutInterval = StreamParts.silenceLimit
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { frames in
            let session = URLSession(configuration: .ephemeral, delegate: StreamParts(frames), delegateQueue: nil)
            session.dataTask(with: request).resume()
            // The session holds its delegate until it is invalidated.
            frames.onTermination = { _ in session.invalidateAndCancel() }
        }
    }

    private func decode<T: Decodable>(_ body: Data) throws -> T {
        try JSONDecoder().decode(T.self, from: body)
    }

    private func request(_ method: String, _ target: String, body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: URL(string: target, relativeTo: base)!)
        request.httpMethod = method
        request.httpBody = body
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private func send(_ method: String, _ target: String, body: Data? = nil) async throws -> Data {
        try await exchange(method, target, body: body).body
    }

    /// Throws `FrameAPIError` for a status outside 200 to 299.
    private func exchange(_ method: String, _ target: String, body: Data? = nil) async throws -> (body: Data, response: HTTPURLResponse) {
        let (data, response) = try await Self.session.data(for: request(method, target, body: body))
        let http = response as! HTTPURLResponse
        guard (200..<300).contains(http.statusCode) else { throw FrameAPIError(status: http.statusCode, body: data) }
        return (data, http)
    }
}

private extension Duration {
    var roundedUpMilliseconds: Int64 {
        let (seconds, attoseconds) = components
        let attosecondsPerMillisecond: Int64 = 1_000_000_000_000_000
        return seconds * 1000 + (attoseconds + attosecondsPerMillisecond - 1) / attosecondsPerMillisecond
    }
}

/// Turns one `/stream` response into frames. URLSession splits a `multipart/x-mixed-replace` body itself:
/// it reports each part as a new response and then delivers that part's bytes.
///
/// `@unchecked Sendable`: URLSession calls a delegate on one serial queue, and nothing else reads the state.
private final class StreamParts: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let silenceLimit: TimeInterval = 24 * 60 * 60

    private let frames: AsyncThrowingStream<Data, any Error>.Continuation
    private var status = 200
    /// The `Content-Length` of the part that arrives now.
    private var expected = 0
    private var part = Data()

    init(_ frames: AsyncThrowingStream<Data, any Error>.Continuation) {
        self.frames = frames
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        status = (response as! HTTPURLResponse).statusCode
        expected = Int(response.expectedContentLength)
        part = Data()
        return .allow
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        // Most parts arrive in one piece; that piece becomes the frame without a copy.
        if part.isEmpty { part = data } else { part.append(data) }
        // An error answer is not multipart: its body is the reason, and `didCompleteWithError` reports it.
        guard (200..<300).contains(status), part.count >= expected else { return }
        frames.yield(part)
        part = Data()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        frames.finish(throwing: (200..<300).contains(status) ? error : FrameAPIError(status: status, body: part))
    }
}
