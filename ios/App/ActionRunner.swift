import AgentKit
import BoardKit
import UIKit
import UniformTypeIdentifiers

/// Runs one step that `ActionPlanner.steps(for:)` makes of an agent action: the executor of the app's `FramePhone`.
@MainActor
struct ActionRunner {
    let session: BoardSession

    /// How long a text that the agent pastes stays on the pasteboard.
    static let pasteLifetime: TimeInterval = 60

    /// Throws `PhoneError` when no later action can work either: the board is not connected, or the phone does not
    /// take its reports.
    func run(_ step: PlanStep) async throws -> ActionResult {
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
            // Local only, so Universal Clipboard does not send the text to the user's other devices, and gone after
            // a minute, so it does not stay in place of the user's own clipboard. iOS can refuse a write from the
            // background; the `key cmd+v` that follows would then paste the user's clipboard into the app in front.
            let before = UIPasteboard.general.changeCount
            UIPasteboard.general.setItems(
                [[UTType.utf8PlainText.identifier: text]],
                options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(Self.pasteLifetime)])
            return UIPasteboard.general.changeCount == before ? .failed("iOS refused the pasteboard write") : .ok
        }
    }

    /// The table "Errors" of the BoardKit README: an error that says what happened to the command is `failed`;
    /// an error after which the command may have run is `unknown`. A `cancelled` command may have been in flight.
    /// The two errors that end the run throw the user's hint, as the user reads them.
    private static func result(of error: BoardError) throws -> ActionResult {
        switch error {
        case .notConnected:
            throw PhoneError("\(Hint.noBoard). \(Hint.connectBoard)")
        case .board(.notReady, _):
            throw PhoneError("\(Hint.boardNotReady). \(Hint.readyBoard)")
        case .invalidCommand, .notRun, .board:
            return .failed(error.description)
        case .outcomeUnknown, .protocolError, .cancelled:
            return .unknown(error.description)
        }
    }
}
