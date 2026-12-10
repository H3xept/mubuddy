package com.leonardocascianelli.hidphone.agentkit

import com.leonardocascianelli.hidphone.agentkit.ActionParseError.BadCoordinate
import com.leonardocascianelli.hidphone.agentkit.ActionParseError.InThen
import com.leonardocascianelli.hidphone.agentkit.ActionParseError.MissingField
import com.leonardocascianelli.hidphone.agentkit.ActionParseError.OutOfRange
import com.leonardocascianelli.hidphone.agentkit.ActionParseError.WrongType
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue
import kotlinx.serialization.json.JsonPrimitive

class ActionParserTest {
    @Test
    fun parsesEachAction() {
        val cases = listOf(
            """{"action": "tap", "x": 512, "y": 88}""" to AgentAction.Tap(512, 88),
            """{"action": "longpress", "x": 0, "y": 1000, "ms": 1200}""" to AgentAction.Longpress(0, 1000, 1200),
            """{"action": "drag", "x1": 500, "y1": 800, "x2": 500, "y2": 200, "ms": 300}""" to
                AgentAction.Drag(500, 800, 500, 200, 300),
            """{"action": "swipe", "direction": "up"}""" to AgentAction.Swipe(SwipeDirection.UP),
            """{"action": "swipe", "direction": "left"}""" to AgentAction.Swipe(SwipeDirection.LEFT),
            """{"action": "type", "text": "hello world"}""" to AgentAction.Type("hello world"),
            """{"action": "key", "combo": "cmd+space"}""" to AgentAction.Key("cmd+space"),
            """{"action": "home"}""" to AgentAction.Home,
            """{"action": "back"}""" to AgentAction.Back,
            """{"action": "open_app", "name": "Settings"}""" to AgentAction.OpenApp("Settings"),
            """{"action": "wait", "ms": 1500}""" to AgentAction.Wait(1500),
            """{"action": "find", "text": "About", "direction": "down"}""" to
                AgentAction.Find("About", SwipeDirection.DOWN),
            """{"action": "find", "text": "Wi-Fi Calling"}""" to AgentAction.Find("Wi-Fi Calling", SwipeDirection.UP),
            """{"action": "done", "summary": "Wi-Fi is on."}""" to AgentAction.Done("Wi-Fi is on."),
            """{"action": "ask_user", "question": "Which network?"}""" to AgentAction.AskUser("Which network?"),
            """{"action": "give_up", "reason": "This phone has no Camera app."}""" to
                AgentAction.GiveUp("This phone has no Camera app."),
        )
        for ((json, expected) in cases) assertEquals(AgentDecision(expected), ActionParser.parse(json), json)
    }

    /** `back` takes no field, and an extra one is ignored, as for `home`. */
    @Test
    fun backIgnoresExtraFieldsAsHomeDoes() {
        assertEquals(AgentAction.Back, ActionParser.parse("""{"action": "back", "x": 5, "name": "Maps"}""").action)
        assertEquals(AgentAction.Home, ActionParser.parse("""{"action": "home", "x": 5, "name": "Maps"}""").action)
    }

    @Test
    fun parsesReason() {
        assertEquals(
            AgentDecision(AgentAction.Tap(512, 88), reason = "Open the Wi-Fi row"),
            ActionParser.parse("""{"action": "tap", "x": 512, "y": 88, "reason": "Open the Wi-Fi row"}"""),
        )
    }

    /** `give_up` has its own `reason`, but it carries `plan` and `note` as every other action does. */
    @Test
    fun parsesPlanAndNote() {
        val cases = listOf(
            """{"action": "home", "plan": "1. Open Amazon\n2. Search", "note": "Order 112-7"}""" to AgentAction.Home,
            """{"action": "give_up", "reason": "No app", "plan": "1. Open Amazon\n2. Search", "note": "Order 112-7"}""" to
                AgentAction.GiveUp("No app"),
        )
        for ((json, action) in cases) {
            assertEquals(
                AgentDecision(action, plan = "1. Open Amazon\n2. Search", note = "Order 112-7"),
                ActionParser.parse(json),
            )
        }
    }

    @Test
    fun aNullPlanOrNoteIsAbsent() {
        assertEquals(
            AgentDecision(AgentAction.Home),
            ActionParser.parse("""{"action": "home", "plan": null, "note": null}"""),
        )
    }

