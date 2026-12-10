import Foundation

/// Why a model reply is not a valid action. `message` is written for the model:
/// the loop puts it in the next prompt and asks again.
public enum ActionParseError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The reply has no `{`.
    case noJSONObject
    /// The reply has `{` but no balanced `{...}` that is valid JSON. In the strict scan also: a `{` before the first
    /// valid object is never closed, as in a reply that was cut off.
    case invalidJSON
    /// A required field is absent. `action` is nil when `action` itself is missing.
    case missingField(field: String, action: String?)
    /// A field holds the wrong JSON type, e.g. a string where an integer belongs.
    case wrongType(field: String, expected: String, got: String)
    /// A field holds a value outside its contract range.
    case outOfRange(field: String, allowed: String, got: String)
    /// `action` names no contract action.
    case unknownAction(String)
    /// A `tap`, a `longpress`, or a `type` with `target` gave `x` or `y` where the control method asks for `target`.
    case coordinatesInsteadOfTarget(action: String)
    /// A coordinate of `action` is not one integer from 0 to 1000, e.g. an array or a pixel value.
    case badCoordinate(field: String, action: String, got: String)
    /// A `type` with `target` whose text starts with a line break: no text comes before the Return, so nothing can
    /// show that the typing reached the element before the Return goes out.
    case lineBreakBeforeTargetText
    /// `action`, which ends the run or waits for the user, carries `then`.
    case thenAfterEnd(action: String)
    /// An entry of `then` is an action that `then` does not allow.
    case notAllowedInThen(action: String)
    /// An entry of `then` carries its own `then`.
    case nestedThen
    /// A `type` in `then` without `target` holds a line break: a Return that nothing checked before it submits.
    case returnInThen
    /// Entry `entry` (1-based) of `then` is not valid for `cause`.
    indirect case inThen(entry: Int, cause: ActionParseError)

    public var message: String {
        let actions = AgentAction.names.joined(separator: ", ")
        switch self {
        case .noJSONObject:
            return "No JSON object found. Reply with exactly one JSON object, like "
                + #"{"action": "home"}."#
        case .invalidJSON:
            return "The reply has no valid JSON object. Check the quotes, commas and braces, "
                + "and reply with exactly one JSON object."
        case let .missingField(field, action?):
            return "Missing field \"\(field)\" for action \"\(action)\"."
        case let .missingField(field, nil):
            return "Missing field \"\(field)\". Use one of: \(actions)."
        case let .wrongType(field, expected, got):
            return "Field \"\(field)\" must be \(expected), got \(got)."
        case let .outOfRange(field, allowed, got):
            return "Field \"\(field)\" must be \(allowed), got \(got)."
        case let .unknownAction(name):
            return "Unknown action \"\(name)\". Use one of: \(actions)."
        case let .coordinatesInsteadOfTarget(action):
            let example = action == "type"
                ? #"{"action": "type", "target": "the search field", "text": "milk"}"#
                : #"{"action": "\#(action)", "target": "the Wi-Fi row"}"#
            return "Action \"\(action)\" takes \"target\", not \"x\" and \"y\". Describe the element, like \(example)."
        case .lineBreakBeforeTargetText:
            return #"A "type" with "target" must not start its text with a line break: the text before the "#
                + "line break is what shows that the typing reached the element. To press Return in the field "
                + #"that holds the cursor, leave "target" out, like {"action": "type", "text": "\n"}."#
        case let .thenAfterEnd(action):
            return #"Action "\#(action)" takes no "then": no action follows it in the same reply. Leave "then" out."#
        case let .notAllowedInThen(action):
            let allowed = ActionParser.thenKinds.map(\.rawValue).joined(separator: ", ")
            return #"Action "\#(action)" cannot go into "then", which takes only \#(allowed). Send "\#(action)" "#
                + "as the first action of a later reply."
        case .nestedThen:
            return #"An action inside "then" cannot have its own "then". Put every further action into the one "#
                + #""then" of the reply, at most \#(ActionLimits.thenCount.upperBound)."#
        case .returnInThen:
            return #"A "type" inside "then" may hold a line break only with "target": nothing would check that the "#
                + "text went into the right field before the Return submits it. Type the text without the line "
                + "break, and send the Return in a later reply, once the screenshot shows the text in the field."
        case let .inThen(entry, cause):
            return #"Entry \#(entry) of "then": \#(cause.message)"#
        case let .badCoordinate(field, action, got):
            let c = ActionLimits.coordinate
            let example = action == "drag"
                ? #"{"action": "drag", "x1": 500, "y1": 800, "x2": 500, "y2": 300}"#
                : #"{"action": "\#(action)", "x": 336, "y": 599}"#
            return "Field \"\(field)\" must be one integer from \(c.lowerBound) to \(c.upperBound), got \(got). "
                + "Coordinates are on the \(c.lowerBound) to \(c.upperBound) scale of the screenshot, never pixels, "
                + "and each one is its own field, like \(example)."
        }
    }

    public var description: String { message }
}

