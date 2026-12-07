import Testing

@testable import AgentKit

struct ActionParserTests {
    @Test(arguments: [
        (#"{"action": "tap", "x": 512, "y": 88}"#, AgentAction.tap(x: 512, y: 88)),
        (#"{"action": "longpress", "x": 0, "y": 1000, "ms": 1200}"#, .longpress(x: 0, y: 1000, ms: 1200)),
        (#"{"action": "drag", "x1": 500, "y1": 800, "x2": 500, "y2": 200, "ms": 300}"#,
         .drag(x1: 500, y1: 800, x2: 500, y2: 200, ms: 300)),
        (#"{"action": "type", "text": "hello world"}"#, .type(text: "hello world")),
        (#"{"action": "key", "combo": "cmd+space"}"#, .key(combo: "cmd+space")),
        (#"{"action": "home"}"#, .home),
        (#"{"action": "open_app", "name": "Settings"}"#, .openApp(name: "Settings")),
        (#"{"action": "wait", "ms": 1500}"#, .wait(ms: 1500)),
        (#"{"action": "done", "summary": "Wi-Fi is on."}"#, .done(summary: "Wi-Fi is on.")),
        (#"{"action": "ask_user", "question": "Which network?"}"#, .askUser(question: "Which network?")),
    ])
    func parsesEachAction(json: String, expected: AgentAction) throws {
        #expect(try ActionParser.parse(json) == AgentDecision(action: expected))
    }

    @Test func parsesReason() throws {
        let decision = try ActionParser.parse(#"{"action": "tap", "x": 512, "y": 88, "reason": "Open the Wi-Fi row"}"#)
        #expect(decision == AgentDecision(action: .tap(x: 512, y: 88), reason: "Open the Wi-Fi row"))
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

    @Test(arguments: [
        ("I will tap the Settings icon.", ActionParseError.noJSONObject),
        ("{action: tap, x: 5}", .invalidJSON),
        (#"{"action": "tap" "x": 5, "y": 5}"#, .invalidJSON),
        (#"{"x": 5, "y": 5}"#, .missingField(field: "action", action: nil)),
        (#"{"action": "tap", "x": 5}"#, .missingField(field: "y", action: "tap")),
        (#"{"action": "wait"}"#, .missingField(field: "ms", action: "wait")),
        (#"{"action": "type"}"#, .missingField(field: "text", action: "type")),
        (#"{"action": 3}"#, .wrongType(field: "action", expected: "a string", got: "an integer")),
        (#"{"action": "tap", "x": "5", "y": 5}"#,
         .wrongType(field: "x", expected: "an integer", got: #"the string "5""#)),
        (#"{"action": "tap", "x": 5.5, "y": 5}"#, .wrongType(field: "x", expected: "an integer", got: "the number 5.5")),
        (#"{"action": "tap", "x": 5, "y": true}"#, .wrongType(field: "y", expected: "an integer", got: "a boolean")),
        (#"{"action": "tap", "x": 5, "y": null}"#, .wrongType(field: "y", expected: "an integer", got: "null")),
        (#"{"action": "type", "text": 42}"#, .wrongType(field: "text", expected: "a string", got: "an integer")),
        (#"{"action": "home", "reason": ["a"]}"#, .wrongType(field: "reason", expected: "a string", got: "an array")),
        (#"{"action": "tap", "x": 1001, "y": 5}"#,
         .outOfRange(field: "x", allowed: "an integer from 0 to 1000", got: "1001")),
        (#"{"action": "drag", "x1": 0, "y1": -1, "x2": 0, "y2": 0}"#,
         .outOfRange(field: "y1", allowed: "an integer from 0 to 1000", got: "-1")),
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
        (#"{"action": "swipe", "direction": "up"}"#, .unknownAction("swipe")),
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
        #expect(ActionParseError.unknownAction("swipe").message
            == #"Unknown action "swipe". Use one of: tap, longpress, drag, type, key, home, open_app, wait, done, ask_user."#)
    }

    @Test(arguments: [
        AgentDecision(action: .tap(x: 1, y: 2), reason: "a \"quoted\" / reason"),
        AgentDecision(action: .longpress(x: 3, y: 4, ms: 900)),
        AgentDecision(action: .drag(x1: 1, y1: 2, x2: 3, y2: 4, ms: 500)),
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
