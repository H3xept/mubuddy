import Foundation
import Network

public enum FrameServerError: Error, CustomStringConvertible {
    case alreadyStarted
    case notStarted
    case noLANAddress
    case stopped

    public var description: String {
        switch self {
        case .alreadyStarted: "the server is already running"
        case .notStarted: "the server is not running"
        case .noLANAddress: "no Wi-Fi or hotspot address"
        case .stopped: "the server was stopped"
        }
    }
}

/// The frame HTTP server (`docs/protocol.md` section 2). Listens on 127.0.0.1 and, while `lan` is on,
/// also on the LAN address (`LANAddress.ipv4()`: Wi-Fi, otherwise the Personal Hotspot bridge), on the same port.
public final class FrameServer: Sendable {
    /// The port in `docs/protocol.md` section 2.
    public static let defaultPort: UInt16 = 8765

    public struct Options: Sendable {
        /// Port for both listeners. 0 picks a free port; read it from `port` after `start()`.
        public var port: UInt16
        public var auth: FrameAuth
        /// How long after `start()` a claim is accepted, with `.claim` auth.
        public var claimWindow: Duration
        /// Config before the first `POST /config`. With `lan: true`, `start()` also opens the LAN listener.
        public var config: FrameConfig
        /// The address the LAN listener binds to. Defaults to `LANAddress.ipv4()`: Wi-Fi, otherwise the hotspot bridge.
        public var lanAddress: @Sendable () -> String?
        /// The clock for the claim window.
        public var now: @Sendable () -> ContinuousClock.Instant

        public init(
            port: UInt16 = FrameServer.defaultPort,
            auth: FrameAuth,
            claimWindow: Duration = .seconds(10),
            config: FrameConfig = FrameConfig(),
            lanAddress: @escaping @Sendable () -> String? = { LANAddress.ipv4() },
            now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
        ) {
            self.port = port
            self.auth = auth
            self.claimWindow = claimWindow
            self.config = config
            self.lanAddress = lanAddress
            self.now = now
        }
    }

    private struct Connection {
        let task: Task<Void, Never>
        let nw: NWConnection
        let viaLAN: Bool
    }

    private struct State {
        var service: FrameService?
        var loopback: NWListener?
        var lan: NWListener?
        var port: UInt16?
        var connections: [UInt64: Connection] = [:]
        var nextConnectionID: UInt64 = 0
    }

    public let store: FrameStore
    private let options: Options
    private let configController: ConfigController
    private let state = Locked(State())
    private let queue = DispatchQueue(label: "FrameKit.FrameServer")

    /// - Parameter onConfigChange: called after a `POST /config` changes any value, with the full new config.
    ///   It runs on a background thread.
    public init(store: FrameStore, options: Options, onConfigChange: @escaping @Sendable (FrameConfig) -> Void = { _ in }) {
        self.store = store
        self.options = options
        configController = ConfigController(options.config, onChange: onConfigChange)
    }

    deinit {
        stop()
    }

    /// The bound port once `start()` has returned; `nil` while stopped.
    public var port: UInt16? {
        state.withLock { $0.port }
    }

    public var config: FrameConfig {
        configController.current
    }

    /// Opens the loopback listener and returns once it accepts connections. Starts the claim window.
    /// If the config has `lan: true` but the LAN listener cannot open, the server runs with `lan` set to false.
    public func start() async throws {
        let auth = TokenAuthority(options.auth, claimWindow: options.claimWindow, now: options.now)
        let service = FrameService(store: store, auth: auth, config: configController) { [weak self] on in
            guard let self else { throw FrameServerError.stopped }
            try await self.setLAN(on)
        }
        let listener = try makeListener(host: "127.0.0.1", port: options.port, viaLAN: false)
        try state.withLock { s in
            guard s.service == nil else { throw FrameServerError.alreadyStarted }
            s.service = service
            s.loopback = listener
        }
        do {
            try await waitUntilReady(listener)
        } catch {
            stop()
            throw error
        }
        let port = listener.port?.rawValue
        let current = state.withLock { s -> Bool in
            guard s.loopback === listener else { return false }
            s.port = port
            return true
        }
        guard current else { throw FrameServerError.stopped }
        if configController.current.lan {
            do {
                try await setLAN(true)
            } catch {
                configController.update { config in
                    var config = config
                    config.lan = false
                    return config
                }
            }
        }
    }

