import Testing

@testable import AgentKit

struct ActionParserTests {
    @Test(arguments: [
        (#"{"action": "tap", "x": 512, "y": 88}"#, AgentAction.tap(x: 512, y: 88)),
        (#"{"action": "longpress", "x": 0, "y": 1000, "ms": 1200}"#, .longpress(x: 0, y: 1000, ms: 1200)),
        (#"{"action": "drag", "x1": 500, "y1": 800, "x2": 500, "y2": 200, "ms": 300}"#,
         .drag(x1: 500, y1: 800, x2: 500, y2: 200, ms: 300)),
        (#"{"action": "swipe", "direction": "up"}"#, .swipe(.up)),
        (#"{"action": "swipe", "direction": "left"}"#, .swipe(.left)),
        (#"{"action": "type", "text": "hello world"}"#, .type(text: "hello world")),
        (#"{"action": "key", "combo": "cmd+space"}"#, .key(combo: "cmd+space")),
        (#"{"action": "home"}"#, .home),
        (#"{"action": "open_app", "name": "Settings"}"#, .openApp(name: "Settings")),
        (#"{"action": "wait", "ms": 1500}"#, .wait(ms: 1500)),
        (#"{"action": "find", "text": "About", "direction": "down"}"#, .find(text: "About", direction: .down)),
        (#"{"action": "find", "text": "Wi-Fi Calling"}"#, .find(text: "Wi-Fi Calling", direction: .up)),
        (#"{"action": "done", "summary": "Wi-Fi is on."}"#, .done(summary: "Wi-Fi is on.")),
        (#"{"action": "ask_user", "question": "Which network?"}"#, .askUser(question: "Which network?")),
        (#"{"action": "give_up", "reason": "This phone has no Camera app."}"#,
         .giveUp(reason: "This phone has no Camera app.")),
    ])
    func parsesEachAction(json: String, expected: AgentAction) throws {
        #expect(try ActionParser.parse(json) == AgentDecision(action: expected))
    }

    @Test func parsesReason() throws {
        let decision = try ActionParser.parse(#"{"action": "tap", "x": 512, "y": 88, "reason": "Open the Wi-Fi row"}"#)
        #expect(decision == AgentDecision(action: .tap(x: 512, y: 88), reason: "Open the Wi-Fi row"))
    }

    /// `give_up` has its own `reason`, but it carries `plan` and `note` as every other action does.
    @Test(arguments: [
        (#"{"action": "home", "plan": "1. Open Amazon\n2. Search", "note": "Order 112-7"}"#, AgentAction.home),
        (#"{"action": "give_up", "reason": "No app", "plan": "1. Open Amazon\n2. Search", "note": "Order 112-7"}"#,
         .giveUp(reason: "No app")),
    ])
    func parsesPlanAndNote(json: String, action: AgentAction) throws {
        #expect(try ActionParser.parse(json)
            == AgentDecision(action: action, plan: "1. Open Amazon\n2. Search", note: "Order 112-7"))
    }

    @Test func aNullPlanOrNoteIsAbsent() throws {
        #expect(try ActionParser.parse(#"{"action": "home", "plan": null, "note": null}"#)
            == AgentDecision(action: .home))
    }

    /// Two models wrote the plan of their first step as a list, and the step was lost to a parse error.
    @Test func aPlanWrittenAsAListBecomesOneLineEach() throws {
        #expect(try ActionParser.parse(#"{"action": "home", "plan": ["Open Amazon", "Search"]}"#)
            == AgentDecision(action: .home, plan: "Open Amazon\nSearch"))
        #expect(throws: ActionParseError.wrongType(
            field: "plan", expected: "a string or a list of strings", got: "a list that holds an integer")
        ) { try ActionParser.parse(#"{"action": "home", "plan": ["Open Amazon", 2]}"#) }
    }

    /// The prompt shows the plan and the notes on their own, so a history line would only repeat them.
    @Test func planAndNoteStayOutOfTheHistoryLine() {
        let decision = AgentDecision(action: .tap(x: 1, y: 2), plan: "1. Tap", note: "Total 12 €")
        #expect(decision.jsonText == #"{"action":"tap","x":1,"y":2}"#)
    }

    func target(_ reply: String) throws -> String? {
        try ActionParser.target(in: ActionParser.firstJSONObject(in: reply))
    }

    @Test func typeTakesAnOptionalTarget() throws {
        #expect(try target(#"{"action": "type", "text": "milk", "target": "the search field"}"#) == "the search field")
        #expect(try target(#"{"action": "type", "text": "milk"}"#) == nil)
        #expect(try target(#"{"action": "type", "text": "milk", "target": null}"#) == nil)
    }

    @Test func typeWithATargetRefusesCoordinates() {
        #expect(throws: ActionParseError.coordinatesInsteadOfTarget(action: "type")) {
            try target(#"{"action": "type", "text": "milk", "target": "the field", "x": 5, "y": 9}"#)
        }
    }

    /// The text before the first line break is what the decider checks before it sends the Return.
    @Test func typeWithATargetRefusesATextThatStartsWithALineBreak() {
        #expect(throws: ActionParseError.lineBreakBeforeTargetText) {
            try target(#"{"action": "type", "text": "\nmilk", "target": "the field"}"#)
        }
    }

    @Test func appliesDefaultsForOptionalMs() throws {
        #expect(try ActionParser.parse(#"{"action": "longpress", "x": 1, "y": 2}"#).action
            == .longpress(x: 1, y: 2, ms: 800))
        #expect(try ActionParser.parse(#"{"action": "drag", "x1": 1, "y1": 2, "x2": 3, "y2": 4}"#).action
            == .drag(x1: 1, y1: 2, x2: 3, y2: 4, ms: 400))
        #expect(try ActionParser.parse(#"{"action": "longpress", "x": 1, "y": 2, "ms": null}"#).action
            == .longpress(x: 1, y: 2, ms: 800))
    }

    @Test func acceptsIntegralFloats() throws {
        #expect(try ActionParser.parse(#"{"action": "tap", "x": 512.0, "y": 8e1}"#).action == .tap(x: 512, y: 80))
    }

    @Test func extractsFencedJSON() throws {
        let reply = """
            ```json
            {"action": "home", "reason": "Start from the home screen"}
            ```
            """
        #expect(try ActionParser.parse(reply) == AgentDecision(action: .home, reason: "Start from the home screen"))
    }

    @Test func extractsJSONFromProse() throws {
        let reply = #"Sure. I see the Settings icon, so {I will tap it}: {"action": "tap", "x": 100, "y": 200} Then {"action": "home"}."#
        #expect(try ActionParser.parse(reply).action == .tap(x: 100, y: 200))
    }

    @Test func ignoresBracesInsideStrings() throws {
        let reply = #"{"action": "type", "text": "a } b { \" c"}"#
        #expect(try ActionParser.parse(reply).action == .type(text: #"a } b { " c"#))
    }

    @Test func countsTextLengthInCharacters() throws {
        let text = String(repeating: "é", count: 500)
        #expect(try ActionParser.parse(#"{"action": "type", "text": "\#(text)"}"#).action == .type(text: text))
    }

    /// A lone Return submits a field, and the plan method types text that ends in one: whitespace is text.
    @Test(arguments: [(#"{"action": "type", "text": "\n"}"#, "\n"), (#"{"action": "type", "text": " "}"#, " ")])
    func typesTextThatIsOnlyWhitespace(json: String, text: String) throws {
        #expect(try ActionParser.parse(json).action == .type(text: text))
    }

    @Test(arguments: [
        ("I will tap the Settings icon.", ActionParseError.noJSONObject),
        ("{action: tap, x: 5}", .invalidJSON),
        (#"{"action": "tap" "x": 5, "y": 5}"#, .invalidJSON),
        (#"{"x": 5, "y": 5}"#, .missingField(field: "action", action: nil)),
        (#"{"action": "tap", "x": 5}"#, .missingField(field: "y", action: "tap")),
        (#"{"action": "wait"}"#, .missingField(field: "ms", action: "wait")),
        (#"{"action": "type"}"#, .missingField(field: "text", action: "type")),
        (#"{"action": 3}"#, .wrongType(field: "action", expected: "a string", got: "an integer")),
        (#"{"action": "tap", "x": "5", "y": 5}"#, .badCoordinate(field: "x", action: "tap", got: #"the string "5""#)),
        (#"{"action": "tap", "x": 5.5, "y": 5}"#, .badCoordinate(field: "x", action: "tap", got: "5.5")),
        (#"{"action": "tap", "x": 5, "y": true}"#, .badCoordinate(field: "y", action: "tap", got: "a boolean")),
        (#"{"action": "tap", "x": 5, "y": null}"#, .badCoordinate(field: "y", action: "tap", got: "null")),
        (#"{"action": "tap", "x": [336, 599]}"#, .badCoordinate(field: "x", action: "tap", got: "an array")),
        (#"{"action": "drag", "x1": [1, 2], "y1": 0, "x2": 0, "y2": 0}"#,
         .badCoordinate(field: "x1", action: "drag", got: "an array")),
        (#"{"action": "type", "text": 42}"#, .wrongType(field: "text", expected: "a string", got: "an integer")),
        (#"{"action": "home", "reason": ["a"]}"#, .wrongType(field: "reason", expected: "a string", got: "an array")),
        (#"{"action": "home", "plan": 3}"#, .wrongType(field: "plan", expected: "a string", got: "an integer")),
        (#"{"action": "home", "note": {"a": 1}}"#, .wrongType(field: "note", expected: "a string", got: "an object")),
        (#"{"action": "tap", "x": 5, "y": 1181}"#, .badCoordinate(field: "y", action: "tap", got: "1181")),
        (#"{"action": "drag", "x1": 0, "y1": -1, "x2": 0, "y2": 0}"#,
         .badCoordinate(field: "y1", action: "drag", got: "-1")),
        (#"{"action": "longpress", "x": 5, "y": 5, "ms": 299}"#,
         .outOfRange(field: "ms", allowed: "an integer from 300 to 5000", got: "299")),
        (#"{"action": "drag", "x1": 0, "y1": 0, "x2": 0, "y2": 0, "ms": 5001}"#,
         .outOfRange(field: "ms", allowed: "an integer from 100 to 5000", got: "5001")),
        (#"{"action": "wait", "ms": 10001}"#,
         .outOfRange(field: "ms", allowed: "an integer from 100 to 10000", got: "10001")),
        (#"{"action": "type", "text": ""}"#, .outOfRange(field: "text", allowed: "1 to 500 characters", got: "0 characters")),
        (#"{"action": "type", "text": "\#(String(repeating: "a", count: 501))"}"#,
         .outOfRange(field: "text", allowed: "1 to 500 characters", got: "501 characters")),
        (#"{"action": "key", "combo": "cmd + space"}"#,
         .outOfRange(field: "combo", allowed: #"one key combo without spaces, like "cmd+space" or "return""#,
                     got: #""cmd + space""#)),
        (#"{"action": "open_app", "name": "  "}"#,
         .outOfRange(field: "name", allowed: "a non-empty string", got: "an empty string")),
        (#"{"action": "open_app", "name": "Maps\nNotes"}"#,
         .outOfRange(field: "name", allowed: "a single line", got: "a line break")),
        (#"{"action": "swipe", "direction": "north"}"#,
         .outOfRange(field: "direction", allowed: #"one of "up", "down", "left", "right""#, got: #""north""#)),
        (#"{"action": "find", "text": " "}"#, .outOfRange(field: "text", allowed: "a non-empty string", got: "an empty string")),
        (#"{"action": "find", "text": "About\nPhone"}"#,
         .outOfRange(field: "text", allowed: "a single line", got: "a line break")),
        (#"{"action": "find", "text": "\#(String(repeating: "a", count: 81))"}"#,
         .outOfRange(field: "text", allowed: "1 to 80 characters", got: "81 characters")),
        (#"{"action": "find", "text": "About", "direction": "left"}"#,
         .outOfRange(field: "direction", allowed: #"one of "up", "down""#, got: #""left""#)),
        (#"{"action": "give_up"}"#, .missingField(field: "reason", action: "give_up")),
        (#"{"action": "scroll", "direction": "up"}"#, .unknownAction("scroll")),
        (#"{"action": "Tap", "x": 5, "y": 5}"#, .unknownAction("Tap")),
    ])
    func rejectsInvalidInput(reply: String, expected: ActionParseError) {
        #expect(throws: expected) { try ActionParser.parse(reply) }
    }

    @Test func errorMessagesTellTheModelWhatToFix() {
        #expect(ActionParseError.outOfRange(field: "x", allowed: "an integer from 0 to 1000", got: "1001").message
            == #"Field "x" must be an integer from 0 to 1000, got 1001."#)
        #expect(ActionParseError.missingField(field: "y", action: "tap").message
            == #"Missing field "y" for action "tap"."#)
        #expect(ActionParseError.unknownAction("scroll").message
            == #"Unknown action "scroll". Use one of: tap, longpress, drag, swipe, find, type, key, home, open_app, wait, done, ask_user, give_up."#)
    }

    /// Models answered `"x": [336, 599]` and pixel values; the error must show the shape that works.
    @Test func coordinateErrorsShowTheRightShape() {
        let array = ActionParseError.badCoordinate(field: "x", action: "tap", got: "an array").message
        #expect(array.contains(#"got an array"#))
        #expect(array.contains(#"{"action": "tap", "x": 336, "y": 599}"#))
        let pixels = ActionParseError.badCoordinate(field: "y2", action: "drag", got: "1181").message
        #expect(pixels.contains("one integer from 0 to 1000, got 1181"))
        #expect(pixels.contains("never pixels"))
        #expect(pixels.contains(#""x1": 500, "y1": 800, "x2": 500, "y2": 300"#))
    }

    @Test(arguments: [
        AgentDecision(action: .tap(x: 1, y: 2), reason: "a \"quoted\" / reason"),
        AgentDecision(action: .longpress(x: 3, y: 4, ms: 900)),
        AgentDecision(action: .drag(x1: 1, y1: 2, x2: 3, y2: 4, ms: 500)),
        AgentDecision(action: .swipe(.down), reason: "See what is above"),
        AgentDecision(action: .find(text: "About", direction: .down)),
        AgentDecision(action: .giveUp(reason: "No Camera app")),
        AgentDecision(action: .type(text: "line\nnext ☕️")),
        AgentDecision(action: .key(combo: "cmd++")),
        AgentDecision(action: .home),
        AgentDecision(action: .openApp(name: "Settings")),
        AgentDecision(action: .wait(ms: 100)),
        AgentDecision(action: .done(summary: "ok")),
        AgentDecision(action: .askUser(question: "Which one?")),
    ])
    func jsonTextIsContractJSON(decision: AgentDecision) throws {
        #expect(decision.jsonText.hasPrefix(#"{"action":""#))
        #expect(try ActionParser.parse(decision.jsonText) == decision)
    }
}
