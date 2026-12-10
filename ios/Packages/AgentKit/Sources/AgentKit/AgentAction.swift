import Foundation

/// One action from the model, as defined in docs/protocol.md section 3.
/// Coordinates are integers from 0 to 1000 on the screenshot, top-left origin.
public enum AgentAction: Equatable, Sendable {
    case tap(x: Int, y: Int)
    case longpress(x: Int, y: Int, ms: Int)
    case drag(x1: Int, y1: Int, x2: Int, y2: Int, ms: Int)
    /// One finger across the middle of the screen; `ActionPlanner.drag(for:)` gives the drag.
    case swipe(SwipeDirection)
    /// Swipes in `direction` until a line of the screen shows `text`, at most `ActionLimits.findSwipes` times. The
    /// decider expands it into swipes, so the phone never gets it.
    case find(text: String, direction: SwipeDirection)
    case type(text: String)
    case key(combo: String)
    case home
    case openApp(name: String)
    case wait(ms: Int)
    case done(summary: String)
    case askUser(question: String)
    case giveUp(reason: String)

    /// The `action` value in the JSON object.
    public var name: String { kind.rawValue }

    /// Every `action` value the contract defines, in contract order.
    public static let names = Kind.allCases.map(\.rawValue)

    /// An action without its fields. The raw values are the contract's `action` names, and `ActionParser` switches
    /// over the cases, so a new action cannot get a name without a parser for it.
    enum Kind: String, CaseIterable {
        case tap, longpress, drag, swipe, find, type, key, home
        case openApp = "open_app"
        case wait, done
        case askUser = "ask_user"
        case giveUp = "give_up"
    }

    var kind: Kind {
        switch self {
        case .tap: .tap
        case .longpress: .longpress
        case .drag: .drag
        case .swipe: .swipe
        case .find: .find
        case .type: .type
        case .key: .key
        case .home: .home
        case .openApp: .openApp
        case .wait: .wait
        case .done: .done
        case .askUser: .askUser
        case .giveUp: .giveUp
        }
    }
}

/// The direction of the finger in a `swipe`: `up` shows what is below.
public enum SwipeDirection: String, CaseIterable, Sendable {
    case up, down, left, right
}

/// What a `Locator` answered for the `target` of a tap or a long press.
public struct Grounding: Equatable, Sendable {
    /// The sentence the model wrote, e.g. `the Wi-Fi row`.
    public var target: String
    /// How sure the locator is that the target is on the screen, 0...1.
    public var confidence: Double
    /// Left, top, right, bottom, 0...1000 on the screenshot; nil when the locator gives a point only.
    public var box: [Int]?

    public init(target: String, confidence: Double, box: [Int]?) {
        self.target = target
        self.confidence = confidence
        self.box = box
    }
}

/// A parsed model reply: the action plus the optional `reason` the run log stores, and the `plan` and `note` that
/// `AgentLoop` keeps in its `RunMemory`.
public struct AgentDecision: Equatable, Sendable {
    public var action: AgentAction
    public var reason: String?
    /// Set when the model named a `target` and a `Locator` found the tap point.
    public var grounding: Grounding?
    /// The model's plan for the rest of the run; nil keeps the plan it wrote before.
    public var plan: String?
    /// A fact for a later step.
    public var note: String?

    public init(
        action: AgentAction, reason: String? = nil, grounding: Grounding? = nil, plan: String? = nil,
        note: String? = nil
    ) {
        self.action = action
        self.reason = reason
        self.grounding = grounding
        self.plan = plan
        self.note = note
    }

