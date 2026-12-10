import Foundation

/// How one step went, judged from its action and its result. A run log shows it first, so that a reader finds the
/// step where the run went wrong.
public enum StepOutcome: String, CaseIterable, Sendable {
    /// The model said the goal is reached. Only the screenshot proves it.
    case done
    /// The action ran and the screen changed, a `wait` ran, or the user answered the question.
    case ok
    /// The action ran, and the screen stayed as it was.
    case unchanged
    /// The phone refused the action or may not have run it, the model gave up, or the question got no answer.
    case failed
    /// No action: the reply did not parse, or the locator did not find the target.
    case skipped

    /// `action` is the contract name of the step's action (`tap`, `give_up`), nil for a step without an action.
    /// `result` is the step's result as the log holds it.
    public init(action: String?, result: String) {
        guard let action else {
            self = .skipped
            return
        }
        switch action {
        case AgentAction.Kind.done.rawValue:
            self = .done
        case AgentAction.Kind.giveUp.rawValue:
            self = .failed
        case AgentAction.Kind.askUser.rawValue:
            self = result == AgentLoop.noAnswer ? .failed : .ok
        default:
            switch result {
            case ActionResult.ok.text:
                self = .ok
            // A `wait` on a still screen is normal, as in the stuck rule.
            case ActionResult.unchanged.text:
                self = action == AgentAction.Kind.wait.rawValue ? .ok : .unchanged
            default:
                self = .failed
            }
        }
    }

    /// One or two words for a report.
    public var title: String {
        switch self {
        case .done: "Done"
        case .ok: "OK"
        case .unchanged: "No change"
        case .failed: "Failed"
        case .skipped: "No action"
        }
    }
}

/// A point on the screenshot, 0...1000 on each axis, top-left origin.
public struct ScreenPoint: Equatable, Sendable {
    public var x: Int
    public var y: Int
}

/// The directory of one run, as `RunRecorder` wrote it, read back. It reads every version of the log: a run that
/// never finished (the app was ended mid-run) has no `end`, and a log older than `reason` has none.
public struct RunLog: Sendable {
    public struct End: Equatable, Sendable {
        public var isDone: Bool
        /// The `StopReason.code` of a stopped run.
        public var reason: String?
        /// The summary of `done`, or the sentence of the stop reason.
        public var text: String
    }

    public struct Step: Sendable {
        public var index: Int
        /// The file name of the screenshot that the decider saw, in the run directory.
        public var screen: String
        /// `AgentDecision.title`; nil for a step without an action.
        public var title: String?
        /// The contract name of the action; nil for a step without an action.
        public var action: String?
        /// The decision's fields as compact JSON; for a step without an action, what the model replied.
        public var actionText: String
        public var reason: String?
        /// The `target` of a located tap, with the locator's confidence and box (left, top, right, bottom).
        public var target: String?
        public var confidence: Double?
        public var box: [Int]?
        /// Where the touch ended, and for a drag or a swipe where it started.
        public var touchStart: ScreenPoint?
        public var touchEnd: ScreenPoint?
        public var result: String
        public var outcome: StepOutcome
        public var decideSeconds: Double
        public var actSeconds: Double
        /// The step's trace events; empty for a log from before the trace.
        public var trace: [TraceEvent]
    }

    public var directory: URL
    /// When the run started: from the name of an app run directory (`yyyyMMdd-HHmmss-SSS`, local time), which a copy
    /// keeps, else from the creation of the directory.
    public var started: Date?
    /// run.json without the end: the goal, the method, the model names, and what the caller added.
    public var info: [String: String]
    public var end: End?
    public var steps: [Step]
    /// The trace events that no step took, e.g. of a decision that failed or was stopped; empty when there were none.
    public var endTrace: [TraceEvent]

    public var name: String { directory.lastPathComponent }
    public var goal: String { info["goal"] ?? "" }
    /// The time the steps took, without the time spent waiting for the user's answer outside a step.
    public var seconds: Double { steps.reduce(0) { $0 + $1.decideSeconds + $1.actSeconds } }