    /// Closes both listeners and cancels every connection. Long polls and streams end at once.
    public func stop() {
        let (listeners, connections) = state.withLock { s in
            let listeners = [s.loopback, s.lan].compactMap { $0 }
            let connections = Array(s.connections.values)
            s = State()
            return (listeners, connections)
        }
        for listener in listeners {
            listener.cancel()
        }
        for connection in connections {
            connection.task.cancel()
            connection.nw.cancel()
        }
    }

    /// Opens or closes the LAN listener. Closing it also drops the connections that came in through it,
    /// except the one asking (it still gets its `POST /config` response).
    func setLAN(_ on: Bool) async throws {
        guard on else {
            let asking = ConnectionContext.id
            let (listener, connections) = state.withLock { s in
                defer { s.lan = nil }
                return (s.lan, s.connections.filter { $0.value.viaLAN && $0.key != asking }.values)
            }
            listener?.cancel()
            for connection in connections {
                connection.task.cancel()
                connection.nw.cancel()
            }
            return
        }
        let port: UInt16? = try state.withLock { s in
            guard let port = s.port else { throw FrameServerError.notStarted }
            return s.lan == nil ? port : nil
        }
        guard let port else { return }
        guard let address = options.lanAddress() else { throw FrameServerError.noLANAddress }
        let listener = try makeListener(host: address, port: port, viaLAN: true)
        do {
            try await waitUntilReady(listener)
        } catch {
            listener.cancel()
            throw error
        }
        let kept = state.withLock { s -> Bool in
            guard s.port == port, s.lan == nil else { return false }
            s.lan = listener
            return true
        }
        if !kept { listener.cancel() }
    }

    private func makeListener(host: String, port: UInt16, viaLAN: Bool) throws -> NWListener {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let nwPort = port == 0 ? NWEndpoint.Port.any : NWEndpoint.Port(rawValue: port)!
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: nwPort)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else {
                connection.cancel()
                return
            }
            self.accept(connection, viaLAN: viaLAN)
        }
        return listener
    }

    private func waitUntilReady(_ listener: NWListener) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let pending = Locked<CheckedContinuation<Void, any Error>?>(continuation)
            listener.stateUpdateHandler = { state in
                let result: Result<Void, any Error>
                switch state {
                case .ready: result = .success(())
                case .failed(let error), .waiting(let error): result = .failure(error)
                case .cancelled: result = .failure(FrameServerError.stopped)
                default: return
                }
                let waiting = pending.withLock { p in
                    defer { p = nil }
                    return p
                }
                waiting?.resume(with: result)
            }
            listener.start(queue: queue)
        }
    }

    private func accept(_ nw: NWConnection, viaLAN: Bool) {
        nw.start(queue: queue)
        let transport = NWTransport(nw)
        let accepted = state.withLock { s -> Bool in
            guard let service = s.service, !viaLAN || s.lan != nil else { return false }
            s.nextConnectionID += 1
            let id = s.nextConnectionID
            // Created under the lock, so the task's own removal cannot run before this insert.
            let task = Task { [weak self] in
                await ConnectionContext.$id.withValue(id) {
                    await ConnectionHandler(service: service).serve(transport)
                }
                self?.connectionEnded(id)
            }
            s.connections[id] = Connection(task: task, nw: nw, viaLAN: viaLAN)
            return true
        }
        if !accepted { nw.cancel() }
    }

    private func connectionEnded(_ id: UInt64) {
        state.withLock { _ = $0.connections.removeValue(forKey: id) }
    }
}

/// The id of the connection the current task serves, so `setLAN(false)` can spare the connection that asked for it.
enum ConnectionContext {
    @TaskLocal static var id: UInt64?
}
