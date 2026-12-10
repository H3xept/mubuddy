import Testing

@testable import AgentKit

/// The reply grammar of docs/protocol.md section 3: `then`, and the strict scan of a chat reply.
struct ReplyParserTests {
    func reply(_ text: String, _ pointing: Pointing = .coordinates) throws -> ActionParser.Reply {
        try ActionParser.reply(text, pointing: pointing)
    }

    @Test func thenListsFurtherActionsInOrderAndKeepsOnlyTheirReason() throws {
        let parsed = try reply(#"""
            {"action": "tap", "x": 500, "y": 140, "plan": "1. Search", "note": "Total 12 €", "then": [
              {"action": "type", "text": "milk", "reason": "Type the item", "plan": "ignored", "note": "ignored"},
              {"action": "find", "text": "Organic"},
              {"action": "wait", "ms": 500}]}
            """#)

        #expect(parsed.first.decision == AgentDecision(action: .tap(x: 500, y: 140), plan: "1. Search", note: "Total 12 €"))
        #expect(parsed.then.map(\.decision) == [
            AgentDecision(action: .type(text: "milk"), reason: "Type the item"),
            AgentDecision(action: .find(text: "Organic", direction: .up)),
            AgentDecision(action: .wait(ms: 500)),
        ])
    }

    @Test func aNullThenIsAbsent() throws {
        #expect(try reply(#"{"action": "home", "then": null}"#).then.isEmpty)
    }

    @Test(arguments: [0, 4])
    func thenTakesOneToThreeActions(count: Int) {
        let entries = Array(repeating: #"{"action": "wait", "ms": 100}"#, count: count).joined(separator: ", ")
        #expect(throws: ActionParseError.outOfRange(field: "then", allowed: "1 to 3 actions", got: "\(count) actions")) {
            try reply(#"{"action": "home", "then": [\#(entries)]}"#)
        }
    }

    @Test(arguments: [
        #"{"action": "key", "combo": "return"}"#, #"{"action": "home"}"#, #"{"action": "open_app", "name": "Maps"}"#,
        #"{"action": "done", "summary": "ok"}"#, #"{"action": "ask_user", "question": "Which?"}"#,
        #"{"action": "give_up", "reason": "No app"}"#,
    ])
    func thenRefusesActionsWhoseOutcomeCannotBeForeseen(entry: String) throws {
        let name = try ActionParser.parse(entry).action.name
        #expect(throws: ActionParseError.inThen(entry: 2, cause: .notAllowedInThen(action: name))) {
            try reply(#"{"action": "swipe", "direction": "up", "then": [{"action": "wait", "ms": 100}, \#(entry)]}"#)
        }
    }

    @Test func anEntryCannotCarryItsOwnThen() {
        let text = #"{"action": "home", "then": [{"action": "wait", "ms": 100, "then": [{"action": "home"}]}]}"#
        #expect(throws: ActionParseError.inThen(entry: 1, cause: .nestedThen)) { try reply(text) }
    }

    @Test(arguments: [
        #"{"action": "done", "summary": "ok""#, #"{"action": "ask_user", "question": "Which?""#,
        #"{"action": "give_up", "reason": "No app""#,
    ])
    func noThenFollowsAnActionThatEndsOrWaits(head: String) throws {
        let name = try ActionParser.parse(head + "}").action.name
        #expect(throws: ActionParseError.thenAfterEnd(action: name)) {
            try reply(head + #", "then": [{"action": "wait", "ms": 100}]}"#)
        }
    }

    @Test func aBadEntryNamesItsPositionAndCause() {
        let text = #"{"action": "home", "then": [{"action": "wait", "ms": 100}, {"action": "tap", "x": 5}]}"#
        let error = ActionParseError.inThen(entry: 2, cause: .missingField(field: "y", action: "tap"))
        #expect(throws: error) { try reply(text) }
        #expect(error.message == #"Entry 2 of "then": Missing field "y" for action "tap"."#)
    }

    @Test func anEntryThatIsNoObjectIsAnError() {
        #expect(throws: ActionParseError.wrongType(
            field: "then", expected: "an array of 1 to 3 action objects", got: #"an array that holds the string "tap""#)
        ) {
            try reply(#"{"action": "home", "then": ["tap"]}"#)
        }
    }

    @Test func inTargetPointingAnEntryFollowsTheTargetRules() throws {
        #expect(throws: ActionParseError.inThen(entry: 1, cause: .coordinatesInsteadOfTarget(action: "tap"))) {
            try reply(#"{"action": "swipe", "direction": "up", "then": [{"action": "tap", "x": 5, "y": 9}]}"#, .target)
        }
        let parsed = try reply(
            #"{"action": "swipe", "direction": "up", "then": [{"action": "tap", "target": "the About row"}]}"#, .target)
        #expect(parsed.then.map(\.target) == ["the About row"])
        #expect(parsed.then.map(\.jsonText) == [#"{"action":"tap","target":"the About row"}"#])
    }

    @Test(arguments: [Pointing.coordinates, .target])
    func aTypeInThenWithoutTargetMustNotSubmit(pointing: Pointing) {
        let text = #"{"action": "wait", "ms": 100, "then": [{"action": "type", "text": "milk\n"}]}"#
        let error = ActionParseError.inThen(entry: 1, cause: .returnInThen)
        #expect(throws: error) { try reply(text, pointing) }
        #expect(error.message.contains("send the Return in a later reply"))
    }

    @Test func aTypeInThenWithTargetMaySubmit() throws {
        let text = #"{"action": "wait", "ms": 100, "then": [{"action": "type", "target": "the field", "text": "milk\n"}]}"#
        let entry = try #require(try reply(text, .target).then.first)
        #expect(entry.target == "the field")
        #expect(entry.decision.action == .type(text: "milk\n"))
    }

    // MARK: Strict scan

    static let cutOff = #"{"action": "tap", "x": 500, "y": 140, "then": [{"action": "type", "text": "x"}, "#

    /// A reply cut off after a complete entry of `then` must not run that entry as if it were the reply.
    @Test(arguments: [cutOff, "```json\n" + cutOff])
    func aReplyThatWasCutOffIsAnError(text: String) {
        #expect(throws: ActionParseError.invalidJSON) { try reply(text) }
        #expect(throws: ActionParseError.invalidJSON) { try ActionParser.parse(text) }
    }

    @Test func proseAndABalancedSpanBeforeTheObjectStillParse() throws {
        let text = #"I see {the list}, so: {"action": "swipe", "direction": "up"}"#
        #expect(try reply(text).first.decision.action == .swipe(.up))
    }

    /// `PlanDecider` and `ModelCheck` read replies that are not actions; they keep looking inside an open brace.
    @Test func theLenientScanStillLooksInsideAnOpenBrace() throws {
        #expect(try ActionParser.firstJSONObject(in: Self.cutOff)["action"] == .string("type"))
        #expect(try ActionParser.firstJSONObject(in: #"{ Answer: {"colour": "red"}"#)["colour"] == .string("red"))
    }
}
