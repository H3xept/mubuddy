package com.leonardocascianelli.hidphone.agentkit

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** A locator that finds the targets of [places] on any screenshot, and records each target with its screenshot. */
private class ScreenLocator(
    /** Maps a target to its point `[x, y]`. */
    private val places: Map<String, List<Int>>,
    /** The answer of `holds`. */
    private val typed: Boolean = true,
) : Locator {
    val requests = mutableListOf<Pair<String, ByteArray>>()

    override suspend fun locate(target: String, screen: Screenshot): Location {
        requests += target to screen.jpeg
        val point = places[target] ?: return Location.NotVisible(0.1)
        return Location.Found(point[0], point[1], Grounding(target, 0.9, null))
    }

    override suspend fun holds(text: String, target: String, screen: Screenshot): Boolean = typed
}

/**
 * `then` and `find` in [ChatDecider]: what goes out without a chat request, and what the chat model hears when the
 * rest of a reply is not sent.
 */
class ChatDeciderThenTest {
    private val home = """{"action": "home"}"""

    /** A screenshot whose bytes are [n]: not an image, so it is never the same screen as another one. */
    private fun screen(n: Int) = Screenshot(byteArrayOf(n.toByte()), 590, 1280)

    /** A screen in one grey; two greys close to each other are the same screen for [SameScreen]. */
    private fun image(grey: Double) = Screenshot(makeScreen(grey), 590, 1280)

    private class Setup(val decider: ChatDecider, val chat: FakeHttp)

    private fun decider(
        replies: List<String>,
        locator: Locator? = null,
        reader: FakeReader = FakeReader.lines(emptyList()),
    ): Setup {
        val chat = FakeHttp(replies.map { FakeHttp.Reply.Http(200, chatBody(it)) })
        val client = ModelClient(Endpoint("https://api.example.com/v1", "m"), transport = chat)
        return Setup(ChatDecider(client, locator, reader, AwtImageCodec), chat)
    }

    /** The input of a step on [screen], after a step that ended with [outcome]. */
    private fun input(screen: Screenshot, outcome: ActionResult? = null): StepInput {
        val history = outcome?.let { listOf(HistoryEntry("the step before", it.text, it)) } ?: emptyList()
        return StepInput("g", screen, history)
    }

    private fun action(decision: StepDecision): AgentAction? = (decision as? StepDecision.Act)?.decision?.action

    /** The user prompt of chat request [index] (0-based), the newest one by default. */
    private fun lastPrompt(chat: FakeHttp, index: Int? = null): String {
        val requests = chat.requests
        val messages = requests[index ?: (requests.size - 1)].jsonBody["messages"] as JsonArray
        val content = (messages.last() as JsonObject)["content"] as JsonArray
        return ((content.first() as JsonObject)["text"] as JsonPrimitive).content
    }

    private fun assertTargets(expected: List<Pair<String, Screenshot>>, locator: ScreenLocator) {
        assertEquals(expected.map { it.first }, locator.requests.map { it.first })
        expected.zip(locator.requests).forEach { (want, got) -> assertContentEquals(want.second.jpeg, got.second) }
    }

    // The queue

    private val tapThenType = """{"action": "tap", "x": 500, "y": 140, "plan": "1. Search", "then": [""" +
        """{"action": "type", "text": "milk", "reason": "Type the item"}, {"action": "swipe", "direction": "up"}]}"""

    @Test
    fun entriesGoOutOnePerStepWithoutAChatRequest() = runTest {
        val s = decider(listOf(tapThenType, home))

        val tap = s.decider.decide(input(screen(1)))
        val type = s.decider.decide(input(screen(2), ActionResult.Ok))
        val swipe = s.decider.decide(input(screen(3), ActionResult.Ok))
        assertEquals(1, s.chat.requests.size)
        val next = s.decider.decide(input(screen(4), ActionResult.Ok))

        assertEquals(StepDecision.Act(AgentDecision(AgentAction.Tap(500, 140), plan = "1. Search")), tap)
        assertEquals(StepDecision.Act(AgentDecision(AgentAction.Type("milk"), reason = "Type the item")), type)
        assertEquals(StepDecision.Act(AgentDecision(AgentAction.Swipe(SwipeDirection.UP))), swipe)
        assertEquals(AgentAction.Home, action(next))
        assertEquals(2, s.chat.requests.size)
    }