/// Turns model text into an `AgentDecision`.
public enum ActionParser {
    /// The actions that `then` takes: each one's outcome can be foreseen from the screenshot, and none ends the run,
    /// waits for the user, or leaves the app.
    static let thenKinds: [AgentAction.Kind] = [.tap, .longpress, .drag, .swipe, .type, .wait, .find]

    /// Parses the first action of a reply in coordinate pointing, after the checks of the whole reply (`reply`).
    /// The text may be a bare object, a ```json fence, or prose around the object.
    /// Unknown extra fields are ignored. A `null` optional field (`ms`, `reason`, `plan`, `note`, `then`) counts as
    /// absent.
    public static func parse(_ text: String) throws(ActionParseError) -> AgentDecision {
        try reply(text, pointing: .coordinates).first.decision
    }

    /// A reply: its first action and the entries of its `then`, each checked with the rules of `pointing` before any
    /// of them goes anywhere. One bad entry makes the whole reply an error that names the entry. An entry's `plan`
    /// and `note` are ignored: the reply's own come from its first action.
    static func reply(_ text: String, pointing: Pointing) throws(ActionParseError) -> Reply {
        let object = try firstJSONObject(in: text, strict: true)
        let first = try action(from: object, pointing: pointing)
        guard let then = object["then"], then != .null else { return Reply(first: first, then: []) }
        switch first.decision.action {
        case .done, .askUser, .giveUp: throw .thenAfterEnd(action: first.decision.action.name)
        default: break
        }
        let count = ActionLimits.thenCount
        let expected = "an array of \(count.lowerBound) to \(count.upperBound) action objects"
        guard case let .array(entries) = then else {
            throw .wrongType(field: "then", expected: expected, got: then.kind)
        }
        if let other = entries.first(where: { if case .object = $0 { false } else { true } }) {
            throw .wrongType(field: "then", expected: expected, got: "an array that holds \(other.kind)")
        }
        guard count.contains(entries.count) else {
            throw .outOfRange(
                field: "then", allowed: "\(count.lowerBound) to \(count.upperBound) actions",
                got: "\(entries.count) actions")
        }
        var planned: [Planned] = []
        for case let (offset, .object(entry)) in entries.enumerated() {
            do throws(ActionParseError) {
                planned.append(try thenEntry(entry, pointing: pointing))
            } catch {
                throw .inThen(entry: offset + 1, cause: error)
            }
        }
        return Reply(first: first, then: planned)
    }

    /// One entry of `then`.
    private static func thenEntry(
        _ object: [String: JSONValue], pointing: Pointing
    ) throws(ActionParseError) -> Planned {
        if let nested = object["then"], nested != .null { throw .nestedThen }
        if case let .string(name)? = object["action"], let kind = AgentAction.Kind(rawValue: name),
            !thenKinds.contains(kind)
        {
            throw .notAllowedInThen(action: name)
        }
        var object = object
        object["plan"] = nil
        object["note"] = nil
        let entry = try action(from: object, pointing: pointing)
        if case let .type(text) = entry.decision.action, entry.target == nil, text.contains(where: \.isNewline) {
            throw .returnInThen
        }
        return entry
    }

