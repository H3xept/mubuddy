import BoardKit
import Foundation
import Observation

/// What the app knows about the board. It owns the only `BoardSession` of the app (BoardKit README, "Use").
@MainActor @Observable
final class BoardModel {
    let session: BoardSession
    private(set) var link = LinkState.searching
    /// Nil while the link is not ready.
    private(set) var status: BoardStatus?
    /// The `fw=` field that `info` reported on this connection. Nil until the reply arrives.
    private(set) var firmware: String?

    init() {
        let key = "boardIdentifier"
        let link = BoardLink(storedIdentifier: UserDefaults.standard.string(forKey: key).flatMap(UUID.init)) { id, _ in
            UserDefaults.standard.set(id.uuidString, forKey: key)
        }
        session = BoardSession(transport: link)
        Task { await watchLink() }
        Task { await watchStatus() }
    }

    private func watchLink() async {
        for await state in session.stateUpdates() {
            link = state
            if state.isReady {
                Task { await readFirmware() }
            } else {
                firmware = nil
            }
        }
    }

    private func watchStatus() async {
        for await value in session.statusUpdates() {
            status = value
        }
    }

    private func readFirmware() async {
        let fields = (try? await session.send("info"))?.split(separator: " ") ?? []
        firmware = fields.first { $0.hasPrefix("fw=") }.map { String($0.dropFirst(3)) }
    }
}
