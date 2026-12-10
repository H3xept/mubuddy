package com.leonardocascianelli.hidphone.agentkit

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class PromptBuilderTest {
    private fun input(
        goal: String = "g",
        history: List<HistoryEntry> = emptyList(),
        memory: RunMemory = RunMemory(),
        apps: AppList = AppList(),
    ) = StepInput(goal, testScreen, history, memory, apps)

    private fun system(pointing: Pointing) = PromptBuilder(pointing).build(input()).system

    @Test
    fun systemPromptDescribesEveryAction() {
        for (pointing in Pointing.entries) {
            val system = system(pointing)
            for (name in AgentAction.names) assertTrue("{\"action\": \"$name\"" in system, "$pointing misses $name")
        }
    }

    /** The prompts speak of an Android phone (docs/protocol.md section 3, "On Android"). */
    @Test
    fun everyPromptSpeaksOfAnAndroidPhone() {
        val prompts = Pointing.entries.map(::system) + PromptText.planSystem
        for (prompt in prompts) {
            assertTrue("Android phone" in prompt)
            for (word in listOf("iPhone", "iOS", "Spotlight", "Dynamic Island", "AssistiveTouch", "Safari", "cmd+a")) {
                assertFalse(word in prompt, "the prompt says $word")
            }
        }
    }

    @Test
    fun targetPromptAsksForATargetAndNoCoordinatesForATap() {
        val system = system(Pointing.TARGET)
        assertTrue("""{"action": "tap", "target": TARGET}""" in system)
        assertTrue("""{"action": "longpress", "target": TARGET, "ms": MS}""" in system)
        assertFalse(""""x": X, "y": Y""" in system)
    }

    /** Each example reply of a system prompt passes the parser of its pointing mode, and one of them carries `then`. */
    @Test
    fun systemPromptExamplesParseAndShowThen() {
        for (pointing in Pointing.entries) {
            val examples = system(pointing).lines().filter { it.startsWith("Example: ") }.map { it.removePrefix("Example: ") }

            val replies = examples.map { ActionParser.reply(it, pointing) }

            assertTrue(replies.size >= 2)
            assertTrue(replies.any { it.then.isNotEmpty() })
        }
    }

    @Test
    fun firstStepHasGoalAndNoHistory() {
        val user = PromptBuilder().build(input(goal = "Turn on Wi-Fi")).user
        assertTrue(user.startsWith("Goal: Turn on Wi-Fi\n"))
        assertTrue("Steps so far: none." in user)
    }

    @Test
    fun listsOnlyTheLastStepsWithTheirNumbers() {
        val history = (1..10).map { HistoryEntry("action$it", "result$it") }

        val user = PromptBuilder().build(input(history = history)).user

        assertTrue("(2 earlier steps not shown)" in user)
        assertFalse("action2 " in user)
        assertTrue("3. action3 -> result3\n" in user)
        assertTrue("10. action10 -> result10\n" in user)
    }

    /** A reply with `then` fills the steps fast, and the model must not lose what the user said. */
    @Test
    fun keepsTheUsersAnswersFromTheStepsNotShown() {
        val history = (1..12).map { HistoryEntry("action$it", "ok") }.toMutableList()
        history[1] = HistoryEntry("""{"action":"ask_user","question":"Which size?"}""", "the user answered: XL")

        val user = PromptBuilder().build(input(history = history)).user

        assertTrue("""2. {"action":"ask_user","question":"Which size?"} -> the user answered: XL""" in user)
        assertFalse("action3 " in user)
        assertTrue("12. action12 -> ok" in user)
        assertTrue(user.indexOf("the user answered: XL") < user.indexOf("5. action5"))
    }

    @Test
    fun historyEntryFromDecisionUsesContractJson() {
        val entry = HistoryEntry(AgentDecision(AgentAction.Tap(5, 6)), "ok")
        val user = PromptBuilder().build(input(history = listOf(entry))).user
        assertTrue("""1. {"action":"tap","x":5,"y":6} -> ok""" in user)
    }

    @Test
    fun cutsLongHistoryActions() {
        val raw = "z".repeat(1000)
        val user = PromptBuilder().build(input(history = listOf(HistoryEntry(raw, "parse error")))).user
        assertTrue("1. " + "z".repeat(300) + "... -> parse error" in user)
    }

    @Test
    fun showsThePlanTheNotesAndTheAppsBetweenTheGoalAndTheSteps() {
        val memory = RunMemory("1. Open Amazon 2. Search", listOf("Price 12 €", "Order 112-7"))
        val apps = AppList(listOf("Maps", "Amazon"), listOf("Spotify"))
        val history = listOf(HistoryEntry("action1", "ok"))

        val user = PromptBuilder().build(input(history = history, memory = memory, apps = apps)).user

        val lines = listOf(
            "Goal: g", "Your plan: 1. Open Amazon 2. Search", "Your notes:\n- Price 12 €\n- Order 112-7\n",
            """Apps that open_app found on this phone before: "Maps", "Amazon"""",
            """No such app, as open_app found in this run: "Spotify"""", "Steps so far",
        )
        val positions = lines.map { line -> user.indexOf(line).also { assertTrue(it >= 0, "missing $line") } }
        assertEquals(positions.sorted(), positions)
    }

    @Test
    fun leavesOutEachEmptyBlock() {
        val empty = PromptBuilder().build(input()).user
        val partial = PromptBuilder().build(
            input(memory = RunMemory(notes = listOf("Price 12 €")), apps = AppList(missing = listOf("Spotify"))),
        ).user

        for (marker in listOf("Your plan", "Your notes", "Apps that open_app found", "No such app")) {
            assertFalse(marker in empty, "unexpected $marker")
        }
        assertFalse("Your plan" in partial)
        assertTrue("Your notes:\n- Price 12 €" in partial)
        assertFalse("Apps that open_app found" in partial)
        assertTrue("No such app" in partial)
    }

    /** An app name is text that a model wrote, so a quote in it must not end the list. */
    @Test
    fun quotesAppNamesAsJson() {
        val user = PromptBuilder().build(input(apps = AppList(installed = listOf("""Bob's "Shop"""")))).user
        assertTrue("""found on this phone before: "Bob's \"Shop\""""" in user)
    }

    /** A reply's plan and note go into the memory once, cut, and the newest notes stay. */
    @Test
    fun theMemoryKeepsThePlanAndTheNewestNotes() {
        var memory = RunMemory()
        memory = memory.updated(plan = "  1. Open  ", note = null)
        memory = memory.updated(plan = " ", note = "x".repeat(300))
        assertEquals("1. Open", memory.plan)
        assertEquals(listOf("x".repeat(200)), memory.notes)
        for (n in 1..9) memory = memory.updated(null, "note $n")
        memory = memory.updated(null, "note 9")
        assertEquals((2..9).map { "note $it" }, memory.notes)
    }
}
