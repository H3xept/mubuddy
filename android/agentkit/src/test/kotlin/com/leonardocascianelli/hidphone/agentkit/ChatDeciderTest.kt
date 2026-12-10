package com.leonardocascianelli.hidphone.agentkit

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertIs
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

class ChatDeciderTest {
    private val input = StepInput("Turn on Wi-Fi", testScreen, emptyList())
    private val wifi = Grounding("the Wi-Fi row", 0.93, listOf(40, 280, 960, 320))
    private val endpoint = Endpoint("https://api.example.com/v1", "m")

    private fun decider(reply: String, locator: Locator?): ChatDecider =
        ChatDecider(ModelClient(endpoint, transport = FakeHttp(200, chatBody(reply))), locator, FakeReader.lines(emptyList()), AwtImageCodec)

    @Test
    fun targetModeTapsWhereTheLocatorFoundTheTarget() = runTest {
        val locator = FakeLocator(Location.Found(500, 300, wifi))
        val reply = """{"action": "tap", "target": "the Wi-Fi row", "reason": "Open Wi-Fi"}"""

        val decision = decider(reply, locator).decide(input)

        assertEquals(StepDecision.Act(AgentDecision(AgentAction.Tap(500, 300), reason = "Open Wi-Fi", grounding = wifi)), decision)
        assertEquals(listOf("the Wi-Fi row"), locator.targets)
        assertEquals(
            """{"action":"tap","reason":"Open Wi-Fi","target":"the Wi-Fi row"}""",
            assertIs<StepDecision.Act>(decision).decision.jsonText,
        )
    }

    @Test
    fun targetModeRejectsCoordinates() = runTest {
        val locator = FakeLocator(Location.Found(500, 300, wifi))
        val reply = """{"action": "longpress", "x": 500, "y": 300, "target": "the Wi-Fi row"}"""

        val decision = decider(reply, locator).decide(input)

        val error = ActionParseError.CoordinatesInsteadOfTarget("longpress")
        assertEquals(StepDecision.Skip(HistoryEntry(reply, "parse error: ${error.message}")), decision)
        assertTrue(locator.targets.isEmpty())
    }

    @Test
    fun targetModeSkipsATargetThatIsNotOnTheScreen() = runTest {
        val reply = """{"action": "tap", "target": "the Bluetooth row"}"""
        val decision = decider(reply, FakeLocator(Location.NotVisible(0.2))).decide(input)
        assertEquals(StepDecision.Skip(HistoryEntry(reply, "the target is not on the screen: the Bluetooth row")), decision)
    }

    @Test
    fun targetModeKeepsTheCoordinatesOfADrag() = runTest {
        val locator = FakeLocator(Location.NotVisible(0.0))
        val reply = """{"action": "drag", "x1": 500, "y1": 800, "x2": 500, "y2": 200}"""
        val decision = decider(reply, locator).decide(input)
        assertEquals(StepDecision.Act(AgentDecision(AgentAction.Drag(500, 800, 500, 200, 400))), decision)
        assertTrue(locator.targets.isEmpty())
    }

    @Test
    fun anUnparseableReplyIsASkip() = runTest {
        val reply = "I will tap the Wi-Fi row."
        val decision = decider(reply, FakeLocator(Location.NotVisible(0.0))).decide(input)
        assertEquals(StepDecision.Skip(HistoryEntry(reply, "parse error: ${ActionParseError.NoJsonObject.message}")), decision)
    }

    @Test
    fun coordinateModeTapsTheModelsPoint() = runTest {
        val decision = decider("""{"action": "tap", "x": 12, "y": 34}""", null).decide(input)
        assertEquals(StepDecision.Act(AgentDecision(AgentAction.Tap(12, 34))), decision)
    }

    @Test
    fun aServerErrorEndsTheStepWithAnError() = runTest {
        val client = ModelClient(endpoint, transport = FakeHttp(401, """{"error": {"message": "bad key"}}"""))
        val error = assertFailsWith<ModelClientError> {
            ChatDecider(client, null, FakeReader.lines(emptyList()), AwtImageCodec).decide(input)
        }
        assertEquals(ModelClientError.Http(401, "bad key"), error)
    }

    /** A reasoning model once sent `content: null`; the next step would probably have worked. */
    @Test
    fun anEmptyReplyIsASkip() = runTest {
        val client = ModelClient(endpoint, transport = FakeHttp(200, """{"choices": [{"message": {"content": null}}]}"""))
        val decision = ChatDecider(client, null, FakeReader.lines(emptyList()), AwtImageCodec).decide(input)
        val entry = assertIs<StepDecision.Skip>(decision).entry
        assertTrue(entry.result.contains("the assistant message has no text"), entry.result)
    }

    @Test
    fun aLocatorAnswerWithoutAPointIsASkip() = runTest {
        val reply = """{"action": "tap", "target": "the Wi-Fi row"}"""
        val locator = FakeLocator(ModelClientError.MalformedResponse("no answer to the box or visible question"))
        val entry = assertIs<StepDecision.Skip>(decider(reply, locator).decide(input)).entry
        assertEquals(reply, entry.action)
        assertTrue(entry.result.contains("no answer to the box or visible question"))
    }

    @Test
    fun aLocatorThatCannotBeReachedEndsTheStepWithAnError() = runTest {
        val locator = FakeLocator(ModelClientError.Network("offline"))
        val error = assertFailsWith<ModelClientError> {
            decider("""{"action": "tap", "target": "the Wi-Fi row"}""", locator).decide(input)
        }
        assertEquals(ModelClientError.Network("offline"), error)
    }