    /// One action object with the rules of `pointing`. In target pointing a `tap`, a `longpress` and a `type` with
    /// `target` get placeholder coordinates: every other field is checked before a locator spends a request on it.
    private static func action(
        from object: [String: JSONValue], pointing: Pointing
    ) throws(ActionParseError) -> Planned {
        guard pointing == .target, let target = try target(in: object) else {
            return Planned(decision: try decision(from: object))
        }
        var object = object
        object["x"] = .number(0)
        object["y"] = .number(0)
        return Planned(decision: try decision(from: object), target: target)
    }

    // MARK: Object extraction

    /// Scans for `{`, follows nesting outside JSON strings, and decodes each balanced span
    /// until one is a valid JSON object. A balanced span that is not JSON (e.g. `{this}` in
    /// prose) is skipped as a whole.
    ///
    /// The lenient scan also skips a `{` that is never closed and goes on inside it. The strict scan, for the reply
    /// of `ChatDecider`, throws `.invalidJSON` there instead: in a reply that was cut off after a complete entry of
    /// `then`, that entry would otherwise run as the whole reply.
    static func firstJSONObject(
        in text: String, strict: Bool = false
    ) throws(ActionParseError) -> [String: JSONValue] {
        let bytes = Array(text.utf8)
        let open = UInt8(ascii: "{"), close = UInt8(ascii: "}")
        let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\")
        guard bytes.contains(open) else { throw .noJSONObject }

        var start = 0
        while let begin = bytes[start...].firstIndex(of: open) {
            var depth = 0
            var inString = false
            var escaped = false
            var end: Int?
            for i in begin..<bytes.count {
                let b = bytes[i]
                if inString {
                    if escaped {
                        escaped = false
                    } else if b == backslash {
                        escaped = true
                    } else if b == quote {
                        inString = false
                    }
                } else if b == quote {
                    inString = true
                } else if b == open {
                    depth += 1
                } else if b == close {
                    depth -= 1
                    if depth == 0 {
                        end = i
                        break
                    }
                }
            }
            guard let end else {
                if strict { throw .invalidJSON }
                start = begin + 1
                continue
            }
            if let object = try? JSONDecoder().decode(
                [String: JSONValue].self, from: Data(bytes[begin...end]))
            {
                return object
            }
            start = end + 1
        }
        throw .invalidJSON
    }

    /// The `target` of a `tap`, a `longpress` or a `type`, for a control method where a `Locator` finds the tap
    /// point; nil for every other action and for a `type` without one. It rejects `x` and `y`: a model that sends
    /// coordinates must not get past the locator.
    static func target(in object: [String: JSONValue]) throws(ActionParseError) -> String? {
        guard case let .string(name)? = object["action"] else { return nil }
        switch name {
        case "tap", "longpress":
            break
        case "type":
            guard let target = object["target"], target != .null else { return nil }
            if case let .string(text)? = object["text"], text.first?.isNewline == true {
                throw .lineBreakBeforeTargetText
            }
        default:
            return nil
        }
        guard object["x"] == nil, object["y"] == nil else { throw .coordinatesInsteadOfTarget(action: name) }
        return try Fields(object: object, action: name).nonEmpty("target")
    }

    // MARK: Field validation