    /// Reads `run.json` and `steps.jsonl`. A line of `steps.jsonl` that is neither a step nor the `end_trace` is left
    /// out: the app can end in the middle of a write.
    public init(directory: URL) throws {
        self.directory = directory
        started = Self.nameFormat.date(from: directory.lastPathComponent)
            ?? (try? directory.resourceValues(forKeys: [.creationDateKey]).creationDate)
        let run = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appending(path: "run.json")))
        guard var info = run as? [String: String] else { throw RunLogError("run.json is not an object of strings") }
        let end = info.removeValue(forKey: "end")
        let text = info.removeValue(forKey: "text")
        let reason = info.removeValue(forKey: "reason")
        self.info = info
        self.end = end.map { End(isDone: $0 == "done", reason: reason, text: text ?? "") }
        let lines = try String(contentsOf: directory.appending(path: "steps.jsonl"), encoding: .utf8)
        steps = []
        endTrace = []
        for line in lines.split(separator: "\n") {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
                continue
            }
            if let events = object["end_trace"] as? [[String: Any]] {
                endTrace = events.compactMap(TraceEvent.init(logObject:))
            } else if let step = Step(object) {
                steps.append(step)
            }
        }
    }

    /// The run directories under `root`, newest first. A directory without a readable run.json is left out.
    public static func all(in root: URL) -> [RunLog] {
        let directories = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        return directories.compactMap { try? RunLog(directory: $0) }
            .sorted { ($0.started ?? .distantPast, $0.name) > ($1.started ?? .distantPast, $1.name) }
    }

    /// The name that `RunModel` gives a run directory.
    private static var nameFormat: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter
    }
}

public struct RunLogError: Error, CustomStringConvertible {
    public var description: String

    init(_ description: String) {
        self.description = description
    }
}

private extension RunLog.Step {
    /// One line of steps.jsonl; nil when it lacks the step number, the screenshot or the result.
    init?(_ line: [String: Any]) {
        guard let index = line["step"] as? Int, let screen = line["screen"] as? String,
            let result = line["result"] as? String
        else { return nil }
        self.index = index
        self.screen = screen
        self.result = result
        title = line["title"] as? String
        decideSeconds = line["decide_s"] as? Double ?? 0
        actSeconds = line["act_s"] as? Double ?? 0
        trace = (line["trace"] as? [[String: Any]] ?? []).compactMap(TraceEvent.init(logObject:))
        let grounding = line["grounding"] as? [String: Any]
        confidence = grounding?["confidence"] as? Double
        box = (grounding?["box"] as? [Int]).flatMap { $0.count == 4 ? $0 : nil }
        guard let fields = line["action"] as? [String: Any] else {
            // A step without an action keeps the model's reply as a string.
            action = nil
            actionText = line["action"] as? String ?? ""
            outcome = .skipped
            return
        }
        action = fields["action"] as? String
        actionText = compactJSON(fields)
        reason = fields["reason"] as? String
        target = fields["target"] as? String
        outcome = StepOutcome(action: action, result: result)
        (touchStart, touchEnd) = Self.touch(fields)
    }

    /// The touch of a tap, a long press, a drag, or a swipe, as `ActionPlanner` carries it out.
    static func touch(_ fields: [String: Any]) -> (ScreenPoint?, ScreenPoint?) {
        func point(_ x: String, _ y: String) -> ScreenPoint? {
            guard let x = fields[x] as? Int, let y = fields[y] as? Int else { return nil }
            return ScreenPoint(x: x, y: y)
        }
        switch fields["action"] as? String {
        case AgentAction.Kind.tap.rawValue, AgentAction.Kind.longpress.rawValue:
            return (nil, point("x", "y"))
        case AgentAction.Kind.drag.rawValue:
            return (point("x1", "y1"), point("x2", "y2"))
        case AgentAction.Kind.swipe.rawValue:
            guard let direction = (fields["direction"] as? String).flatMap(SwipeDirection.init(rawValue:)),
                case let .drag(x1, y1, x2, y2, _) = ActionPlanner.drag(for: direction)
            else { return (nil, nil) }
            return (ScreenPoint(x: x1, y: y1), ScreenPoint(x: x2, y: y2))
        default:
            return (nil, nil)
        }
    }
}

private extension TraceEvent {
    /// One object of a step's `trace`, as `RunRecorder` flattened it: a JSON number is a number, a JSON string a
    /// label. Nil without a name.
    init?(logObject object: [String: Any]) {
        guard let name = object["name"] as? String else { return nil }
        self.init(name: name, seconds: object["s"] as? Double ?? 0)
        for (key, value) in object where key != "name" && key != "s" {
            if let label = value as? String {
                labels[key] = label
            } else if let number = value as? Double {
                numbers[key] = number
            }
        }
    }
}
