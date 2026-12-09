import AgentKit
import Testing

@testable import SimRig

/// The reply of a fresh board to one line, running any command with the outcome `failure`.
private func reply(_ line: String, failure: CommandFailure? = nil) -> String {
    var board = Board()
    return reply(&board, line, failure: failure)
}

private func reply(_ board: inout Board, _ line: String, failure: CommandFailure? = nil) -> String {
    switch board.receive(line, uptime: .milliseconds(1234)) {
    case .reply(let text): text
    case .run(let id, _): board.finish(id: id, failure: failure)
    }
}

struct ActionPlannerLineTests {
    /// The actions of `ActionPlannerTests`; the rig must take every command line they expand to.
    static let actions: [AgentAction] = [
        .tap(x: 0, y: 1000), .tap(x: 500, y: 500), .longpress(x: 500, y: 0, ms: 800),
        .drag(x1: 500, y1: 800, x2: 500, y2: 200, ms: 400), .swipe(.up), .swipe(.down), .swipe(.left), .swipe(.right),
        .key(combo: "cmd+space"), .home,
        .type(text: "Hello, world! 42"), .type(text: "a\tb  "), .type(text: "  hi there"), .type(text: " "),
        .type(text: String(repeating: "a", count: 200) + " " + String(repeating: "b", count: 199) + String(repeating: "c", count: 50)),
        .type(text: "\nfirst\nsecond\n\n third\n"), .type(text: "On my way 🚗"),
        .openApp(name: "App Store"), .openApp(name: "微信"),
    ]

    @Test(arguments: actions)
    func parsesEveryCommandLine(action: AgentAction) throws {
        let lines = ActionPlanner.steps(for: action).compactMap { step -> String? in
            if case .command(let line) = step { line } else { nil }
        }
        #expect(!lines.isEmpty)
        for line in lines {
            _ = try BoardCommand(parsing: line)
            var board = Board()
            guard case .run = board.receive("7 " + line, uptime: .zero) else {
                Issue.record("not run: \(line)")
                continue
            }
        }
    }

    @Test func parsesTheValues() throws {
        #expect(try BoardCommand(parsing: "tap 16384 16384") == .tap(UnitPoint(x: 16384, y: 16384)))
        #expect(try BoardCommand(parsing: "longpress 16384 0 800") == .longpress(UnitPoint(x: 16384, y: 0), ms: 800))
        #expect(try BoardCommand(parsing: "drag 16384 26214 16384 6553 400")
            == .drag(from: UnitPoint(x: 16384, y: 26214), to: UnitPoint(x: 16384, y: 6553), ms: 400))
        #expect(try BoardCommand(parsing: "drag 1  2 3 4") == .drag(from: UnitPoint(x: 1, y: 2), to: UnitPoint(x: 3, y: 4), ms: 0))
        #expect(try BoardCommand(parsing: "key cmd+space") == .key(KeyCombo(modifiers: .cmd, usage: 0x2C)))
        #expect(try BoardCommand(parsing: "type a\tb  ") == .type("a\tb  "))
        #expect(try BoardCommand(parsing: "type    hi there") == .type("hi there"))
        #expect(try BoardCommand(parsing: "home") == .home)
    }
}

