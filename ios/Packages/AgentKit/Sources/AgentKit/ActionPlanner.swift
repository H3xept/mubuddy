/// One step that carries out part of an action on the phone, in order.
public enum PlanStep: Equatable, Sendable {
    /// A board command line without the id and without `\n`, e.g. `tap 16384 2883`.
    /// The runner sends it and waits for the reply.
    case command(String)
    /// The runner sleeps this long before the next step.
    case pause(milliseconds: Int)
    /// The runner writes this text to the pasteboard. It does not send anything to the board:
    /// the planner always follows it with `.command("key cmd+v")`.
    case paste(String)
}

/// Expands an `AgentAction` into board commands per docs/protocol.md sections 1 and 3.
/// `done`, `ask_user` and `give_up` expand to no step: the agent loop handles them and the phone never sees them.
/// `find` expands to no step either: `ChatDecider` turns it into swipes.
public enum ActionPlanner {
    /// The most text bytes one `type` command carries.
    public static let maxTypeChunkBytes = 200

    /// The step that leaves the app in front. `FramePhone` checks the screen after it.
    public static let home = PlanStep.command("home")

    /// A swipe is a drag across the middle of the screen over this length, 0...1000 on the screenshot, and time. On
    /// the rig a drag of 500 up (`drag 16384 26214 16384 9830 400`) scrolled a list by about a page.
    static let swipeLength = 500
    static let swipeMs = 400

    /// The drag of a swipe: centred on the screen, in the finger's direction.
    public static func drag(for direction: SwipeDirection) -> AgentAction {
        let near = 500 - swipeLength / 2, far = 500 + swipeLength / 2
        switch direction {
        case .up: return .drag(x1: 500, y1: far, x2: 500, y2: near, ms: swipeMs)
        case .down: return .drag(x1: 500, y1: near, x2: 500, y2: far, ms: swipeMs)
        case .left: return .drag(x1: far, y1: 500, x2: near, y2: 500, ms: swipeMs)
        case .right: return .drag(x1: near, y1: 500, x2: far, y2: 500, ms: swipeMs)
        }
    }

    public static func steps(for action: AgentAction) -> [PlanStep] {
        let u = boardUnits
        switch action {
        case let .tap(x, y):
            return [.command("tap \(u(x)) \(u(y))")]
        case let .longpress(x, y, ms):
            return [.command("longpress \(u(x)) \(u(y)) \(ms)")]
        case let .drag(x1, y1, x2, y2, ms):
            return [.command("drag \(u(x1)) \(u(y1)) \(u(x2)) \(u(y2)) \(ms)")]
        case let .swipe(direction):
            return steps(for: drag(for: direction))
        case let .type(text):
            return typingSteps(for: text)
        case let .key(combo):
            return [.command("key \(combo)")]
        case .home:
            return [home]
        case let .openApp(name):
            // `FramePhone` reads Spotlight's results between the two.
            return openAppSearch(for: name) + [openTopHit]
        case let .wait(ms):
            return [.pause(milliseconds: ms)]
        case .find, .done, .askUser, .giveUp:
            return []
        }
    }

    /// The first half of `open_app`: Spotlight with `name` typed in its field. Home comes first: on the simulator
    /// `cmd+space` opens Spotlight only from the home screen, and not sooner than 0.6 s after `home`. `FramePhone`
    /// waits for the quiet screen after `home`, so no pause follows.
    ///
    /// `cmd+a` selects what the field holds, so that the name replaces it. On the simulator, Spotlight opened 5 s
    /// after a search for "Maps" still held "Maps", and "Settings" typed then gave "MapsSettings", whose Return
    /// opens a web search. In an empty field the key does nothing.
    public static func openAppSearch(for name: String) -> [PlanStep] {
        [home, .command("key cmd+space"), .pause(milliseconds: 600), .command("key cmd+a")] + typingSteps(for: name)
    }

    /// The second half of `open_app`: the key that opens Spotlight's top hit.
    public static let openTopHit = PlanStep.command("key return")

    /// Maps a screenshot coordinate (0...1000) to board units (0...32767):
    /// `round(v * 32767 / 1000)`, halves rounded up, in exact integer math.
    public static func boardUnits(_ v: Int) -> Int {
        (v * 32767 + 500) / 1000
    }

    /// Typing rules from docs/protocol.md section 3.
    /// - Only printable ASCII, tab and `\n`: each line goes out as `type` commands of at most
    ///   200 bytes; each `\n` becomes `key return`. Every leading space of a chunk becomes
    ///   `key space`, because the board drops spaces after `type `.
    /// - Any other character (including `\r`): the whole text goes through the pasteboard.
    public static func typingSteps(for text: String) -> [PlanStep] {
        let typeable = text.unicodeScalars.allSatisfy {
            $0 == "\n" || $0 == "\t" || (0x20...0x7E).contains($0.value)
        }
        guard typeable else {
            return [.paste(text), .command("key cmd+v")]
        }
        var steps: [PlanStep] = []
        let space = UInt8(ascii: " ")
        for (index, line) in text.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            .enumerated()
        {
            if index > 0 {
                steps.append(.command("key return"))
            }
            var chunkStart = line.startIndex
            while chunkStart < line.endIndex {
                let chunkEnd = line.index(chunkStart, offsetBy: maxTypeChunkBytes, limitedBy: line.endIndex)
                    ?? line.endIndex
                var textStart = chunkStart
                while textStart < chunkEnd, line[textStart] == space {
                    steps.append(.command("key space"))
                    textStart = line.index(after: textStart)
                }
                if textStart < chunkEnd {
                    steps.append(.command("type " + String(decoding: line[textStart..<chunkEnd], as: UTF8.self)))
                }
                chunkStart = chunkEnd
            }
        }
        return steps
    }
}