    /** Two models wrote the plan of their first step as a list, and the step was lost to a parse error. */
    @Test
    fun aPlanWrittenAsAListBecomesOneLineEach() {
        assertEquals(
            AgentDecision(AgentAction.Home, plan = "Open Amazon\nSearch"),
            ActionParser.parse("""{"action": "home", "plan": ["Open Amazon", "Search"]}"""),
        )
        assertParseError(WrongType("plan", "a string or a list of strings", "a list that holds an integer")) {
            ActionParser.parse("""{"action": "home", "plan": ["Open Amazon", 2]}""")
        }
    }

    /** The prompt shows the plan and the notes on their own, so a history line would only repeat them. */
    @Test
    fun planAndNoteStayOutOfTheHistoryLine() {
        val decision = AgentDecision(AgentAction.Tap(1, 2), plan = "1. Tap", note = "Total 12 €")
        assertEquals("""{"action":"tap","x":1,"y":2}""", decision.jsonText)
    }

    private fun target(reply: String): String? = ActionParser.target(ActionParser.firstJsonObject(reply))

    @Test
    fun typeTakesAnOptionalTarget() {
        assertEquals("the search field", target("""{"action": "type", "text": "milk", "target": "the search field"}"""))
        assertEquals(null, target("""{"action": "type", "text": "milk"}"""))
        assertEquals(null, target("""{"action": "type", "text": "milk", "target": null}"""))
    }

    @Test
    fun typeWithATargetRefusesCoordinates() {
        assertParseError(ActionParseError.CoordinatesInsteadOfTarget("type")) {
            target("""{"action": "type", "text": "milk", "target": "the field", "x": 5, "y": 9}""")
        }
    }

    /** The text before the first line break is what the decider checks before it sends the Return. */
    @Test
    fun typeWithATargetRefusesATextThatStartsWithALineBreak() {
        assertParseError(ActionParseError.LineBreakBeforeTargetText) {
            target("""{"action": "type", "text": "\nmilk", "target": "the field"}""")
        }
    }

    @Test
    fun appliesDefaultsForOptionalMs() {
        assertEquals(AgentAction.Longpress(1, 2, 800), ActionParser.parse("""{"action": "longpress", "x": 1, "y": 2}""").action)
        assertEquals(
            AgentAction.Drag(1, 2, 3, 4, 400),
            ActionParser.parse("""{"action": "drag", "x1": 1, "y1": 2, "x2": 3, "y2": 4}""").action,
        )
        assertEquals(
            AgentAction.Longpress(1, 2, 800),
            ActionParser.parse("""{"action": "longpress", "x": 1, "y": 2, "ms": null}""").action,
        )
    }

    @Test
    fun acceptsIntegralFloats() {
        assertEquals(AgentAction.Tap(512, 80), ActionParser.parse("""{"action": "tap", "x": 512.0, "y": 8e1}""").action)
    }

    @Test
    fun extractsFencedJson() {
        val reply = "```json\n{\"action\": \"home\", \"reason\": \"Start from the home screen\"}\n```"
        assertEquals(AgentDecision(AgentAction.Home, reason = "Start from the home screen"), ActionParser.parse(reply))
    }

    @Test
    fun extractsJsonFromProse() {
        val reply = """Sure. I see the Settings icon, so {I will tap it}: {"action": "tap", "x": 100, "y": 200} Then {"action": "home"}."""
        assertEquals(AgentAction.Tap(100, 200), ActionParser.parse(reply).action)
    }

    @Test
    fun ignoresBracesInsideStrings() {
        val reply = """{"action": "type", "text": "a } b { \" c"}"""
        assertEquals(AgentAction.Type("""a } b { " c"""), ActionParser.parse(reply).action)
    }

    /** A bare word is no JSON value, though the tree parser of kotlinx.serialization takes it. */
    @Test
    fun aBareWordIsNoJson() {
        assertParseError(ActionParseError.InvalidJson) { ActionParser.parse("""{"action": tap, "x": 5, "y": 5}""") }
        assertParseError(ActionParseError.InvalidJson) { ActionParser.parse("""{"action": "wait", "ms": NaN}""") }
    }