struct ErrorTextTests {
    @Test(arguments: [
        ("5 tap 1", "5 err usage: tap X Y (0-32767)"),
        ("5 tap 1 32768", "5 err usage: tap X Y (0-32767)"),
        ("5 tap 1 2 3", "5 err usage: tap X Y (0-32767)"),
        ("5 tap x 2", "5 err usage: tap X Y (0-32767)"),
        ("5 longpress 1 2 0", "5 err usage: longpress X Y MS (X, Y 0-32767; MS 1-60000)"),
        ("5 longpress 1 2 60001", "5 err usage: longpress X Y MS (X, Y 0-32767; MS 1-60000)"),
        ("5 drag 1 2 3", "5 err usage: drag X1 Y1 X2 Y2 [MS] (0-32767; MS 0-10000)"),
        ("5 drag 1 2 3 4 10001", "5 err usage: drag X1 Y1 X2 Y2 [MS] (0-32767; MS 0-10000)"),
        ("5 type", "5 err usage: type TEXT"),
        ("5 type    ", "5 err usage: type TEXT"),
        ("5 key", "5 err usage: key COMBO (e.g. cmd+space, return, volup)"),
        ("5 key cmd+a b", "5 err usage: key COMBO (e.g. cmd+space, return, volup)"),
        ("5 key cmd+", "5 err bad argument"),
        ("5 key cmd", "5 err bad argument"),
        ("5 key cmd+shift", "5 err bad argument"),
        ("5 key foo", "5 err bad argument"),
        ("5 key a+cmd", "5 err bad argument"),
        ("5 key cmd+é", "5 err bad argument"),
        // A media key is a consumer usage, which AXe cannot send.
        ("5 key volup", "5 err bad argument"),
        ("5 home 1", "5 err usage: home"),
        ("5 reset now", "5 err usage: reset"),
        ("5 ping 1", "5 err usage: ping"),
        ("5 result", "5 err usage: result ID"),
        ("5 result -1", "5 err usage: result ID"),
        ("5 result 99", "5 err unknown id"),
        ("5 press", "5 err unknown command"),
        ("5 flick 1 2 3 4", "5 err unknown command"),
        ("5 TAP 1 2", "5 err unknown command"),
        ("ping", "? err usage: <id> <verb> [args]"),
        ("x ping", "? err usage: <id> <verb> [args]"),
        ("-1 ping", "? err usage: <id> <verb> [args]"),
        ("2147483648 ping", "? err usage: <id> <verb> [args]"),
        ("5", "? err usage: <id> <verb> [args]"),
        ("   ", "? err usage: <id> <verb> [args]"),
    ])
    func givesTheFirmwareText(line: String, expected: String) {
        #expect(reply(line) == expected)
    }

    @Test func reportsHowFarATypeGot() {
        let (steps, failure) = typingSteps("ab\tcé!")
        #expect(steps == [.text("ab"), .tab, .text("c")])
        #expect(failure == CommandFailure(reason: "typed 4 of 7: bad argument"))
        #expect(reply("9 type   ab\tcé!", failure: failure) == "9 err typed 4 of 7: bad argument")
    }

    @Test func typesTabsAsKeys() {
        #expect(typingSteps("a\tb  ") == ([.text("a"), .tab, .text("b  ")], nil))
        #expect(typingSteps("\t\tx").steps == [.tab, .tab, .text("x")])
        #expect(typingSteps("Hello, world! ~`\"'\\").steps == [.text("Hello, world! ~`\"'\\")])
    }
}

struct BoardTests {
    @Test func answersPingAndInfo() {
        #expect(reply("5 ping") == "5 ok")
        #expect(reply("  42   info") == "42 ok fw=sim ptr=abs ready=1 buttons=0 bonds=1 pair=0 up=1234")
    }

    @Test func resultReturnsTheNewestStoredReply() {
        var board = Board()
        #expect(reply(&board, "5 tap 1 2") == "5 ok")
        #expect(reply(&board, "6 tap 1") == "6 err usage: tap X Y (0-32767)")
        #expect(reply(&board, "6 home", failure: .axe("no")) == "6 err axe: no: report failed (-5)")
        #expect(reply(&board, "7 result 5") == "7 ok ok")
        #expect(reply(&board, "8 result 7") == "8 ok ok ok")
        #expect(reply(&board, "9 result 6") == "9 ok err axe: no: report failed (-5)")
        // A reply without an id takes no slot.
        #expect(reply(&board, "x ping") == "? err usage: <id> <verb> [args]")
        #expect(reply(&board, "10 result 404") == "10 err unknown id")
    }

    @Test func ringKeepsTheLastEightReplies() {
        var board = Board()
        _ = reply(&board, "1 ping")
        for id in 2...8 {
            _ = reply(&board, "\(id) ping")
        }
        #expect(reply(&board, "9 result 1") == "9 ok ok")
        // That result took a slot, so 1 is gone now.
        #expect(reply(&board, "10 result 1") == "10 err unknown id")
    }