    @Test
    fun aStepThatDidNotEndOkDropsTheRestAndTheSameStepAsksChat() = runTest {
        for (outcome in listOf(ActionResult.Unchanged, ActionResult.Failed("err not ready"))) {
            val s = decider(listOf(tapThenType, home))
            s.decider.decide(input(screen(1)))

            val next = s.decider.decide(input(screen(2), outcome))
            val later = s.decider.decide(input(screen(3), ActionResult.Ok))

            assertEquals(AgentAction.Home, action(next))
            assertEquals(AgentAction.Home, action(later))
            assertEquals(3, s.chat.requests.size)
            val note = lastPrompt(s.chat, 1)
            assertTrue(note.contains("because the step before did not end ok"), note)
            assertTrue(note.contains("""{"action":"type","reason":"Type the item","text":"milk"}"""), note)
            assertTrue(note.contains("""{"action":"swipe","direction":"up"}"""), note)
            assertTrue(note.contains("Decide again from the screenshot."), note)
        }
    }

    /** Coordinates point at the screen that the model saw: a nearly equal screen counts, another one does not. */
    @Test
    fun aCoordinateEntryGoesOutOnlyOnTheScreenTheModelSaw() = runTest {
        for ((grey, sent) in listOf(0.52 to true, 0.9 to false)) {
            val reply = """{"action": "wait", "ms": 500, "then": [{"action": "tap", "x": 10, "y": 20}]}"""
            val s = decider(listOf(reply, home))
            s.decider.decide(input(image(0.5)))

            val next = s.decider.decide(input(image(grey), ActionResult.Ok))

            if (sent) {
                assertEquals(AgentAction.Tap(10, 20), action(next))
                assertEquals(1, s.chat.requests.size)
            } else {
                assertEquals(AgentAction.Home, action(next))
                val note = lastPrompt(s.chat)
                assertTrue(note.contains("the screen changed since your reply"), note)
                assertTrue(note.contains("""{"action":"tap","x":10,"y":20}"""), note)
            }
        }
    }

    private val wifiThenJoin = """{"action": "tap", "target": "the Wi-Fi row", "then": [""" +
        """{"action": "tap", "target": "the Join button", "reason": "Join"}]}"""

    @Test
    fun aTargetEntryIsLocatedOnTheScreenshotOfItsOwnStep() = runTest {
        val locator = ScreenLocator(mapOf("the Wi-Fi row" to listOf(500, 300), "the Join button" to listOf(500, 900)))
        val s = decider(listOf(wifiThenJoin), locator)
        s.decider.decide(input(screen(1)))

        val join = s.decider.decide(input(screen(2), ActionResult.Ok))

        val grounding = Grounding("the Join button", 0.9, null)
        assertEquals(StepDecision.Act(AgentDecision(AgentAction.Tap(500, 900), reason = "Join", grounding = grounding)), join)
        assertTargets(listOf("the Wi-Fi row" to screen(1), "the Join button" to screen(2)), locator)
        assertEquals(1, s.chat.requests.size)
    }

    @Test
    fun aTargetEntryThatIsNotVisibleDropsTheRest() = runTest {
        val locator = ScreenLocator(mapOf("the Wi-Fi row" to listOf(500, 300)))
        val s = decider(listOf(wifiThenJoin, home), locator)
        s.decider.decide(input(screen(1)))

        val next = s.decider.decide(input(screen(2), ActionResult.Ok))

        assertEquals(AgentAction.Home, action(next))
        val note = lastPrompt(s.chat)
        assertTrue(note.contains("""the target "the Join button" is not on the screen"""), note)
        assertTrue(note.contains("""{"action":"tap","reason":"Join","target":"the Join button"}"""), note)
    }

    // The queue after a compound

    private val searchThenTap = """{"action": "type", "target": "the search field", "text": "milk\n", "then": [""" +
        """{"action": "tap", "target": "the first result"}]}"""

