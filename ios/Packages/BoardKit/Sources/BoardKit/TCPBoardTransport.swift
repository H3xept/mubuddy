import Foundation
import Network

/// The transport to an emulated board over TCP: a simulator has no Bluetooth, so the simulator build of the app
/// reaches the simulator rig this way. The byte stream is the command protocol of docs/protocol.md section 1.
/// It reports the events of `BoardLink`, so the session runs unchanged. Every Network object stays on a private
/// serial queue.
public final class TCPBoardTransport: BoardTransport, @unchecked Sendable {
    /// The chunk size of `BoardLink` at an ATT MTU of 65, so that the session writes the same chunks.
    static let writeLength = 62
    static let retry = DispatchTimeInterval.seconds(1)
    /// A TCP peer has no `status` characteristic: version 1, HID ready and absolute pointer, one bond (the phone's),
    /// no last id.
    static let status = Data([1, 0b1001, 0, 1, 0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF])

    public let events: AsyncStream<LinkEvent>
    private let sink: AsyncStream<LinkEvent>.Continuation
    private let endpoint: NWEndpoint
    private let queue = DispatchQueue(label: "TCPBoardTransport")

    // Only on `queue`.
    private var connection: NWConnection?
    private var ready = false

    public init(host: String, port: UInt16) {
        (events, sink) = AsyncStream.makeStream()
        endpoint = .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!)
        sink.yield(.state(.connecting))
        queue.async { [self] in connect() }
    }

    deinit {
        connection?.cancel()
        sink.finish()
    }

    /// A write while the link is down is dropped; the state event already failed it.
    public func write(_ chunk: Data) {
        queue.async { [self] in
            guard ready, let connection else { return }
            connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
                guard let self, connection === self.connection else { return }
                sink.yield(error == nil ? .writeAcknowledged : .writeFailed(attCode: nil))
            })
        }
    }

    private func connect() {
        let tcp = NWProtocolTCP.Options()
        // The session writes the next chunk only after the previous one: no reason to hold a small one back.
        tcp.noDelay = true
        let connection = NWConnection(to: endpoint, using: NWParameters(tls: nil, tcp: tcp))
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: self?.attached(connection)
            // `waiting` is a refused connect: Network would retry only when the network path changes.
            case .waiting, .failed: self?.drop(connection)
            default: break
            }
        }
        connection.start(queue: queue)
    }

    private func attached(_ connection: NWConnection) {
        guard connection === self.connection else { return }
        ready = true
        sink.yield(.state(.ready(writeLength: Self.writeLength)))
        sink.yield(.status(Self.status))
        receive(connection)
    }

    private func receive(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self, connection === self.connection else { return }
            if let data, !data.isEmpty {
                sink.yield(.reply(data))
            }
            if isComplete || error != nil {
                drop(connection)
            } else {
                receive(connection)
            }
        }
    }

    /// Closes the connection, reports the link down if it was up, and tries again in a second.
    private func drop(_ connection: NWConnection) {
        guard connection === self.connection else { return }
        connection.cancel()
        self.connection = nil
        if ready {
            ready = false
            sink.yield(.state(.connecting))
        }
        queue.asyncAfter(deadline: .now() + Self.retry) { [weak self] in self?.connect() }
    }
}
