import AgentKit
import Foundation
import FrameKit

/// The agent loop's `Phone` over one simulator, without the app: a `FramePhone` whose frames come from the rig's frame
/// server on a free loopback port, and whose steps run on the same `SimulatorBoard` that the TCP board uses.
public enum SimPhone {
    /// Starts the board and the frame server of simulator `udid`. The server runs as long as the phone exists.
    public static func start(axe: URL, udid: String) async throws -> FramePhone {
        let board = try await SimulatorBoard(axe: axe, udid: udid)
        let server = try await FrameServer.simulator(axe: axe, udid: udid, screen: board.screen, port: 0)
        let steps = SimulatorSteps(board: board, udid: udid, server: server)
        return FramePhone(frames: FrameClient(port: server.port!, token: SimulatorRig.token),
                          noFrames: "no frames from the simulator's capture") { await steps.run($0) }
    }
}

/// The executor of `SimPhone`, with the meaning of the app's `ActionRunner`: a command that the board refused is
/// `failed`, with the board's reason; a pause that cancellation cut short is `unknown`. The in-process board has no
/// link that can go down, so no step throws.
private struct SimulatorSteps {
    let board: SimulatorBoard
    let udid: String
    /// Held here, as the phone holds its executor: the server stops when the last reference goes.
    let server: FrameServer

    func run(_ step: PlanStep) async -> ActionResult {
        switch step {
        case .command(let line):
            do throws(CommandFailure) {
                try await board.run(BoardCommand(parsing: line))
                return .ok
            } catch {
                return .failed(error.reason)
            }
        case .pause(let milliseconds):
            do {
                try await Task.sleep(for: .milliseconds(milliseconds))
                return .ok
            } catch {
                return .unknown("cancelled")
            }
        case .paste(let text):
            do {
                try await simctl(["pbcopy", udid], input: Data(text.utf8))
                return .ok
            } catch {
                return .failed("cannot write the simulator's pasteboard: \(error)")
            }
        }
    }
}