    static func decision(from object: [String: JSONValue]) throws(ActionParseError) -> AgentDecision {
        guard let actionValue = object["action"], actionValue != .null else {
            throw .missingField(field: "action", action: nil)
        }
        guard case let .string(name) = actionValue else {
            throw .wrongType(field: "action", expected: "a string", got: actionValue.kind)
        }
        guard let kind = AgentAction.Kind(rawValue: name) else { throw .unknownAction(name) }
        let f = Fields(object: object, action: name)
        let action: AgentAction
        switch kind {
        case .tap:
            action = .tap(x: try f.coordinate("x"), y: try f.coordinate("y"))
        case .longpress:
            action = .longpress(
                x: try f.coordinate("x"), y: try f.coordinate("y"),
                ms: try f.optionalInt("ms", in: ActionLimits.longpressMs)
                    ?? ActionLimits.longpressDefaultMs)
        case .drag:
            action = .drag(
                x1: try f.coordinate("x1"), y1: try f.coordinate("y1"),
                x2: try f.coordinate("x2"), y2: try f.coordinate("y2"),
                ms: try f.optionalInt("ms", in: ActionLimits.dragMs) ?? ActionLimits.dragDefaultMs)
        case .swipe:
            action = .swipe(try f.direction(SwipeDirection.allCases))
        case .find:
            let words = try f.singleLine("text")
            let length = ActionLimits.findTextLength
            guard length.contains(words.count) else {
                throw .outOfRange(
                    field: "text", allowed: "\(length.lowerBound) to \(length.upperBound) characters",
                    got: "\(words.count) characters")
            }
            let direction = object["direction"] == nil || object["direction"] == .null
                ? SwipeDirection.up : try f.direction([.up, .down])
            action = .find(text: words, direction: direction)
        case .type:
            action = .type(text: try f.text("text"))
        case .key:
            action = .key(combo: try f.combo())
        case .home:
            action = .home
        case .openApp:
            action = .openApp(name: try f.singleLine("name"))
        case .wait:
            action = .wait(ms: try f.int("ms", in: ActionLimits.waitMs))
        case .done:
            action = .done(summary: try f.nonEmpty("summary"))
        case .askUser:
            action = .askUser(question: try f.nonEmpty("question"))
        case .giveUp:
            // `reason` is the action's own field here, not the optional one.
            return AgentDecision(
                action: .giveUp(reason: try f.nonEmpty("reason")), plan: try f.optionalLines("plan"),
                note: try f.optionalString("note"))
        }
        return AgentDecision(
            action: action, reason: try f.optionalString("reason"), plan: try f.optionalLines("plan"),
            note: try f.optionalString("note"))
    }

    /// A reply that passed every check: its first action and the entries of its `then`, in order.
    struct Reply: Equatable, Sendable {
        var first: Planned
        var then: [Planned]
    }

    /// One checked action of a reply. With `target`, a `Locator` still has to find the point: the action's `x` and
    /// `y` are placeholders until then.
    struct Planned: Equatable, Sendable {
        var decision: AgentDecision
        var target: String?

        init(decision: AgentDecision, target: String? = nil) {
            self.decision = decision
            self.target = target
        }

        /// The action as compact contract JSON, with `target` instead of the placeholders, as the model wrote it.
        var jsonText: String {
            guard let target else { return decision.jsonText }
            var located = decision
            located.grounding = Grounding(target: target, confidence: 0, box: nil)
            return located.jsonText
        }
    }

    /// The checks of one object's fields; an error names `action`. `PlanReply` checks the plan's fields with them.
    struct Fields {
        let object: [String: JSONValue]
        let action: String

        func value(_ field: String) throws(ActionParseError) -> JSONValue {
            guard let v = object[field] else {
                throw .missingField(field: field, action: action)
            }
            return v
        }

        func coordinate(_ field: String) throws(ActionParseError) -> Int {
            let v = try value(field)
            guard case let .number(d) = v, d.rounded() == d, ActionLimits.coordinate.contains(Int(exactly: d) ?? -1)
            else {
                let got = if case let .number(d) = v { JSONValue.format(d) } else { v.kind }
                throw .badCoordinate(field: field, action: action, got: got)
            }
            return Int(d)
        }

        func int(_ field: String, in range: ClosedRange<Int>) throws(ActionParseError) -> Int {
            let v = try value(field)
            let allowed = "an integer from \(range.lowerBound) to \(range.upperBound)"
            guard case let .number(d) = v, d.rounded() == d else {
                throw .wrongType(field: field, expected: "an integer", got: v.kind)
            }
            guard d >= Double(range.lowerBound), d <= Double(range.upperBound) else {
                throw .outOfRange(field: field, allowed: allowed, got: JSONValue.format(d))
            }
            return Int(d)
        }

        func optionalInt(_ field: String, in range: ClosedRange<Int>) throws(ActionParseError) -> Int? {
            guard let v = object[field], v != .null else { return nil }
            return try int(field, in: range)
        }

