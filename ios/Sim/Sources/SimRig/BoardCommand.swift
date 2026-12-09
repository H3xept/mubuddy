/// A point in board units: 0 to 32767 across the screen as it shows now, from its top-left corner
/// (docs/protocol.md section 1, "Coordinates").
public struct UnitPoint: Equatable, Sendable {
    public static let maxUnit = 32767

    public var x: Int
    public var y: Int

    public init(x: Int, y: Int) {
        self.x = x
        self.y = y
    }
}

/// A board command that acts on the phone. `ping`, `info` and `result` concern the board itself; `Board` answers them.
public enum BoardCommand: Equatable, Sendable {
    case tap(UnitPoint)
    case longpress(UnitPoint, ms: Int)
    /// `ms` 0 is the firmware's speed-based glide.
    case drag(from: UnitPoint, to: UnitPoint, ms: Int)
    /// The text after the spaces that follow `type`; never empty.
    case type(String)
    case key(KeyCombo)
    case home
    case reset

    /// Parses `<verb> [args]`, a line without its id, as `firmware/src/cmd.c` does.
    /// Throws the firmware's reason: `unknown command`, `usage: ...` or `bad argument`.
    public init(parsing command: String) throws(CommandFailure) {
        let (verb, rest) = splitWord(command[...])
        guard let parsed = try Self.parse(verb: verb, rest: rest) else { throw .unknownCommand }
        self = parsed
    }

    /// Nil when `verb` is not one of these commands. `rest` starts after the single space that follows the verb.
    static func parse(verb: Substring, rest: Substring) throws(CommandFailure) -> BoardCommand? {
        switch verb {
        case "tap":
            let v = try Form.tap.integers(rest)
            return .tap(UnitPoint(x: v[0], y: v[1]))
        case "longpress":
            let v = try Form.longpress.integers(rest)
            return .longpress(UnitPoint(x: v[0], y: v[1]), ms: v[2])
        case "drag":
            let v = try Form.drag.integers(rest)
            return .drag(from: UnitPoint(x: v[0], y: v[1]), to: UnitPoint(x: v[2], y: v[3]), ms: v.count == 5 ? v[4] : 0)
        case "home":
            _ = try Form.home.integers(rest)
            return .home
        case "reset":
            _ = try Form.reset.integers(rest)
            return .reset
        case "type":
            // The board drops every space between `type` and the text.
            let text = rest.drop { $0 == " " }
            guard !text.isEmpty else { throw .usage("type TEXT") }
            return .type(String(text))
        case "key":
            let words = rest.split(separator: " ")
            guard words.count == 1 else { throw .usage("key COMBO (e.g. cmd+space, return, volup)") }
            guard let combo = KeyCombo(words[0]) else { throw .badArgument }
            return .key(combo)
        default:
            return nil
        }
    }

    /// The glide of a `drag` with MS 0 in `firmware/src/actions.c`: one 8 ms report per 245 units of the longer
    /// axis, plus one, at most 250.
    static func glideMilliseconds(from a: UnitPoint, to b: UnitPoint) -> Int {
        let distance = max(abs(b.x - a.x), abs(b.y - a.y))
        return min(distance / 245 + 1, 250) * 8
    }
}

/// Why the board refused or failed a command: the `<reason>` of `<id> err <reason>`, in the firmware's words.
public struct CommandFailure: Error, Equatable, Sendable {
    public var reason: String

    public init(reason: String) {
        self.reason = reason
    }

    static let unknownCommand = CommandFailure(reason: "unknown command")
    static let badArgument = CommandFailure(reason: "bad argument")
    static let unknownId = CommandFailure(reason: "unknown id")

    static func usage(_ synopsis: String) -> CommandFailure {
        CommandFailure(reason: "usage: \(synopsis)")
    }

    /// A `type` that stopped at a character with no US key, after `typed` of `total` bytes.
    static func typed(_ typed: Int, of total: Int) -> CommandFailure {
        CommandFailure(reason: "typed \(typed) of \(total): bad argument")
    }

    /// AXe refused the input. The board's closest reason is a report that Bluetooth refused (errno EIO);
    /// the AXe message goes before it as the detail.
    static func axe(_ message: String) -> CommandFailure {
        let line = message.split(whereSeparator: \.isNewline).joined(separator: " ")
        return CommandFailure(reason: "axe: \(line): report failed (-5)")
    }
}

/// The integer arguments of one verb: its synopsis and a range per argument, as `commands[]` in `firmware/src/cmd.c`.
struct Form {
    static let coordinate = 0...UnitPoint.maxUnit
    static let tap = Form("tap X Y (0-32767)", [coordinate, coordinate])
    static let longpress = Form("longpress X Y MS (X, Y 0-32767; MS 1-60000)", [coordinate, coordinate, 1...60_000])
    static let drag = Form("drag X1 Y1 X2 Y2 [MS] (0-32767; MS 0-10000)",
                           [coordinate, coordinate, coordinate, coordinate, 0...10_000], required: 4)
    static let home = Form("home", [])
    static let reset = Form("reset", [])
    static let ping = Form("ping", [])
    static let info = Form("info", [])
    static let result = Form("result ID", [0...2_147_483_647])

    let synopsis: String
    let ranges: [ClosedRange<Int>]
    let required: Int

    init(_ synopsis: String, _ ranges: [ClosedRange<Int>], required: Int? = nil) {
        self.synopsis = synopsis
        self.ranges = ranges
        self.required = required ?? ranges.count
    }

    /// The space-separated integers of `rest`. A missing, extra, non-decimal or out-of-range one is a usage error.
    func integers(_ rest: Substring) throws(CommandFailure) -> [Int] {
        let words = rest.split(separator: " ")
        guard words.count >= required, words.count <= ranges.count else { throw .usage(synopsis) }
        var values: [Int] = []
        for (word, range) in zip(words, ranges) {
            guard let value = Int(word), range.contains(value) else { throw .usage(synopsis) }
            values.append(value)
        }
        return values
    }
}

/// Splits off the first space-separated word, as `next_word()` in `firmware/src/cmd.c`: the rest starts after the
/// single space that ends the word.
func splitWord(_ text: Substring) -> (word: Substring, rest: Substring) {
    let start = text.drop { $0 == " " }
    let word = start.prefix { $0 != " " }
    return (word, start[word.endIndex...].dropFirst())
}