    /** Swift counts characters as a person does: an accented letter or an emoji with its modifier is one. */
    @Test
    fun countsTextLengthInCharacters() {
        val decomposed = "e\u0301".repeat(500)
        assertEquals(AgentAction.Type(decomposed), ActionParser.parse("""{"action": "type", "text": "$decomposed"}""").action)
        val thumbs = "👍🏽".repeat(500)
        assertEquals(AgentAction.Type(thumbs), ActionParser.parse("""{"action": "type", "text": "$thumbs"}""").action)
    }

    /** A lone Return submits a field, and the plan method types text that ends in one: whitespace is text. */
    @Test
    fun typesTextThatIsOnlyWhitespace() {
        assertEquals(AgentAction.Type("\n"), ActionParser.parse("""{"action": "type", "text": "\n"}""").action)
        assertEquals(AgentAction.Type(" "), ActionParser.parse("""{"action": "type", "text": " "}""").action)
    }

    @Test
    fun rejectsInvalidInput() {
        val cases = listOf(
            "I will tap the Settings icon." to ActionParseError.NoJsonObject,
            "{action: tap, x: 5}" to ActionParseError.InvalidJson,
            """{"action": "tap" "x": 5, "y": 5}""" to ActionParseError.InvalidJson,
            """{"x": 5, "y": 5}""" to MissingField("action", null),
            """{"action": "tap", "x": 5}""" to MissingField("y", "tap"),
            """{"action": "wait"}""" to MissingField("ms", "wait"),
            """{"action": "type"}""" to MissingField("text", "type"),
            """{"action": 3}""" to WrongType("action", "a string", "an integer"),
            """{"action": "tap", "x": "5", "y": 5}""" to BadCoordinate("x", "tap", "the string \"5\""),
            """{"action": "tap", "x": 5.5, "y": 5}""" to BadCoordinate("x", "tap", "5.5"),
            """{"action": "tap", "x": 5, "y": true}""" to BadCoordinate("y", "tap", "a boolean"),
            """{"action": "tap", "x": 5, "y": null}""" to BadCoordinate("y", "tap", "null"),
            """{"action": "tap", "x": [336, 599]}""" to BadCoordinate("x", "tap", "an array"),
            """{"action": "drag", "x1": [1, 2], "y1": 0, "x2": 0, "y2": 0}""" to BadCoordinate("x1", "drag", "an array"),
            """{"action": "type", "text": 42}""" to WrongType("text", "a string", "an integer"),
            """{"action": "home", "reason": ["a"]}""" to WrongType("reason", "a string", "an array"),
            """{"action": "home", "plan": 3}""" to WrongType("plan", "a string", "an integer"),
            """{"action": "home", "note": {"a": 1}}""" to WrongType("note", "a string", "an object"),
            """{"action": "tap", "x": 5, "y": 1181}""" to BadCoordinate("y", "tap", "1181"),
            """{"action": "drag", "x1": 0, "y1": -1, "x2": 0, "y2": 0}""" to BadCoordinate("y1", "drag", "-1"),
            """{"action": "longpress", "x": 5, "y": 5, "ms": 299}""" to
                OutOfRange("ms", "an integer from 300 to 5000", "299"),
            """{"action": "drag", "x1": 0, "y1": 0, "x2": 0, "y2": 0, "ms": 5001}""" to
                OutOfRange("ms", "an integer from 100 to 5000", "5001"),
            """{"action": "wait", "ms": 10001}""" to OutOfRange("ms", "an integer from 100 to 10000", "10001"),
            """{"action": "wait", "ms": 1.5}""" to WrongType("ms", "an integer", "the number 1.5"),
            """{"action": "type", "text": ""}""" to OutOfRange("text", "1 to 500 characters", "0 characters"),
            """{"action": "type", "text": "${"a".repeat(501)}"}""" to
                OutOfRange("text", "1 to 500 characters", "501 characters"),
            """{"action": "key", "combo": "cmd + space"}""" to
                OutOfRange("combo", """one key combo without spaces, like "cmd+space" or "return"""", "\"cmd + space\""),
            """{"action": "open_app", "name": "  "}""" to OutOfRange("name", "a non-empty string", "an empty string"),
            """{"action": "open_app", "name": "Maps\nNotes"}""" to OutOfRange("name", "a single line", "a line break"),
            """{"action": "swipe", "direction": "north"}""" to
                OutOfRange("direction", """one of "up", "down", "left", "right"""", "\"north\""),
            """{"action": "find", "text": " "}""" to OutOfRange("text", "a non-empty string", "an empty string"),
            """{"action": "find", "text": "About\nPhone"}""" to OutOfRange("text", "a single line", "a line break"),
            """{"action": "find", "text": "${"a".repeat(81)}"}""" to
                OutOfRange("text", "1 to 80 characters", "81 characters"),
            """{"action": "find", "text": "About", "direction": "left"}""" to
                OutOfRange("direction", """one of "up", "down"""", "\"left\""),
            """{"action": "give_up"}""" to MissingField("reason", "give_up"),
            """{"action": "scroll", "direction": "up"}""" to ActionParseError.UnknownAction("scroll"),
            """{"action": "Tap", "x": 5, "y": 5}""" to ActionParseError.UnknownAction("Tap"),
            """{"action": "Back"}""" to ActionParseError.UnknownAction("Back"),
        )
        for ((reply, expected) in cases) assertParseError(expected, reply) { ActionParser.parse(reply) }
    }

