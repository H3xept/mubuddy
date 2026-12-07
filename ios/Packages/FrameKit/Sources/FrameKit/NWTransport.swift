import Foundation
import Network

/// `ByteTransport` over an `NWConnection`. Cancelling the calling task cancels the connection,
/// which completes any pending receive or send with an error.
final class NWTransport: ByteTransport {
    private static let maxReceive = 16 * 1024

    let connection: NWConnection
    private let ended = Locked(false)

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    func receive() async throws -> Data? {
        if ended.withLock({ $0 }) { return nil }
        let connection = connection
        let ended = ended
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, any Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: Self.maxReceive) { data, _, isComplete, error in
                    if isComplete { ended.withLock { $0 = true } }
                    if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    func send(_ parts: [Data]) async throws {
        guard let last = parts.last else { return }
        let connection = connection
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                for part in parts.dropLast() {
                    connection.send(content: part, completion: .contentProcessed { _ in })
                }
                connection.send(content: last, completion: .contentProcessed { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                })
            }
        } onCancel: {
            connection.cancel()
        }
    }

    /// Sends FIN after pending writes, then releases the connection.
    func close() async {
        let connection = connection
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
