import AgentKit
import FrameKit

/// The phone as the app reaches it: the broadcast's frames show the screen, and the board acts on it.
struct BoardPhone: Phone {
    let frames: FrameClient
    let runner: ActionRunner

    /// The wait after an action. A frame shows a change 0.1 to 0.6 s after the board's reply (docs/simulator.md),
    /// and during an animation frames arrive 0.2 s apart, the interval of the default 5 fps cap. An app that loads
    /// pauses longer: Settings on the rig sent its launch in bursts 0.8 s apart. A quiet time of 1 s waits out such a
    /// pause, so the model sees the loaded screen and Jev does not locate on a layout that is about to shift. The
    /// bound of 3 s is 5 times the latest first frame and ends the wait during a video or a spinner; it is also what an
    /// action that changed nothing costs.
    static let settleBound = Duration.seconds(3)
    static let settleQuiet = Duration.seconds(1)

    func screenshot() async throws -> Screenshot {
        guard let frame = try await framesCall({ try await frames.frame(after: 0, wait: .zero) }) else {
            throw PhoneError("the broadcast has sent no frame yet. Run again in a moment.")
        }
        return Screenshot(jpeg: frame.jpeg, width: frame.width, height: frame.height)
    }

    /// An action that did not run to `ok` returns at once; the next screenshot shows what it did. A `wait` is never
    /// `.unchanged`, and it settles only when the screen changed during it: on a still screen the bound would only
    /// make it longer.
    func perform(_ action: AgentAction) async throws -> ActionResult {
        let before = try await framesCall { try await frames.status().seq }
        let result = try await runner.run(ActionPlanner.steps(for: action))
        guard result == .ok else { return result }
        if case .wait = action {
            if try await framesCall({ try await frames.status().seq }) != before { _ = try await settle(after: before) }
            return .ok
        }
        return try await settle(after: before) == .unchanged ? .unchanged : .ok
    }

    private func settle(after seq: UInt64) async throws -> ScreenChange {
        try await framesCall { try await frames.settle(after: seq, bound: Self.settleBound, quiet: Self.settleQuiet) }
    }

    /// A frame server that does not answer means that the broadcast ended, for example at a phone lock.
    private func framesCall<T>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch let error as FrameAPIError {
            throw PhoneError("the frame server answered \(error.status): \(error.message)")
        } catch {
            throw PhoneError("no frames arrive. \(Hint.startFrames)")
        }
    }
}

/// What the agent needs from outside the app, and how the user brings it back. A simulator build gets both from the
/// simulator rig (docs/simulator.md).
enum Hint {
    #if targetEnvironment(simulator)
    static let noFrames = "No frames from the rig"
    static let startFrames = "Start the rig on the Mac: make sim-serve."
    static let noBoard = "Rig's board not connected"
    static let connectBoard = "It connects by itself within a second of the rig's start."
    #else
    static let noFrames = "Broadcast not running"
    static let startFrames = "On the Home tab, tap the round button, then Start Broadcast."
    static let noBoard = "Board not connected"
    static let connectBoard = "Pair it in Settings › Accessibility › Touch › AssistiveTouch › Devices."
    #endif
}
