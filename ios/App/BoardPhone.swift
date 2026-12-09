import AgentKit
import BoardKit
import FrameKit

extension FramePhone {
    /// The phone as the app reaches it: the broadcast's frames show the screen, and the board acts on it.
    @MainActor static func board(frames: FrameClient, session: BoardSession) -> FramePhone {
        let runner = ActionRunner(session: session)
        return FramePhone(frames: frames, noFrames: "\(Hint.noFrames). \(Hint.startFrames)") { try await runner.run($0) }
    }
}
