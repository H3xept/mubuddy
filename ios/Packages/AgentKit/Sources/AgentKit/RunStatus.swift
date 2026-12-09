/// What a run is doing, in the few words that the Dynamic Island, the Lock Screen and a notification have room for.
/// The app builds one from each change of the run; the Live Activity shows it and a notification takes its title.
public struct RunStatus: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        /// The agent takes a screenshot, decides, or acts.
        case thinking
        /// The last step gave no action, or its action failed or changed nothing. The run goes on, and a stuck end
        /// follows after 3 such steps in a row.
        case trouble
        /// The agent waits for the user's answer.
        case asking
        /// Stop was pressed; no further action reaches the phone.
        case stopping
        case done
        /// The run ended without reaching the goal: stuck, gave up, unanswered, out of steps, or an error.
        case failed
        /// The user stopped the run.
        case stopped
    }

    /// The most a `detail` holds. ActivityKit allows 4 KB for the whole state, and the Lock Screen shows 2 lines.
    static let detailLimit = 200

    public var kind: Kind
    /// The step the run is on, 1-based; after the end, the steps it took.
    public var step: Int
    /// One or two words: "Thinking", "Stuck", "Done".
    public var title: String
    /// One sentence, or empty: the last action, the setback, the question, the summary, or the reason.
    public var detail: String

    public init(kind: Kind, step: Int, title: String, detail: String = "") {
        self.kind = kind
        self.step = step
        self.title = title
        self.detail = Self.sentence(detail)
    }

    /// True while the run waits for the user or has ended for a reason the user did not give: the moments that
    /// deserve an alert when the user is not in the app.
    public var needsUser: Bool {
        switch kind {
        case .asking, .done, .failed: true
        case .thinking, .trouble, .stopping, .stopped: false
        }
    }

    /// The first step, before any screenshot.
    public static let started = RunStatus(kind: .thinking, step: 1, title: "Thinking")

    /// The status for the step after `record`: trouble when `record` was a setback, else thinking, with the action
    /// that `record` took.
    public static func after(_ record: StepRecord) -> RunStatus {
        let next = record.index + 1
        switch record.decision {
        case .skip:
            return RunStatus(kind: .trouble, step: next, title: "No action", detail: record.result)
        case let .act(decision):
            switch decision.action {
            case .wait:
                return RunStatus(kind: .thinking, step: next, title: "Thinking", detail: decision.title)
            case .askUser:
                return RunStatus(kind: .thinking, step: next, title: "Thinking", detail: record.result)
            default:
                break
            }
            if record.result == ActionResult.unchanged.text {
                return RunStatus(kind: .trouble, step: next, title: "No change", detail: "\(decision.title): the screen did not change")
            }
            if record.result.hasPrefix(ActionResult.failed("").text) {
                return RunStatus(kind: .trouble, step: next, title: "Action failed", detail: "\(decision.title): \(record.result)")
            }
            return RunStatus(kind: .thinking, step: next, title: "Thinking", detail: decision.title)
        }
    }

    public static func asking(_ question: String, step: Int) -> RunStatus {
        RunStatus(kind: .asking, step: step, title: "Question", detail: question)
    }

    public static func stopping(step: Int) -> RunStatus {
        RunStatus(kind: .stopping, step: step, title: "Stopping")
    }

    /// The status after the end of a run of `steps` steps.
    public static func ended(_ end: RunEnd, steps: Int) -> RunStatus {
        switch end {
        case let .done(summary):
            return RunStatus(kind: .done, step: steps, title: "Done", detail: summary)
        case let .stopped(reason):
            switch reason {
            case .cancelled:
                return RunStatus(kind: .stopped, step: steps, title: "Stopped")
            case let .stuck(why):
                return RunStatus(kind: .failed, step: steps, title: "Stuck", detail: why)
            case let .gaveUp(why):
                return RunStatus(kind: .failed, step: steps, title: "Gave up", detail: why)
            case let .unanswered(question):
                return RunStatus(kind: .failed, step: steps, title: "No answer", detail: question)
            case .stepLimit:
                return RunStatus(kind: .failed, step: steps, title: "Out of steps", detail: reason.text)
            case let .phone(message):
                return RunStatus(kind: .failed, step: steps, title: "Phone error", detail: message)
            case let .model(message):
                return RunStatus(kind: .failed, step: steps, title: "Model error", detail: message)
            }
        }
    }

    /// Capitalized, on one line, and at most `detailLimit` characters.
    private static func sentence(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        let capital = line.prefix(1).uppercased() + line.dropFirst()
        return capital.count > detailLimit ? capital.prefix(detailLimit - 1) + "…" : capital
    }
}
