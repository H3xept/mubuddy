import BoardKit
import Foundation
import FrameKit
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
        session = BoardSession(transport: Self.transport())
        Task { await watchLink() }
        Task { await watchStatus() }
    }

    /// A simulator has no Bluetooth: there the board is the simulator rig's emulation on TCP.
    private static func transport() -> any BoardTransport {
        #if targetEnvironment(simulator)
        TCPBoardTransport(host: "127.0.0.1", port: SimulatorRig.boardPort)
        #else
        let key = "boardIdentifier"
        return BoardLink(storedIdentifier: UserDefaults.standard.string(forKey: key).flatMap(UUID.init)) { id, _ in
            UserDefaults.standard.set(id.uuidString, forKey: key)
        }
        #endif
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