    @Test func storesAtMost127Bytes() {
        var board = Board()
        let long = String(repeating: "x", count: 200)
        _ = reply(&board, "1 home", failure: CommandFailure(reason: long))
        #expect(reply(&board, "2 result 1") == "2 ok " + String(("err " + long).prefix(127)))
    }
}

struct LineReaderTests {
    @Test func splitsLinesLikeTheFirmware() {
        var reader = LineReader()
        #expect(reader.feed("1 pi".utf8) == [])
        #expect(reader.feed("ng\r\n\n\r\n2 home\n".utf8) == [.line("1 ping"), .line("2 home")])
        let max = String(repeating: "a", count: 255)
        #expect(reader.feed((max + "\n").utf8) == [.line(max)])
    }

    @Test func theFlushLineDropsAPartialLine() {
        var reader = LineReader()
        #expect(reader.feed("12 tap 1".utf8) == [])
        #expect(reader.feed((String(repeating: " ", count: 256) + "\n13 ping\n").utf8) == [.tooLong, .line("13 ping")])
    }
}

struct GeometryTests {
    let screen = Screen(width: 402, height: 874, scale: 3)

    @Test func mapsUnitsToPointsCornerToCorner() {
        #expect(screen.point(UnitPoint(x: 0, y: 0)) == (0, 0))
        #expect(screen.point(UnitPoint(x: 32767, y: 32767)) == (402, 874))
        let middle = screen.point(UnitPoint(x: 16384, y: 16384))
        #expect(abs(middle.x - 201) < 0.01 && abs(middle.y - 437) < 0.02)
    }

    @Test func streamsFramesAtTheCaptureSize() {
        #expect(abs(screen.streamScale(maxEdge: 1280) * 874 * 3 - 1280) < 0.001)
        #expect(Screen(width: 320, height: 568, scale: 2).streamScale(maxEdge: 2560) == 1)
    }

    @Test func glidesAtTheFirmwareSpeed() {
        let a = UnitPoint(x: 16384, y: 26214)
        #expect(BoardCommand.glideMilliseconds(from: a, to: a) == 8)
        #expect(BoardCommand.glideMilliseconds(from: a, to: UnitPoint(x: 16384, y: 26214 - 2450)) == 88)
        #expect(BoardCommand.glideMilliseconds(from: UnitPoint(x: 0, y: 0), to: UnitPoint(x: 0, y: 32767)) == 1072)
        #expect(BoardCommand.glideMilliseconds(from: UnitPoint(x: 0, y: 0), to: UnitPoint(x: 32767, y: 32767)) == 1072)
    }
}

struct KeyComboTests {
    @Test(arguments: [
        ("cmd+space", KeyCombo(modifiers: .cmd, usage: 0x2C)),
        ("CMD+A", KeyCombo(modifiers: .cmd, usage: 0x04)),
        ("cmd++", KeyCombo(modifiers: [.cmd, .shift], usage: 0x2E)),
        ("shift+tab", KeyCombo(modifiers: .shift, usage: 0x2B)),
        ("return", KeyCombo(modifiers: [], usage: 0x28)),
        ("ctrl+opt+delete", KeyCombo(modifiers: [.ctrl, .alt], usage: 0x2A)),
        ("gui+v", KeyCombo(modifiers: .cmd, usage: 0x19)),
        ("?", KeyCombo(modifiers: .shift, usage: 0x38)),
        ("1", KeyCombo(modifiers: [], usage: 0x1E)),
        (")", KeyCombo(modifiers: .shift, usage: 0x27)),
    ])
    func parsesTheFirmwareNames(combo: String, expected: KeyCombo) {
        #expect(KeyCombo(combo[...]) == expected)
    }

    @Test func holdsModifiersInAXeOrder() {
        #expect(KeyCombo("cmd+shift+z")?.axeModifiers == [225, 227])
    }
}