    @Test
    fun targetModeChecksTheOtherFieldsBeforeItLocates() = runTest {
        val locator = FakeLocator(Location.Found(500, 300, wifi))
        val reply = """{"action": "longpress", "target": "the Wi-Fi row", "ms": 9000}"""
        val entry = assertIs<StepDecision.Skip>(decider(reply, locator).decide(input)).entry
        assertTrue(entry.result.startsWith("parse error"))
        assertTrue(locator.targets.isEmpty())
    }

    // type with a target

    private val field = Grounding("the search field", 0.9, listOf(100, 80, 900, 120))
    private val typeMilk = """{"action": "type", "target": "the search field", "text": "milk\n", """ +
        """"reason": "Search for milk", "note": "The list shows 3 shops"}"""
    private val home = """{"action": "home"}"""

    private class Typing(val decider: ChatDecider, val chat: FakeHttp, val locator: FakeLocator)

    /** A decider in target mode whose chat model answers [replies] in turn, the last one repeated. */
    private fun typing(replies: List<String>, locator: FakeLocator? = null): Typing {
        val chat = FakeHttp(replies.map { FakeHttp.Reply.Http(200, chatBody(it)) })
        val located = locator ?: FakeLocator(Location.Found(500, 100, field))
        return Typing(ChatDecider(ModelClient(endpoint, transport = chat), located, FakeReader.lines(emptyList()), AwtImageCodec), chat, located)
    }

    /** The input of the step after an action that ended with [outcome]. */
    private fun after(outcome: ActionResult): StepInput =
        input.copy(history = listOf(HistoryEntry("the step before", outcome.text, outcome)))

    private fun action(decision: StepDecision): AgentAction? = (decision as? StepDecision.Act)?.decision?.action

    /** The text of the last user message that [chat] sent. */
    private fun lastUserText(chat: FakeHttp): String {
        val messages = chat.requests.last().jsonBody["messages"] as JsonArray
        val content = (messages.last() as JsonObject)["content"] as JsonArray
        return ((content.first() as JsonObject)["text"] as JsonPrimitive).content
    }

    @Test
    fun typeWithATargetTapsThenTypesThenSendsTheReturnOnceTheTextShows() = runTest {
        val t = typing(listOf(typeMilk))

        val tap = t.decider.decide(input)
        val text = t.decider.decide(after(ActionResult.Unchanged))
        val rest = t.decider.decide(after(ActionResult.Ok))

        assertEquals(
            StepDecision.Act(
                AgentDecision(AgentAction.Tap(500, 100), reason = "Search for milk", grounding = field, note = "The list shows 3 shops"),
            ),
            tap,
        )
        assertEquals(AgentAction.Type("milk"), action(text))
        assertEquals(AgentAction.Type("\n"), action(rest))
        assertEquals(1, t.chat.requests.size)
        assertEquals(listOf(listOf("milk", "the search field")), t.locator.checks)
    }

    @Test
    fun whenTheTextDoesNotShowTheChatModelDecidesAndHearsWhy() = runTest {
        val t = typing(listOf(typeMilk, home), FakeLocator(Location.Found(500, 100, field), Result.success(false)))
        t.decider.decide(input)
        t.decider.decide(after(ActionResult.Ok))

        val next = t.decider.decide(after(ActionResult.Ok))

        assertEquals(AgentAction.Home, action(next))
        assertEquals(2, t.chat.requests.size)
        assertTrue(lastUserText(t.chat).contains(PromptText.restNotSent("the search field", "\n")))
    }

    @Test
    fun afterAFailedTapTheChatModelDecidesAndNothingIsTyped() = runTest {
        val t = typing(listOf(typeMilk, home))
        t.decider.decide(input)

        val next = t.decider.decide(after(ActionResult.Failed("err not ready")))
        val later = t.decider.decide(after(ActionResult.Ok))

        assertEquals(AgentAction.Home, action(next))
        assertEquals(AgentAction.Home, action(later))
        assertEquals(3, t.chat.requests.size)
        assertTrue(t.locator.checks.isEmpty())
    }

    @Test
    fun aTextWithoutALineBreakEndsAfterItsType() = runTest {
        val reply = """{"action": "type", "target": "the search field", "text": "milk"}"""
        val t = typing(listOf(reply, home))
        t.decider.decide(input)

        val text = t.decider.decide(after(ActionResult.Ok))
        val next = t.decider.decide(after(ActionResult.Ok))

        assertEquals(AgentAction.Type("milk"), action(text))
        assertEquals(AgentAction.Home, action(next))
        assertEquals(2, t.chat.requests.size)
        assertTrue(t.locator.checks.isEmpty())
    }

    @Test
    fun aTargetThatIsNotVisibleIsASkipAndLeavesNothingPending() = runTest {
        val t = typing(listOf(typeMilk, home), FakeLocator(Location.NotVisible(0.2)))

        val skip = t.decider.decide(input)
        val next = t.decider.decide(after(ActionResult.Ok))

        assertEquals(StepDecision.Skip(HistoryEntry(typeMilk, "the target is not on the screen: the search field")), skip)
        assertEquals(AgentAction.Home, action(next))
        assertEquals(2, t.chat.requests.size)
    }
}
