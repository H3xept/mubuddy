import Foundation
import Network
import os

/// The emulated board on TCP `127.0.0.1:8766`: docs/protocol.md section 1 over a byte stream, for the simulator
/// build of the app. One client at a time, as the board takes one phone: a second connection is closed at once, and
/// the app's transport tries again every second. Every line goes through one queue and runs alone, in arrival order,
/// as on the board. A reply goes back on the connection that sent the line; when that connection has closed, the reply
/// is lost and `result` recovers it.
public final class BoardServer: Sendable {
    public static let defaultPort: UInt16 = 8766

    private let board: SimulatorBoard
    private let queue = DispatchQueue(label: "simphone.board")
    private let lines: AsyncStream<(LineReader.Event, NWConnection)>
    private let received: AsyncStream<(LineReader.Event, NWConnection)>.Continuation
    private let client = OSAllocatedUnfairLock<NWConnection?>(initialState: nil)

    public init(board: SimulatorBoard) {
        self.board = board
        (lines, received) = AsyncStream.makeStream()
    }

    /// Opens the listener on 127.0.0.1 and returns once it accepts connections.
    public func start(port: UInt16 = BoardServer.defaultPort) async throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [self] in accept($0) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let pending = OSAllocatedUnfairLock<CheckedContinuation<Void, any Error>?>(initialState: continuation)
            listener.stateUpdateHandler = { state in
                let result: Result<Void, any Error>
                switch state {
                case .ready: result = .success(())
                case .failed(let error), .waiting(let error): result = .failure(error)
                default: return
                }
                pending.withLock { p in
                    defer { p = nil }
                    return p
                }?.resume(with: result)
            }
            listener.start(queue: queue)
        }
        Task { await serve() }
    }

    private func accept(_ connection: NWConnection) {
        let accepted = client.withLock { current in
            guard current == nil else { return false }
            current = connection
            return true
        }
        guard accepted else {
            connection.cancel()
            log("board: refused a second client")
            return
        }
        log("board: client connected")
        connection.start(queue: queue)
        receive(on: connection, reader: LineReader())
    }

    private func receive(on connection: NWConnection, reader: LineReader) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, isComplete, error in
            var reader = reader
            for event in data.map({ reader.feed($0) }) ?? [] {
                received.yield((event, connection))
            }
            guard !isComplete, error == nil else {
                connection.cancel()
                client.withLock { if $0 === connection { $0 = nil } }
                log("board: client disconnected")
                return
            }
            receive(on: connection, reader: reader)
        }
    }

    /// Runs the lines one at a time. The `Board` state lives here alone.
    private func serve() async {
        var state = Board()
        let started = ContinuousClock.now
        for await (event, connection) in lines {
            let begun = ContinuousClock.now
            let line: String
            let reply: String
            switch event {
            case .tooLong:
                line = "(a line over 255 bytes)"
                reply = Board.lineTooLong
            case .line(let text):
                line = text
                switch state.receive(text, uptime: begun - started) {
                case .reply(let text):
                    reply = text
                case .run(let id, let command):
                    var failure: CommandFailure?
                    do throws(CommandFailure) {
                        try await board.run(command)
                    } catch {
                        failure = error
                    }
                    reply = state.finish(id: id, failure: failure)
                    let elapsed = ContinuousClock.now - begun
                    if elapsed > command.replyDeadline {
                        log("board: SLOW: \(line) took \(elapsed), longer than the app waits for its reply (\(command.replyDeadline))")
                    }
                }
            }
            log("board: \(line) -> \(reply) [\(Int((ContinuousClock.now - begun) / .milliseconds(1))) ms]")
            connection.send(content: Data((reply + "\n").utf8), completion: .idempotent)
        }
    }
}

extension BoardCommand {
    /// How long the app waits for the reply: the budget of `runBudget` in BoardKit's `Wire.swift` plus 2 s.
    var replyDeadline: Duration {
        let budget: Duration = switch self {
        case .longpress(_, let ms): .milliseconds(ms) + .seconds(1)
        case .drag(_, _, let ms): ms > 0 ? .milliseconds(ms) + .seconds(1) : .seconds(3)
        // 20 ms per byte of the command, `type ` and the text.
        case .type(let text): .milliseconds(20 * (5 + text.utf8.count)) + .seconds(1)
        default: .seconds(3)
        }
        return budget + .seconds(2)
    }
}
