import AgentKit
import BoardKit
import UIKit

/// Runs the steps that `ActionPlanner.steps(for:)` makes of an agent action.
@MainActor
struct ActionRunner {
    let session: BoardSession

    /// Runs the steps of one action in order and stops at the first step that is not `ok`.
    /// Throws `PhoneError` when no later action can work either: the board is not connected, or the phone does not
    /// take its reports.
    func run(_ steps: [PlanStep]) async throws -> ActionResult {
        for step in steps {
            let result = try await run(step)
            guard result == .ok else { return result }
        }
        return .ok
    }

    private func run(_ step: PlanStep) async throws -> ActionResult {
        switch step {
        case .command(let line):
            do {
                _ = try await session.send(line)
                return .ok
            } catch {
                return try Self.result(of: error)
            }
        case .pause(let milliseconds):
            do {
                try await Task.sleep(for: .milliseconds(milliseconds))
                return .ok
            } catch {
                // Only cancellation ends a sleep early. The steps before it ran.
                return try Self.result(of: .cancelled)
            }
        case .paste(let text):
            // iOS can refuse a write from the background. The `key cmd+v` that follows would then paste the
            // user's own clipboard into the app in front.
            let before = UIPasteboard.general.changeCount
            UIPasteboard.general.string = text
            return UIPasteboard.general.changeCount == before ? .failed("iOS refused the pasteboard write") : .ok
        }
    }

    /// The table "Errors" of the BoardKit README: an error that says what happened to the command is `failed`;
    /// an error after which the command may have run is `unknown`. A `cancelled` command may have been in flight.
    private static func result(of error: BoardError) throws -> ActionResult {
        switch error {
        case .notConnected, .board(.notReady, _):
            throw PhoneError(error.description)
        case .invalidCommand, .notRun, .board:
            return .failed(error.description)
        case .outcomeUnknown, .protocolError, .cancelled:
            return .unknown(error.description)
        }
    }
}
