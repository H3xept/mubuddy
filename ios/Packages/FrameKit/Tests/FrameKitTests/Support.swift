import Foundation
@testable import FrameKit

let testToken = "secret-token"

/// A clock the test moves by hand.
final class ManualClock: Sendable {
    private let current = Locked(ContinuousClock.now)

    var now: ContinuousClock.Instant {
        current.withLock { $0 }
    }

    func advance(_ duration: Duration) {
        current.withLock { $0 += duration }
    }

    var function: @Sendable () -> ContinuousClock.Instant {
        { self.now }
    }
}

/// Counts encoder runs per call site.
final class Counter: Sendable {
    private let count = Locked(0)

    var value: Int {
        count.withLock { $0 }
    }

    func increment() {
        count.withLock { $0 += 1 }
    }
}

/// JPEG stand-in: the bytes spell out the seq so tests can tell frames apart.
func fakeJPEG(_ seq: Int) -> Data {
    Data("jpeg-\(seq)".utf8)
}

/// Publishes a frame whose encoder returns `fakeJPEG(n)` and counts its runs in `counter`.
@discardableResult
func publish(
    _ store: FrameStore, _ n: Int, width: Int = 590, height: Int = 1280, orientation: FrameOrientation = .up,
    counter: Counter? = nil
) -> UInt64 {
    store.publish(FrameMeta(width: width, height: height, orientation: orientation)) {
        counter?.increment()
        return fakeJPEG(n)
    }
}

/// Parses raw request text with the real parser. Fails the caller's expectation by returning nil.
func parse(_ raw: String) -> HTTPRequest? {
    var parser = HTTPRequestParser()
    if case .request(let request) = parser.feed(Data(raw.utf8)) { return request }
    return nil
}

/// A GET request as a client would send it, with the bearer token unless `token` is nil.
func request(_ target: String, token: String? = testToken) -> HTTPRequest {
    request("GET", target, token: token)
}

/// A request as a client would send it, with the bearer token unless `token` is nil.
func request(_ method: String, _ target: String, token: String? = testToken, body: String = "") -> HTTPRequest {
    var raw = "\(method) \(target) HTTP/1.1\r\nHost: 127.0.0.1\r\n"
    if let token { raw += "Authorization: Bearer \(token)\r\n" }
    if !body.isEmpty { raw += "Content-Length: \(body.utf8.count)\r\n" }
    raw += "\r\n" + body
    return parse(raw)!
}

func makeService(
    store: FrameStore = FrameStore(),
    auth: FrameAuth = .token(testToken),
    now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now },
    config: FrameConfig = FrameConfig(),
    onConfigChange: @escaping @Sendable (FrameConfig) -> Void = { _ in },
    switchLAN: @escaping @Sendable (Bool) async throws -> Void = { _ in }
) -> FrameService {
    FrameService(
        store: store,
        auth: TokenAuthority(auth, now: now),
        config: ConfigController(config, onChange: onConfigChange),
        switchLAN: switchLAN
    )
}

extension Reply {
    var response: HTTPResponse? {
        switch self {
        case .response(let response), .frame(let response): response
        case .stream: nil
        }
    }

    var status: Int? {
        response?.status
    }

    var jsonBody: [String: Any]? {
        response.flatMap { try? JSONSerialization.jsonObject(with: $0.body) as? [String: Any] }
    }
}

/// Polls `condition` every 5 ms until it holds or `timeout` passes.
func eventually(timeout: Duration = .seconds(2), _ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}

/// Reads a frame stream in the background and records its frames and how it ended.
final class StreamLog: Sendable {
    private let state = Locked((frames: [Data](), ended: false, failure: (any Error)?.none))

    init(_ stream: AsyncThrowingStream<Data, any Error>) {
        Task { [state] in
            do {
                for try await frame in stream { state.withLock { $0.frames.append(frame) } }
            } catch {
                state.withLock { $0.failure = error }
            }
            state.withLock { $0.ended = true }
        }
    }

    var frames: [Data] { state.withLock { $0.frames } }
    var ended: Bool { state.withLock { $0.ended } }
    var failure: (any Error)? { state.withLock { $0.failure } }
}