    /** The message of the error that [reply] gives in [pointing]: the text the model reads in its next prompt. */
    private fun messageOf(reply: String, pointing: Pointing = Pointing.COORDINATES): String =
        assertFailsWith<ActionParseError> { ActionParser.reply(reply, pointing) }.message

    @Test
    fun errorMessagesTellTheModelWhatToFix() {
        val actions = "tap, longpress, drag, swipe, find, type, key, home, back, open_app, wait, done, ask_user, give_up"
        val cases = listOf(
            """{"action": "wait", "ms": 10001}""" to """Field "ms" must be an integer from 100 to 10000, got 10001.""",
            """{"action": "tap", "x": 5}""" to """Missing field "y" for action "tap".""",
            """{"x": 5, "y": 5}""" to """Missing field "action". Use one of: $actions.""",
            """{"action": "scroll", "direction": "up"}""" to """Unknown action "scroll". Use one of: $actions.""",
            "I will tap it." to """No JSON object found. Reply with exactly one JSON object, like {"action": "home"}.""",
            """{"action": "swipe", "direction": "up", "then": [{"action": "back"}]}""" to
                """Entry 1 of "then": Action "back" cannot go into "then", which takes only tap, longpress, drag, """ +
                """swipe, type, wait, find. Send "back" as the first action of a later reply.""",
        )
        for ((reply, message) in cases) assertEquals(message, messageOf(reply), reply)
    }

    @Test
    fun targetErrorMessagesShowTheShapeThatWorks() {
        assertEquals(
            """Action "tap" takes "target", not "x" and "y". Describe the element, like """ +
                """{"action": "tap", "target": "the Wi-Fi row"}.""",
            messageOf("""{"action": "tap", "x": 5, "y": 9}""", Pointing.TARGET),
        )
        assertEquals(
            """A "type" with "target" must not start its text with a line break: the text before the line break """ +
                "is what shows that the typing reached the element. To press Return in the field that holds the " +
                """cursor, leave "target" out, like {"action": "type", "text": "\n"}.""",
            messageOf("""{"action": "type", "text": "\nmilk", "target": "the field"}""", Pointing.TARGET),
        )
    }

    /** Models answered `"x": [336, 599]` and pixel values; the error must show the shape that works. */
    @Test
    fun coordinateErrorsShowTheRightShape() {
        val array = messageOf("""{"action": "tap", "x": [336, 599]}""")
        assertTrue("got an array" in array)
        assertTrue("""{"action": "tap", "x": 336, "y": 599}""" in array)
        val pixels = messageOf("""{"action": "drag", "x1": 0, "y1": 0, "x2": 0, "y2": 1181}""")
        assertTrue("one integer from 0 to 1000, got 1181" in pixels)
        assertTrue("never pixels" in pixels)
        assertTrue(""""x1": 500, "y1": 800, "x2": 500, "y2": 300""" in pixels)
    }

