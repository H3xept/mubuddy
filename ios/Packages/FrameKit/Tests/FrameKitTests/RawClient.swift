import Foundation
import Network
@testable import FrameKit

/// A plain TCP client that records every byte it receives and whether the server closed the connection.
final class RawClient: Sendable {
    private let connection: NWConnection
    private let state = Locked((received: Data(), peerClosed: false))

    init(host: String = "127.0.0.1", port: UInt16) {
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connection.start(queue: DispatchQueue(label: "RawClient"))
        receiveNext()
    }

    var received: Data { state.withLock { $0.received } }
    var peerClosed: Bool { state.withLock { $0.peerClosed } }

    func send(_ text: String) {
        connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in })
    }

    func close() {
        connection.cancel()
    }

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
            self.state.withLock { s in
                if let data { s.received.append(data) }
                if isComplete || error != nil { s.peerClosed = true }
            }
            if !isComplete && error == nil { self.receiveNext() }
        }
    }
}
