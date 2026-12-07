import Foundation

/// One action from the model, as defined in docs/protocol.md section 3.
/// Coordinates are integers from 0 to 1000 on the screenshot, top-left origin.
public enum AgentAction: Equatable, Sendable {
    case tap(x: Int, y: Int)
    case longpress(x: Int, y: Int, ms: Int)
    case drag(x1: Int, y1: Int, x2: Int, y2: Int, ms: Int)
    case type(text: String)
    case key(combo: String)
    case home
    case openApp(name: String)
    case wait(ms: Int)
    case done(summary: String)
    case askUser(question: String)

    /// The `action` value in the JSON object.
    public var name: String {
        switch self {
        case .tap: "tap"
        case .longpress: "longpress"
        case .drag: "drag"
        case .type: "type"
        case .key: "key"
        case .home: "home"
        case .openApp: "open_app"
        case .wait: "wait"
        case .done: "done"
        case .askUser: "ask_user"
        }
    }

    /// Every `action` value the contract defines, in contract order.
    public static let names = [
        "tap", "longpress", "drag", "type", "key", "home", "open_app", "wait", "done", "ask_user",
    ]
}

/// A parsed model reply: the action plus the optional `reason` the run log stores.
public struct AgentDecision: Equatable, Sendable {
    public var action: AgentAction
    public var reason: String?

    public init(action: AgentAction, reason: String? = nil) {
        self.action = action
        self.reason = reason
    }

    /// The decision as a compact contract JSON object with sorted keys, so `action` comes first.
    /// Defaults are written out (`ms` is always present). Used for history lines and run logs.
    public var jsonText: String {
        var object: [String: Any] = ["action": action.name]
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
        }
        if let reason {
            object["reason"] = reason
        }
        // Only strings and integers go in, so serialization cannot fail.
        let data = try! JSONSerialization.data(
            withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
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
    /// A board line holds at most 255 bytes; `key ` takes 4 of them.
    public static let maxComboBytes = 251
}
