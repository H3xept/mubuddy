import AgentKit
import BoardKit
import UIKit

/// How the steps of one agent action ended.
enum ActionOutcome: Equatable {
    case ok
    /// The board refused a command or did not run it. The text goes to the model and the log.
    case failed(String)
    /// A command may have run: `outcomeUnknown`, `protocolError`, or `cancelled`. Read the screen before the next action.
    case unknown(String)
    case finished(summary: String)
    case needsUser(question: String)
}

extension ActionOutcome {
    /// The table "Errors" of the BoardKit README: an error that says what happened to the command is `failed`;
    /// an error after which the command may have run is `unknown`. A `cancelled` command may have been in flight.
    init(_ error: BoardError) {
        switch error {
        case .invalidCommand, .notConnected, .notRun, .board:
            self = .failed(error.description)
        case .outcomeUnknown, .protocolError, .cancelled:
            self = .unknown(error.description)
        }
    }
}

/// Runs the steps that `ActionPlanner.steps(for:)` makes of an agent action.
@MainActor
struct ActionRunner {
    let session: BoardSession

    /// Runs the steps of one action in order and stops at the first step that is not `ok`.
    func run(_ steps: [PlanStep]) async -> ActionOutcome {
        for step in steps {
            let outcome = await run(step)
            guard outcome == .ok else { return outcome }
        }
        return .ok
    }

    private func run(_ step: PlanStep) async -> ActionOutcome {
        switch step {
        case .command(let line):
            do {
                _ = try await session.send(line)
                return .ok
            } catch {
                return ActionOutcome(error)
            }
        case .pause(let milliseconds):
            do {
                try await Task.sleep(for: .milliseconds(milliseconds))
                return .ok
            } catch {
                // Only cancellation ends a sleep early. The steps before it ran.
                return ActionOutcome(.cancelled)
            }
        case .paste(let text):
            UIPasteboard.general.string = text
            return .ok
        case .finish(let summary):
            return .finished(summary: summary)
        case .askUser(let question):
            return .needsUser(question: question)
        }
    }
}
