import AgentKit
import Foundation
import FrameKit

/// The agent loop's `Phone` over one simulator, without the app: the frames come from the rig's frame server on a
/// free loopback port, and the steps of an action run on the same `SimulatorBoard` that the TCP board uses.
public struct SimPhone: Phone {
    /// How long `perform` waits for the screen to change and come to rest. A frame shows a change 0.1 to 0.6 s
    /// after AXe confirmed the input, so a wait this long with no new frame means the action changed nothing.
    static let settleBound = Duration.seconds(3)
    /// AXe captures about 4 frames a second while the screen moves, at times 0.5 s apart: a shorter quiet time
    /// than FrameKit's 300 ms default would take a frame in the middle of an animation for the settled one.
    static let settleQuiet = Duration.milliseconds(600)

    private let board: SimulatorBoard
    private let server: FrameServer
    private let frames: FrameClient
    private let udid: String

    /// Starts the board and the frame server of simulator `udid`.
    public static func start(axe: URL, udid: String) async throws -> SimPhone {
        let board = try await SimulatorBoard(axe: axe, udid: udid)
        let server = try await FrameServer.simulator(axe: axe, udid: udid, screen: board.screen, port: 0)
        return SimPhone(board: board, server: server, udid: udid)
    }

    private init(board: SimulatorBoard, server: FrameServer, udid: String) {
        self.board = board
        self.server = server
        frames = FrameClient(port: server.port!, token: FrameServer.simulatorToken)
        self.udid = udid
    }

    public func screenshot() async throws -> Screenshot {
        // The capture's first frame arrives a moment after the start.
        guard let frame = try await frames.frame(after: 0, wait: .seconds(5)) else {
            throw PhoneError("no frame from the simulator")
        }
        return Screenshot(jpeg: frame.jpeg, width: frame.width, height: frame.height)
    }

    /// Runs the steps of `action`, stops at the first one that is not `ok`, then waits until the screen is quiet.
    /// `.unchanged` when no new frame arrived; a `wait` is never unchanged, as a still screen is what it waits for.
    public func perform(_ action: AgentAction) async throws -> ActionResult {
        let before = server.store.seq
        for step in ActionPlanner.steps(for: action) {
            let result = await run(step)
            guard result == .ok else { return result }
        }
        if case .wait = action { return .ok }
        let change = try await frames.settle(after: before, bound: Self.settleBound, quiet: Self.settleQuiet)
        return change == .unchanged ? .unchanged : .ok
    }

    /// The meaning of the app's `ActionRunner`: a command that the board refused is `failed`, with the board's
    /// reason; a pause that cancellation cut short is `unknown`. The in-process board has no link that can go down,
    /// so no step throws.
    private func run(_ step: PlanStep) async -> ActionResult {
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