        func string(_ field: String) throws(ActionParseError) -> String {
            let v = try value(field)
            guard case let .string(s) = v else {
                throw .wrongType(field: field, expected: "a string", got: v.kind)
            }
            return s
        }

        /// `direction`, one of `allowed`.
        func direction(_ allowed: [SwipeDirection]) throws(ActionParseError) -> SwipeDirection {
            let name = try string("direction")
            guard let direction = SwipeDirection(rawValue: name), allowed.contains(direction) else {
                throw .outOfRange(
                    field: "direction",
                    allowed: "one of " + allowed.map { "\"\($0.rawValue)\"" }.joined(separator: ", "),
                    got: JSONValue.quote(name))
            }
            return direction
        }

        /// Text to type, kept as it is: whitespace counts, because a lone "\n" presses Return to submit a field.
        func text(_ field: String) throws(ActionParseError) -> String {
            let text = try string(field)
            let length = ActionLimits.textLength
            guard length.contains(text.count) else {
                throw .outOfRange(
                    field: field, allowed: "\(length.lowerBound) to \(length.upperBound) characters",
                    got: "\(text.count) characters")
            }
            return text
        }

        /// A string with surrounding whitespace removed that is not empty.
        func nonEmpty(_ field: String) throws(ActionParseError) -> String {
            let s = try string(field).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else {
                throw .outOfRange(field: field, allowed: "a non-empty string", got: "an empty string")
            }
            return s
        }

        /// A non-empty string without line breaks. An app name with a newline would press Return early.
        func singleLine(_ field: String) throws(ActionParseError) -> String {
            let s = try nonEmpty(field)
            guard !s.contains(where: \.isNewline) else {
                throw .outOfRange(field: field, allowed: "a single line", got: "a line break")
            }
            return s
        }

        /// A combo is one board word: printable ASCII without spaces, short enough for one line.
        func combo() throws(ActionParseError) -> String {
            let s = try nonEmpty("combo")
            let oneWord = s.unicodeScalars.allSatisfy { (0x21...0x7E).contains($0.value) }
            guard oneWord, s.utf8.count <= ActionLimits.maxComboBytes else {
                throw .outOfRange(
                    field: "combo",
                    allowed: #"one key combo without spaces, like "cmd+space" or "return""#,
                    got: JSONValue.quote(s))
            }
            return s
        }

        func optionalString(_ field: String) throws(ActionParseError) -> String? {
            guard let v = object[field], v != .null else { return nil }
            return try string(field)
        }

        /// A string, or a list of strings as one line each. Models write a numbered list as a JSON list, however
        /// the prompt asks: two of them answered the first step of a run so, and the step was lost.
        func optionalLines(_ field: String) throws(ActionParseError) -> String? {
            guard case let .array(items)? = object[field] else { return try optionalString(field) }
            var lines: [String] = []
            for item in items {
                guard case let .string(line) = item else {
                    throw .wrongType(
                        field: field, expected: "a string or a list of strings",
                        got: "a list that holds \(item.kind)")
                }
                lines.append(line)
            }
            return lines.joined(separator: "\n")
        }
    }
}

/// A decoded JSON value. Numbers are `Double`; the parser checks integrality itself.
enum JSONValue: Decodable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let d = try? c.decode(Double.self) {
            self = .number(d)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([JSONValue].self) {
            self = .array(a)
        } else {
            self = .object(try c.decode([String: JSONValue].self))
        }
    }

    /// The value's kind as the error messages name it.
    var kind: String {
        switch self {
        case .null: "null"
        case .bool: "a boolean"
        case let .number(d): d.rounded() == d ? "an integer" : "the number \(Self.format(d))"
        case let .string(s): "the string \(Self.quote(s))"
        case .array: "an array"
        case .object: "an object"
        }
    }

    static func format(_ d: Double) -> String {
        d.rounded() == d && abs(d) < 1e15 ? String(Int(d)) : String(d)
    }

    /// Quotes `s` for a message, cut to 40 characters.
    static func quote(_ s: String) -> String {
        s.count > 40 ? "\"\(s.prefix(40))...\"" : "\"\(s)\""
    }
}
