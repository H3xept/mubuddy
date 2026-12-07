import Foundation

enum Route: String, CaseIterable {
    case status = "/status"
    case frame = "/frame.jpg"
    case stream = "/stream"
    case config = "/config"
    case claim = "/claim"

    var method: String {
        switch self {
        case .status, .frame, .stream: "GET"
        case .config, .claim: "POST"
        }
    }
}

/// What the connection should do with a request.
enum Reply: Sendable {
    /// Send it and close.
    case response(HTTPResponse)
    /// A JPEG response: send it, count it for `fpsOut`, and close.
    case frame(HTTPResponse)
    /// Run an MJPEG stream at no more than `fps` parts per second until the client goes away.
    case stream(fps: Int)
}

/// Maps a parsed request to a reply: routing, auth, and every route except the MJPEG loop itself.
/// Holds no socket state, so tests drive it directly.
struct FrameService: Sendable {
    static let maxWaitMs = 30_000
    static let streamFPSRange = 1...30
    static let defaultStreamFPS = 5

    let store: FrameStore
    let auth: TokenAuthority
    let config: ConfigController
    /// Turns the LAN listener on or off for `POST /config` `{"lan": ...}`.
    let switchLAN: @Sendable (Bool) async throws -> Void

    func respond(to request: HTTPRequest) async -> Reply {
        guard let route = Route(rawValue: request.path) else {
            return .response(.error(404, "not found"))
        }
        guard request.method == route.method else {
            return .response(.error(405, "method not allowed", headers: [("Allow", route.method)]))
        }
        if route != .claim, !auth.authorizes(request) {
            return .response(.error(401, "missing or wrong token", headers: [("WWW-Authenticate", "Bearer")]))
        }
        switch route {
        case .status: return .response(status())
        case .frame: return await frame(request.query)
        case .stream: return stream(request.query)
        case .config: return .response(await updateConfig(request.body))
        case .claim: return .response(claim())
        }
    }

    private struct StatusBody: Encodable {
        let live: Bool
        let seq: UInt64
        let ageMs: Int
        let width: Int
        let height: Int
        let orientation: FrameOrientation
        let fpsIn: Double
        let fpsOut: Double
        let clients: Int
        let lan: Bool
    }

    private func status() -> HTTPResponse {
        let s = store.status()
        return .json(200, StatusBody(
            live: s.live, seq: s.seq, ageMs: s.ageMs, width: s.width, height: s.height, orientation: s.orientation,
            fpsIn: s.fpsIn, fpsOut: s.fpsOut, clients: s.clients, lan: config.current.lan
        ))
    }

    /// Plain `/frame.jpg`, or a long poll when `after` or `wait` is present (`after` defaults to 0, `wait` to 0 ms).
    private func frame(_ query: [String: String]) async -> Reply {
        if query["after"] != nil || query["wait"] != nil {
            guard let after = UInt64(query["after"] ?? "0") else {
                return .response(.error(400, "after must be a frame seq"))
            }
            guard let wait = Int(query["wait"] ?? "0"), (0...Self.maxWaitMs).contains(wait) else {
                return .response(.error(400, "wait must be 0 to 30000"))
            }
            store.clientBegan()
            let arrived = await store.waitForFrame(after: after, timeout: .milliseconds(wait))
            store.clientEnded()
            if !arrived { return .response(HTTPResponse(status: 204)) }
        }
        let encoded: EncodedFrame?
        do {
            encoded = try await store.latestJPEG()
        } catch {
            return .response(.error(500, "JPEG encoding failed"))
        }
        guard let encoded else { return .response(.error(503, "no frame yet")) }
        return .frame(HTTPResponse(status: 200, headers: [
            ("Content-Type", "image/jpeg"),
            ("X-Frame-Seq", "\(encoded.seq)"),
            ("X-Frame-Age-Ms", "\(store.ageMs(of: encoded))"),
            ("X-Frame-Width", "\(encoded.width)"),
            ("X-Frame-Height", "\(encoded.height)"),
        ], body: encoded.jpeg))
    }

    private func stream(_ query: [String: String]) -> Reply {
        guard let raw = query["fps"] else { return .stream(fps: Self.defaultStreamFPS) }
        guard let fps = Int(raw), Self.streamFPSRange.contains(fps) else {
            return .response(.error(400, "fps must be 1 to 30"))
        }
        return .stream(fps: fps)
    }

    private func updateConfig(_ body: Data) async -> HTTPResponse {
        switch await config.apply(body, switchLAN: switchLAN) {
        case .success(let config): .json(200, config)
        case .failure(let error): .error(400, error.message)
        }
    }

    private func claim() -> HTTPResponse {
        guard let token = auth.claim() else { return .error(403, "claim window closed") }
        return .json(200, ["token": token])
    }
}
