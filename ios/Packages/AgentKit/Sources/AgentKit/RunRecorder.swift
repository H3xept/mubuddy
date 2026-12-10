import Foundation

/// Writes the log of one run into one directory:
/// - `run.json`: `info` as it was given, and, once the run ended, `end` (`done` or `stopped`), `text`, and for a
///   stopped run `reason`, the `StopReason.code`.
/// - `steps.jsonl`: one JSON object per step: `step`, `title` (for an action), `action` (the decision's fields,
///   with `x`, `y` and `target` for a located tap and the reply's `plan` and `note`; the raw reply for a skip),
///   `grounding` (`confidence`, `box`), `result`, `decide_s`, `act_s`, and `screen`, the name of its screenshot.
///   A step with trace events has `trace`: one flat object per event, `{"name": ..., "s": ...}` plus each of its
///   numbers and labels, oldest first. The seconds and each number whose key ends in `_s` are rounded to milliseconds.
///   The last line can be `{"end_trace": [...]}` instead: the events that no step took, in the same shape.
/// - `NNN.jpg`: the screenshot that the decider saw at step NNN. With the grounding it is the record of each Box answer.
public struct RunRecorder: Sendable {
    public let directory: URL
    private let info: [String: String]

    /// Creates `directory`. `info` goes into run.json as it is (goal, method, model names; never a key).
    public init(directory: URL, info: [String: String]) throws {
        self.directory = directory
        self.info = info
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(info, to: "run.json")
        try Data().write(to: url("steps.jsonl"))
    }

    /// Appends one line to steps.jsonl and writes NNN.jpg.
    public func record(_ step: StepRecord) throws {
        let screen = String(format: "%03d.jpg", step.index)
        try step.screen.jpeg.write(to: url(screen))
        var line: [String: Any] = [
            "step": step.index, "screen": screen, "result": step.result,
            "decide_s": Self.rounded(step.decideSeconds), "act_s": Self.rounded(step.actSeconds),
        ]
        switch step.decision {
        case let .act(decision):
            line["title"] = decision.title
            line["action"] = decision.fields
            if let grounding = decision.grounding {
                var fields: [String: Any] = ["confidence": grounding.confidence]
                fields["box"] = grounding.box
                line["grounding"] = fields
            }
        case let .skip(entry):
            line["action"] = entry.action
        }
        if !step.trace.isEmpty {
            line["trace"] = step.trace.map(Self.object)
        }
        try append(line)
    }

    /// One trace event as one flat object, which a reader of the log can filter without nesting.
    private static func object(_ event: TraceEvent) -> [String: Any] {
        var object: [String: Any] = event.labels
        for (key, value) in event.numbers {
            object[key] = key.hasSuffix("_s") ? rounded(value) : value
        }
        object["name"] = event.name
        object["s"] = rounded(event.seconds)
        return object
    }

    /// Adds the end to run.json. `trace` holds the events that no step took, e.g. of a decision that failed or was
    /// stopped; when there are any, they go into steps.jsonl as its last line.
    public func finish(_ end: RunEnd, trace: [TraceEvent] = []) throws {
        if !trace.isEmpty {
            try append(["end_trace": trace.map(Self.object)])
        }
        var object: [String: Any] = info
        switch end {
        case let .done(summary):
            object["end"] = "done"
            object["text"] = summary
        case let .stopped(reason):
            object["end"] = "stopped"
            object["text"] = reason.text
            object["reason"] = reason.code
        }
        try write(object, to: "run.json")
    }

    private func append(_ line: [String: Any]) throws {
        let file = try FileHandle(forWritingTo: url("steps.jsonl"))
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: Data((compactJSON(line) + "\n").utf8))
    }

    private func url(_ name: String) -> URL {
        directory.appending(path: name)
    }

    private func write(_ object: [String: Any], to name: String) throws {
        let data = try JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url(name), options: .atomic)
    }

    /// Milliseconds are enough for a log.
    private static func rounded(_ seconds: Double) -> Double {
        (seconds * 1000).rounded() / 1000
    }
}