    /// A short sentence for the UI, e.g. `Tap "the Wi-Fi row"`, `Open Settings`, `Swipe up`, `Wait 1.5 s`.
    /// Targets and texts stay whole, so the UI limits the lines; a line break shows as `⏎`, so the title is one line.
    public var title: String {
        func q(_ s: String) -> String {
            "\"" + s.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: "⏎") + "\""
        }
        switch action {
        case let .tap(x, y): return grounding.map { "Tap \(q($0.target))" } ?? "Tap at \(x), \(y)"
        case let .longpress(x, y, _): return grounding.map { "Long press \(q($0.target))" } ?? "Long press at \(x), \(y)"
        case let .drag(x1, y1, x2, y2, _):
            let dx = x2 - x1, dy = y2 - y1
            if abs(dy) >= abs(dx) { return dy < 0 ? "Drag up" : "Drag down" }
            return dx < 0 ? "Drag left" : "Drag right"
        case let .swipe(direction): return "Swipe \(direction.rawValue)"
        case let .find(text, _): return "Find \(q(text))"
        case let .type(text): return "Type \(q(text))"
        case let .key(combo): return "Press \(combo)"
        case .home: return "Go home"
        case let .openApp(name): return "Open \(name)"
        case let .wait(ms): return "Wait \(String(format: "%g", Double(ms) / 1000)) s"
        case .done: return "Done"
        case let .askUser(question): return "Ask \(q(question))"
        case .giveUp: return "Give up"
        }
    }

    /// The decision as a compact contract JSON object with sorted keys, so `action` comes first.
    /// Defaults are written out (`ms` is always present). With a grounding it writes `target` instead of `x` and `y`,
    /// as the model wrote it. Used for history lines and the stuck rule, so it leaves out `plan` and `note`: the
    /// prompt shows them on their own, and a new note does not make an action another one.
    public var jsonText: String {
        var object = fields
        if grounding != nil {
            object["x"] = nil
            object["y"] = nil
        }
        object["plan"] = nil
        object["note"] = nil
        return compactJSON(object)
    }

    /// Every field of the decision: the contract fields, `target` when grounded, `reason`, `plan` and `note`. The
    /// `reason` of `give_up` is its contract field, which replaces the decision's own.
    var fields: [String: Any] {
        var object: [String: Any] = ["action": action.name]
        object["target"] = grounding?.target
        object["reason"] = reason
        object["plan"] = plan
        object["note"] = note
        switch action {
        case let .tap(x, y):
            object["x"] = x
            object["y"] = y
        case let .longpress(x, y, ms):
            object["x"] = x
            object["y"] = y
            object["ms"] = ms
        case let .drag(x1, y1, x2, y2, ms):
            object["x1"] = x1
            object["y1"] = y1
            object["x2"] = x2
            object["y2"] = y2
            object["ms"] = ms
        case let .swipe(direction):
            object["direction"] = direction.rawValue
        case let .find(text, direction):
            object["text"] = text
            object["direction"] = direction.rawValue
        case let .type(text):
            object["text"] = text
        case let .key(combo):
            object["combo"] = combo
        case .home:
            break
        case let .openApp(name):
            object["name"] = name
        case let .wait(ms):
            object["ms"] = ms
        case let .done(summary):
            object["summary"] = summary
        case let .askUser(question):
            object["question"] = question
        case let .giveUp(reason):
            object["reason"] = reason
        }
        return object
    }
}

/// `object` as compact JSON with sorted keys. It holds only strings, finite numbers, arrays and dictionaries,
/// so serialization cannot fail.
func compactJSON(_ object: [String: Any]) -> String {
    let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    return String(decoding: data, as: UTF8.self)
}

/// Value ranges from docs/protocol.md section 3. The parser and the prompt both read these.
public enum ActionLimits {
    public static let coordinate = 0...1000
    public static let longpressMs = 300...5000
    public static let longpressDefaultMs = 800
    public static let dragMs = 100...5000
    public static let dragDefaultMs = 400
    public static let waitMs = 100...10000
    /// `type.text` length in Swift `Character`s (grapheme clusters).
    public static let textLength = 1...500
    /// `find.text` length in characters: one line of the screen.
    public static let findTextLength = 1...80
    /// The most swipes of one `find`.
    public static let findSwipes = 6
    /// How many further actions a reply's `then` holds.
    public static let thenCount = 1...3
    /// A board line holds at most 255 bytes; `key ` takes 4 of them.
    public static let maxComboBytes = 251
}