    @Test
    fun theQueueWaitsForTheTypeWithATarget() = runTest {
        val locator = ScreenLocator(mapOf("the search field" to listOf(500, 100), "the first result" to listOf(500, 400)))
        val s = decider(listOf(searchThenTap), locator)

        val tap = s.decider.decide(input(screen(1)))
        val text = s.decider.decide(input(screen(2), ActionResult.Unchanged))
        val submit = s.decider.decide(input(screen(3), ActionResult.Ok))
        val result = s.decider.decide(input(screen(4), ActionResult.Ok))

        assertEquals(AgentAction.Tap(500, 100), action(tap))
        assertEquals(AgentAction.Type("milk"), action(text))
        assertEquals(AgentAction.Type("\n"), action(submit))
        assertEquals(AgentAction.Tap(500, 400), action(result))
        assertEquals(1, s.chat.requests.size)
    }

    @Test
    fun aFailedTextCheckSendsNeitherTheReturnNorTheQueue() = runTest {
        val locator = ScreenLocator(
            mapOf("the search field" to listOf(500, 100), "the first result" to listOf(500, 400)), typed = false,
        )
        val s = decider(listOf(searchThenTap, home), locator)
        s.decider.decide(input(screen(1)))
        s.decider.decide(input(screen(2), ActionResult.Ok))

        val next = s.decider.decide(input(screen(3), ActionResult.Ok))

        assertEquals(AgentAction.Home, action(next))
        assertEquals(listOf("the search field"), locator.requests.map { it.first })
        val note = lastPrompt(s.chat)
        assertTrue(note.contains(PromptText.restNotSent("the search field", "\n")), note)
        assertTrue(note.contains("""{"action":"tap","target":"the first result"}"""), note)
    }

    // find

    @Test
    fun aFindWhoseWordsShowGoesOnWithTheNextEntryInTheSameStep() = runTest {
        val reply = """{"action": "find", "text": "about", "plan": "1. About", "then": [{"action": "tap", "x": 500, "y": 600}]}"""
        val reader = FakeReader.lines(listOf("Settings", "General  ›  Ábout"))
        val s = decider(listOf(reply), reader = reader)

        val decision = s.decider.decide(input(screen(1)))

        assertEquals(StepDecision.Act(AgentDecision(AgentAction.Tap(500, 600), plan = "1. About")), decision)
        assertEquals(1, reader.screens.size)
        assertContentEquals(screen(1).jpeg, reader.screens.single().jpeg)
        assertEquals(1, s.chat.requests.size)
    }

    @Test
    fun aFindWhoseWordsShowAlreadyIsASkipThatSaysSo() = runTest {
        val s = decider(listOf("""{"action": "find", "text": "About"}"""), reader = FakeReader.lines(listOf("About")))

        val decision = s.decider.decide(input(screen(1)))

        assertEquals(PromptText.findShown("About", 0), assertIs<StepDecision.Skip>(decision).entry.result)
        assertEquals(1, s.chat.requests.size)
    }

    /** Words inside a longer word do not count: "Abo" is no word of "About". */
    @Test
    fun aFindSwipesWhileTheWordsAreOnlyPartOfAWord() = runTest {
        val s = decider(listOf("""{"action": "find", "text": "Abo"}"""), reader = FakeReader.lines(listOf("About")))
        assertEquals(AgentAction.Swipe(SwipeDirection.UP), action(s.decider.decide(input(screen(1)))))
    }

    @Test
    fun aFindSwipesUntilTheWordsShowThenTheNextEntryGoesOut() = runTest {
        val reply = """{"action": "find", "text": "About", "direction": "down", "then": [{"action": "tap", "target": "the About row"}]}"""
        val locator = ScreenLocator(mapOf("the About row" to listOf(500, 700)))
        val reader = FakeReader.lines(emptyList(), listOf("Fonts"), listOf("About"))
        val s = decider(listOf(reply), locator, reader)

        val first = s.decider.decide(input(screen(1)))
        val second = s.decider.decide(input(screen(2), ActionResult.Ok))
        val tap = s.decider.decide(input(screen(3), ActionResult.Ok))

        assertEquals(StepDecision.Act(AgentDecision(AgentAction.Swipe(SwipeDirection.DOWN), reason = "Find \"About\"")), first)
        assertEquals(AgentAction.Swipe(SwipeDirection.DOWN), action(second))
        assertEquals(AgentAction.Tap(500, 700), action(tap))
        assertTargets(listOf("the About row" to screen(3)), locator)
        assertEquals(1, s.chat.requests.size)
    }

