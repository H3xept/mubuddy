import Foundation
import Network
import Testing
@testable import BoardKit

@Suite struct TCPTransportTests {
    @Test func commandGetsItsReply() async throws {
        let board = try await EchoBoard()
        defer { board.stop() }
        let session = BoardSession(transport: TCPBoardTransport(host: "127.0.0.1", port: board.port))
        #expect(await link(of: session) { $0.isReady })
        // Longer than one chunk of 62 bytes.
        let command = "type " + String(repeating: "a", count: 150)
        #expect(await outcome(start(session, command)) == .success(command))
    }

    @Test func readyReportsAnAbsolutePointerWithHIDReady() async throws {
        let board = try await EchoBoard()
        defer { board.stop() }
        let session = BoardSession(transport: TCPBoardTransport(host: "127.0.0.1", port: board.port))
        #expect(await link(of: session) { $0.isReady })
        var status: BoardStatus?
        for await value in session.statusUpdates() where value != nil {
            status = value
            break
        }
        #expect(status?.hidReady == true)
        #expect(status?.absolutePointer == true)
    }

    @Test func serverCloseTakesTheLinkDownUntilTheServerComesBack() async throws {
        let board = try await EchoBoard()
        defer { board.stop() }
        let session = BoardSession(transport: TCPBoardTransport(host: "127.0.0.1", port: board.port))
        #expect(await link(of: session) { $0.isReady })
        // The link is ready at the handshake, before the server holds the connection; a reply proves it does.
        #expect(await outcome(start(session, "ping")) == .success("ping"))
        board.stop()
        #expect(await link(of: session) { $0 == .connecting })
        #expect(await outcome(start(session, "ping")) == .failure(.notConnected))
        try await board.start()
        #expect(await link(of: session) { $0.isReady })
        #expect(await outcome(start(session, "info")) == .success("info"))
    }

    @Test func noServerFailsTheCommandUnsent() async throws {
        let board = try await EchoBoard()
        board.stop()
        let session = BoardSession(transport: TCPBoardTransport(host: "127.0.0.1", port: board.port))
        // Long enough for the refused connect.
        try await Task.sleep(for: .milliseconds(300))
        #expect(await outcome(start(session, "ping")) == .failure(.notConnected))
    }
}

/// Waits up to 5 s for a link state that matches.
private func link(of session: BoardSession, _ matches: @escaping @Sendable (LinkState) -> Bool) async -> Bool {
    await withTaskGroup(of: Bool.self) { group in
        group.addTask {
            for await state in session.stateUpdates() where matches(state) {
                return true
            }
            return false
        }
        group.addTask {
            try? await Task.sleep(for: .seconds(5))
            return false
        }
        let first = await group.next() ?? false
        group.cancelAll()
        return first
    }
}

/// A board on a loopback port: it answers every line `<id> <command>` with `<id> ok <command>`.
private final class EchoBoard: @unchecked Sendable {
    private(set) var port: UInt16 = 0
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "EchoBoard")
    /// Only on `queue`.
    private var connections: [NWConnection] = []

    init() async throws {
        try await start()
    }

    /// Listens on a free port, and after `stop()` on the same port again.
    func start() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port) ?? .any)
        listener.newConnectionHandler = { [self] connection in
            connections.append(connection)
            connection.start(queue: queue)
            serve(connection, pending: Data())
        }
        try await withCheckedThrowingContinuation { (started: CheckedContinuation<Void, any Error>) in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    started.resume()
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    started.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        port = listener.port!.rawValue
        self.listener = listener
    }

    /// Closes the listener and every connection.
    func stop() {
        listener?.cancel()
        listener = nil
        queue.sync {
            connections.forEach { $0.cancel() }
            connections = []
        }
    }

    private func serve(_ connection: NWConnection, pending: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [self] data, _, isComplete, error in
            var pending = pending + (data ?? Data())
            while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
                let words = String(decoding: pending[..<newline], as: UTF8.self).split(separator: " ", maxSplits: 1)
                pending = Data(pending[(newline + 1)...])
                if words.count == 2, Int(words[0]) != nil {
                    connection.send(content: Data("\(words[0]) ok \(words[1])\n".utf8), completion: .idempotent)
                }
            }
            if !isComplete, error == nil {
                serve(connection, pending: pending)
            }
        }
    }
}