    @Test
    fun jsonTextIsContractJson() {
        val decisions = listOf(
            AgentDecision(AgentAction.Tap(1, 2), reason = "a \"quoted\" / reason"),
            AgentDecision(AgentAction.Longpress(3, 4, 900)),
            AgentDecision(AgentAction.Drag(1, 2, 3, 4, 500)),
            AgentDecision(AgentAction.Swipe(SwipeDirection.DOWN), reason = "See what is above"),
            AgentDecision(AgentAction.Find("About", SwipeDirection.DOWN)),
            AgentDecision(AgentAction.GiveUp("No Camera app")),
            AgentDecision(AgentAction.Type("line\nnext ☕️")),
            AgentDecision(AgentAction.Key("cmd++")),
            AgentDecision(AgentAction.Home),
            AgentDecision(AgentAction.Back),
            AgentDecision(AgentAction.OpenApp("Settings")),
            AgentDecision(AgentAction.Wait(100)),
            AgentDecision(AgentAction.Done("ok")),
            AgentDecision(AgentAction.AskUser("Which one?")),
        )
        for (decision in decisions) {
            assertTrue(decision.jsonText.startsWith("""{"action":""""), decision.jsonText)
            assertEquals(decision, ActionParser.parse(decision.jsonText))
        }
    }

    @Test
    fun titlesNameTheAction() {
        assertEquals("Go back", AgentDecision(AgentAction.Back).title)
        assertEquals("Wait 1.5 s", AgentDecision(AgentAction.Wait(1500)).title)
        assertEquals("Wait 10 s", AgentDecision(AgentAction.Wait(10000)).title)
        assertEquals("Type \"a⏎b\"", AgentDecision(AgentAction.Type("a\nb")).title)
    }

    // The reply grammar of docs/protocol.md section 3: `then`, and the strict scan of a chat reply.

    private fun reply(text: String, pointing: Pointing = Pointing.COORDINATES) = ActionParser.reply(text, pointing)

    @Test
    fun thenListsFurtherActionsInOrderAndKeepsOnlyTheirReason() {
        val parsed = reply(
            """
            {"action": "tap", "x": 500, "y": 140, "plan": "1. Search", "note": "Total 12 €", "then": [
              {"action": "type", "text": "milk", "reason": "Type the item", "plan": "ignored", "note": "ignored"},
              {"action": "find", "text": "Organic"},
              {"action": "wait", "ms": 500}]}
            """,
        )
        assertEquals(
            AgentDecision(AgentAction.Tap(500, 140), plan = "1. Search", note = "Total 12 €"),
            parsed.first.decision,
        )
        assertEquals(
            listOf(
                AgentDecision(AgentAction.Type("milk"), reason = "Type the item"),
                AgentDecision(AgentAction.Find("Organic", SwipeDirection.UP)),
                AgentDecision(AgentAction.Wait(500)),
            ),
            parsed.then.map { it.decision },
        )
    }

    @Test
    fun aNullThenIsAbsent() {
        assertTrue(reply("""{"action": "home", "then": null}""").then.isEmpty())
    }

    @Test
    fun thenTakesOneToThreeActions() {
        for (count in listOf(0, 4)) {
            val entries = List(count) { """{"action": "wait", "ms": 100}""" }.joinToString(", ")
            assertParseError(OutOfRange("then", "1 to 3 actions", "$count actions")) {
                reply("""{"action": "home", "then": [$entries]}""")
            }
        }
    }

    /** `back` leaves the screen as `home` does, so its outcome cannot be foreseen either. */
    @Test
    fun thenRefusesActionsWhoseOutcomeCannotBeForeseen() {
        val entries = listOf(
            """{"action": "key", "combo": "return"}""", """{"action": "home"}""", """{"action": "back"}""",
            """{"action": "open_app", "name": "Maps"}""", """{"action": "done", "summary": "ok"}""",
            """{"action": "ask_user", "question": "Which?"}""", """{"action": "give_up", "reason": "No app"}""",
        )
        for (entry in entries) {
            val name = ActionParser.parse(entry).action.name
            assertParseError(InThen(2, ActionParseError.NotAllowedInThen(name)), entry) {
                reply("""{"action": "swipe", "direction": "up", "then": [{"action": "wait", "ms": 100}, $entry]}""")
            }
        }
    }

    @Test
    fun anEntryCannotCarryItsOwnThen() {
        val text = """{"action": "home", "then": [{"action": "wait", "ms": 100, "then": [{"action": "home"}]}]}"""
        assertParseError(InThen(1, ActionParseError.NestedThen)) { reply(text) }
    }

    @Test
    fun noThenFollowsAnActionThatEndsOrWaits() {
        val heads = listOf(
            """{"action": "done", "summary": "ok"""", """{"action": "ask_user", "question": "Which?"""",
            """{"action": "give_up", "reason": "No app"""",
        )
        for (head in heads) {
            val name = ActionParser.parse("$head}").action.name
            assertParseError(ActionParseError.ThenAfterEnd(name), head) {
                reply("""$head, "then": [{"action": "wait", "ms": 100}]}""")
            }
        }
    }

    @Test
    fun aBadEntryNamesItsPositionAndCause() {
        val text = """{"action": "home", "then": [{"action": "wait", "ms": 100}, {"action": "tap", "x": 5}]}"""
        val error = InThen(2, MissingField("y", "tap"))
        assertParseError(error) { reply(text) }
        assertEquals("""Entry 2 of "then": Missing field "y" for action "tap".""", error.message)
    }

    @Test
    fun anEntryThatIsNoObjectIsAnError() {
        assertParseError(WrongType("then", "an array of 1 to 3 action objects", "an array that holds the string \"tap\"")) {
            reply("""{"action": "home", "then": ["tap"]}""")
        }
    }

    @Test
    fun inTargetPointingAnEntryFollowsTheTargetRules() {
        assertParseError(InThen(1, ActionParseError.CoordinatesInsteadOfTarget("tap"))) {
            reply("""{"action": "swipe", "direction": "up", "then": [{"action": "tap", "x": 5, "y": 9}]}""", Pointing.TARGET)
        }
        val parsed = reply(
            """{"action": "swipe", "direction": "up", "then": [{"action": "tap", "target": "the About row"}]}""",
            Pointing.TARGET,
        )
        assertEquals(listOf("the About row"), parsed.then.map { it.target })
        assertEquals(listOf("""{"action":"tap","target":"the About row"}"""), parsed.then.map { it.jsonText })
    }

    @Test
    fun aTypeInThenWithoutTargetMustNotSubmit() {
        val text = """{"action": "wait", "ms": 100, "then": [{"action": "type", "text": "milk\n"}]}"""
        val error = InThen(1, ActionParseError.ReturnInThen)
        for (pointing in Pointing.entries) assertParseError(error) { reply(text, pointing) }
        assertTrue("send the Return in a later reply" in error.message)
    }

    @Test
    fun aTypeInThenWithTargetMaySubmit() {
        val text = """{"action": "wait", "ms": 100, "then": [{"action": "type", "target": "the field", "text": "milk\n"}]}"""
        val entry = reply(text, Pointing.TARGET).then.first()
        assertEquals("the field", entry.target)
        assertEquals(AgentAction.Type("milk\n"), entry.decision.action)
    }

    private val cutOff = """{"action": "tap", "x": 500, "y": 140, "then": [{"action": "type", "text": "x"}, """

    /** A reply cut off after a complete entry of `then` must not run that entry as if it were the reply. */
    @Test
    fun aReplyThatWasCutOffIsAnError() {
        for (text in listOf(cutOff, "```json\n$cutOff")) {
            assertParseError(ActionParseError.InvalidJson) { reply(text) }
            assertParseError(ActionParseError.InvalidJson) { ActionParser.parse(text) }
        }
    }

    @Test
    fun proseAndABalancedSpanBeforeTheObjectStillParse() {
        val text = """I see {the list}, so: {"action": "swipe", "direction": "up"}"""
        assertEquals(AgentAction.Swipe(SwipeDirection.UP), reply(text).first.decision.action)
    }

    /** `PlanDecider` and `ModelCheck` read replies that are not actions; they keep looking inside an open brace. */
    @Test
    fun theLenientScanStillLooksInsideAnOpenBrace() {
        assertEquals(JsonPrimitive("type"), ActionParser.firstJsonObject(cutOff)["action"])
        assertEquals(JsonPrimitive("red"), ActionParser.firstJsonObject("""{ Answer: {"colour": "red"}""")["colour"])
    }
}