    @Test
    fun aFindWhoseWordsShowAfterSwipesWithNothingQueuedAsksChat() = runTest {
        val reader = FakeReader.lines(emptyList(), listOf("About"))
        val s = decider(listOf("""{"action": "find", "text": "About"}""", home), reader = reader)
        s.decider.decide(input(screen(1)))

        val next = s.decider.decide(input(screen(2), ActionResult.Ok))

        assertEquals(AgentAction.Home, action(next))
        assertTrue(lastPrompt(s.chat).contains(PromptText.findShown("About", 1)))
    }

    private val findThenTap = """{"action": "find", "text": "About", "then": [{"action": "tap", "x": 500, "y": 600}]}"""

    @Test
    fun aFindEndsAtTheEndOfTheList() = runTest {
        val s = decider(listOf(findThenTap, home))
        val list = image(0.5)
        s.decider.decide(input(list))

        val next = s.decider.decide(input(list, ActionResult.Ok))

        assertEquals(AgentAction.Home, action(next))
        val note = lastPrompt(s.chat)
        assertTrue(note.contains("""Your find for "About" ended without the words after 1 swipe"""), note)
        assertTrue(note.contains("the list ends"), note)
        assertTrue(note.contains("""{"action":"tap","x":500,"y":600}"""), note)
    }

    @Test
    fun aFindEndsAfterSixSwipes() = runTest {
        val s = decider(listOf(findThenTap, home))
        var swipes = 0
        for (n in 1..6) {
            val decision = s.decider.decide(input(screen(n), if (n == 1) null else ActionResult.Ok))
            if (action(decision) == AgentAction.Swipe(SwipeDirection.UP)) swipes += 1
        }

        val next = s.decider.decide(input(screen(7), ActionResult.Ok))

        assertEquals(6, swipes)
        assertEquals(AgentAction.Home, action(next))
        assertEquals(2, s.chat.requests.size)
        assertTrue(lastPrompt(s.chat).contains("ended without the words after 6 swipes"))
    }

    @Test
    fun aFindEndsWhenTheScreenCannotBeRead() = runTest {
        val reader = FakeReader(listOf(Result.success(emptyList()), Result.failure(PhoneError("no text"))))
        val s = decider(listOf(findThenTap, home), reader = reader)
        s.decider.decide(input(screen(1)))

        val next = s.decider.decide(input(screen(2), ActionResult.Ok))

        assertEquals(AgentAction.Home, action(next))
        val note = lastPrompt(s.chat)
        assertTrue(note.contains("after 1 swipe: the screen could not be read (no text)"), note)
    }

    @Test
    fun aFindEndsWhenItsSwipeDidNotEndOk() = runTest {
        val reader = FakeReader.lines(emptyList())
        val s = decider(listOf(findThenTap, home), reader = reader)
        s.decider.decide(input(screen(1)))

        val next = s.decider.decide(input(screen(2), ActionResult.Unchanged))

        assertEquals(AgentAction.Home, action(next))
        assertEquals(1, reader.screens.size)
        assertTrue(lastPrompt(s.chat).contains("""the swipe ended with "ok, but the screen did not change""""))
    }

    // Strict scan

    @Test
    fun aReplyThatWasCutOffSendsNothing() = runTest {
        val cut = """{"action": "tap", "x": 500, "y": 140, "then": [{"action": "type", "text": "x"}, """
        val s = decider(listOf(cut, home))

        val decision = s.decider.decide(input(screen(1)))
        val next = s.decider.decide(input(screen(2)))

        assertEquals(StepDecision.Skip(HistoryEntry(cut, "parse error: ${ActionParseError.InvalidJson.message}")), decision)
        assertEquals(AgentAction.Home, action(next))
        assertEquals(2, s.chat.requests.size)
    }
}
