package com.leonardocascianelli.hidphone.agentkit

import java.io.IOException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertTrue
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest

class AgentLoopTest {
    private val tap = AgentAction.Tap(100, 200)
    private val skip = StepDecision.Skip(HistoryEntry("nonsense", "parse error: No JSON object found."))

    private fun act(action: AgentAction): StepDecision = StepDecision.Act(AgentDecision(action))

    /** The events of a run. */
    private class EventLog {
        val events = mutableListOf<RunEvent>()
        val steps: List<StepRecord> get() = events.filterIsInstance<RunEvent.Step>().map { it.record }
    }

    /** Runs the loop in its own coroutine, so a test can cancel it without cancelling the test. */
    private suspend fun run(
        phone: FakePhone,
        decider: Decider,
        stepLimit: Int = 30,
        events: EventLog = EventLog(),
        ask: suspend (String) -> String? = { null },
        cancelFirst: Boolean = false,
        apps: KnownApps? = null,
        trace: StepTrace? = null,
    ): RunEnd {
        val loop = AgentLoop(phone, decider, stepLimit, apps, trace)
        var end: RunEnd? = null
        kotlinx.coroutines.coroutineScope {
            launch {
                if (cancelFirst) cancelCurrentCoroutine()
                end = loop.run("Turn on Wi-Fi", ask) { events.events += it }
            }.join()
        }
        return end!!
    }

    private fun assertStuck(end: RunEnd) {
        val stopped = assertIs<RunEnd.Stopped>(end)
        assertIs<StopReason.Stuck>(stopped.reason)
    }

    @Test
    fun doneEndsTheRunWithItsSummary() = runTest {
        val phone = FakePhone()
        val events = EventLog()
        val end = run(phone, FakeDecider(act(tap), act(AgentAction.Done("Wi-Fi is on"))), events = events)
        assertEquals(RunEnd.Done("Wi-Fi is on"), end)
        assertEquals(listOf<AgentAction>(tap), phone.performed)
        assertEquals(listOf(1, 2), events.steps.map { it.index })
        assertEquals(listOf("ok", "Wi-Fi is on"), events.steps.map { it.result })
    }

    @Test
    fun eachStepSeesTheScreenAndTheHistoryBeforeIt() = runTest {
        val phone = FakePhone(results = listOf(ActionResult.Unchanged))
        val decider = FakeDecider(act(tap), skip, act(AgentAction.Done("ok")))
        run(phone, decider)
        assertEquals(List(3) { "Turn on Wi-Fi" }, decider.inputs.map { it.goal })
        assertEquals(listOf(1, 2, 3), decider.inputs.map { it.screen.jpeg.single().toInt() })
        assertEquals(
            listOf(
                HistoryEntry(
                    """{"action":"tap","x":100,"y":200}""", "ok, but the screen did not change", ActionResult.Unchanged,
                ),
                HistoryEntry("nonsense", "parse error: No JSON object found."),
            ),
            decider.inputs[2].history,
        )
    }

    /** A decider reads how an action ended from `outcome`; a step that sent nothing to the phone has none. */
    @Test
    fun aPhoneActionsHistoryEntryCarriesItsOutcome() = runTest {
        val missing = ActionResult.Failed("no app named \"Spotify\" is installed")
        val decider = FakeDecider(
            act(AgentAction.OpenApp("Spotify")), act(AgentAction.AskUser("Which app?")), act(AgentAction.Done("ok")),
        )
        run(FakePhone(results = listOf(missing)), decider, ask = { "Music" })
        assertEquals(listOf(missing, null), decider.inputs[2].history.map { it.outcome })
    }

    @Test
    fun thePlanAndTheNotesOfAStepReachTheStepsAfterIt() = runTest {
        val decider = FakeDecider(
            StepDecision.Act(AgentDecision(AgentAction.Home, plan = "1. Go home 2. Open Maps", note = "The battery is at 40 %")),
            StepDecision.Act(AgentDecision(tap, note = "Maps shows Rome")),
            act(AgentAction.Done("ok")),
        )
        run(FakePhone(), decider)
        assertEquals(
            listOf(
                RunMemory(),
                RunMemory("1. Go home 2. Open Maps", listOf("The battery is at 40 %")),
                RunMemory("1. Go home 2. Open Maps", listOf("The battery is at 40 %", "Maps shows Rome")),
            ),
            decider.inputs.map { it.memory },
        )
    }

    /** The phone writes the app list while it acts, so each step reads it anew. */
    @Test
    fun eachStepSeesTheAppListAsItIsThen() = runTest {
        val apps = KnownApps(listOf("Maps"))
        val decider = FakeDecider(
            listOf(
                {
                    apps.absent("Spotify")
                    StepDecision.Act(AgentDecision(AgentAction.OpenApp("Spotify")))
                },
                { StepDecision.Act(AgentDecision(AgentAction.Done("ok"))) },
            ),
        )
        run(FakePhone(), decider, apps = apps)
        assertEquals(
            listOf(AppList(listOf("Maps")), AppList(listOf("Maps"), listOf("Spotify"))),
            decider.inputs.map { it.apps },
        )
    }

    /** A new note each step does not make the same action another one. */
    @Test
    fun theSameActionWithOtherNotesIsStuck() = runTest {
        val decisions = listOf("a", "b", "c").map { StepDecision.Act(AgentDecision(tap, note = "note $it")) }
        val phone = FakePhone(results = List(3) { ActionResult.Unchanged })
        assertStuck(run(phone, FakeDecider(decisions[0], decisions[1], decisions[2], act(AgentAction.Home))))
        assertEquals(3, phone.performed.size)
    }

    @Test
    fun anAnswerBecomesTheResultOfTheQuestion() = runTest {
        val decider = FakeDecider(act(AgentAction.AskUser("Which network?")), act(AgentAction.Done("ok")))
        val end = run(FakePhone(), decider, ask = { if (it == "Which network?") "Home" else null })
        assertEquals(RunEnd.Done("ok"), end)
        assertEquals("the user answered: Home", decider.inputs[1].history.last().result)
    }

    @Test
    fun noAnswerEndsTheRunAfterItsStep() = runTest {
        val phone = FakePhone()
        val events = EventLog()
        val end = run(phone, FakeDecider(act(AgentAction.AskUser("Which network?")), act(tap)), events = events)
        assertEquals(RunEnd.Stopped(StopReason.Unanswered("Which network?")), end)
        assertTrue(phone.performed.isEmpty())
        assertEquals(listOf("no answer"), events.steps.map { it.result })
    }

    @Test
    fun giveUpEndsTheRunWithoutThePhone() = runTest {
        val phone = FakePhone()
        val events = EventLog()
        val end = run(phone, FakeDecider(act(tap), act(AgentAction.GiveUp("This phone has no Camera app."))), events = events)
        assertEquals(RunEnd.Stopped(StopReason.GaveUp("This phone has no Camera app.")), end)
        assertEquals(listOf<AgentAction>(tap), phone.performed)
        assertEquals(listOf("ok", "This phone has no Camera app."), events.steps.map { it.result })
    }

    /** The phone returns although the run was stopped while it acted, or throws as the app's phone does. */
    @Test
    fun anActionStoppedWhileItRanIsStillAStep() = runTest {
        for (performError in listOf(null, PhoneError("no frames arrive"))) {
            val phone = FakePhone(performError = performError, onPerform = { cancelCurrentCoroutine() })
            val events = EventLog()
            val end = run(phone, FakeDecider(act(tap)), events = events)
            assertEquals(RunEnd.Stopped(StopReason.Cancelled), end)
            assertEquals(listOf<AgentAction>(tap), phone.performed)
            assertEquals(listOf(act(tap)), events.steps.map { it.decision })
            assertEquals(
                listOf(if (performError == null) "ok" else "unknown: the run was stopped"),
                events.steps.map { it.result },
            )
        }
    }

    @Test
    fun noAnswerAfterStopIsACancellation() = runTest {
        val end = run(FakePhone(), FakeDecider(act(AgentAction.AskUser("Which?"))), ask = {
            cancelCurrentCoroutine()
            null
        })
        assertEquals(RunEnd.Stopped(StopReason.Cancelled), end)
    }

    @Test
    fun aCancelledRunTakesNoStep() = runTest {
        val phone = FakePhone()
        val end = run(phone, FakeDecider(act(tap)), cancelFirst = true)
        assertEquals(RunEnd.Stopped(StopReason.Cancelled), end)
        assertEquals(0, phone.screenshots)
    }

    @Test
    fun cancellationAfterAStepEndsTheRunBeforeTheNext() = runTest {
        val phone = FakePhone()
        val loop = AgentLoop(phone, FakeDecider(act(AgentAction.Home), act(AgentAction.Home)))
        var end: RunEnd? = null
        // `onEvent` runs outside the loop's cancellation, so the user's Stop cancels the run's coroutine from outside.
        lateinit var job: kotlinx.coroutines.Job
        job = launch { end = loop.run("g", { null }) { if (it is RunEvent.Step) job.cancel() } }
        job.join()
        assertEquals(RunEnd.Stopped(StopReason.Cancelled), end)
        assertEquals(1, phone.screenshots)
        assertEquals(listOf<AgentAction>(AgentAction.Home), phone.performed)
    }

    /** A decider that returns although its coroutine was cancelled, and one that throws what a cancelled request throws. */
    @Test
    fun cancellationDuringADecisionPerformsNoAction() = runTest {
        for (throwsIo in listOf(false, true)) {
            val phone = FakePhone()
            val decider = FakeDecider(
                listOf({
                    cancelCurrentCoroutine()
                    if (throwsIo) throw IOException("Canceled")
                    StepDecision.Act(AgentDecision(tap))
                }),
            )
            assertEquals(RunEnd.Stopped(StopReason.Cancelled), run(phone, decider))
            assertTrue(phone.performed.isEmpty())
        }
    }

    @Test
    fun aPhoneErrorEndsTheRunAfterItsStep() = runTest {
        val events = EventLog()
        val end = run(FakePhone(performError = PhoneError("the board is not connected")), FakeDecider(act(tap)), events = events)
        assertEquals(RunEnd.Stopped(StopReason.Phone("the board is not connected")), end)
        assertEquals(listOf("unknown: the board is not connected"), events.steps.map { it.result })
    }

    @Test
    fun aScreenshotErrorEndsTheRun() = runTest {
        val decider = FakeDecider(act(tap))
        val end = run(FakePhone(screenshotError = PhoneError("the capture ended")), decider)
        assertEquals(RunEnd.Stopped(StopReason.Phone("the capture ended")), end)
        assertTrue(decider.inputs.isEmpty())
    }

    @Test
    fun aDeciderErrorEndsTheRun() = runTest {
        val phone = FakePhone()
        val end = run(phone, FakeDecider(listOf({ throw ModelClientError.Http(401, "bad key") })))
        assertEquals(RunEnd.Stopped(StopReason.Model("Model server error 401: bad key")), end)
        assertTrue(phone.performed.isEmpty())
    }

    @Test
    fun theStepLimitEndsTheRun() = runTest {
        val phone = FakePhone()
        val end = run(phone, FakeDecider(act(AgentAction.Home), act(tap), skip, act(AgentAction.Home)), stepLimit = 4)
        assertEquals(RunEnd.Stopped(StopReason.StepLimit(4)), end)
        assertEquals(listOf(AgentAction.Home, tap, AgentAction.Home), phone.performed)
    }

    @Test
    fun aStepLimitBelowOneRunsOneStep() = runTest {
        val phone = FakePhone()
        val end = run(phone, FakeDecider(act(AgentAction.Home)), stepLimit = 0)
        assertEquals(RunEnd.Stopped(StopReason.StepLimit(1)), end)
        assertEquals(listOf<AgentAction>(AgentAction.Home), phone.performed)
    }

    @Test
    fun threeSkipsInARowAreStuck() = runTest {
        val events = EventLog()
        val home = act(AgentAction.Home)
        assertStuck(run(FakePhone(), FakeDecider(skip, skip, home, skip, skip, skip, home), events = events))
        assertEquals(6, events.steps.size)
    }

    @Test
    fun threeIdenticalUnchangedActionsAreStuck() = runTest {
        val u = ActionResult.Unchanged
        val phone = FakePhone(results = listOf(u, u, ActionResult.Ok, u, u, u))
        assertStuck(run(phone, FakeDecider(act(tap))))
        assertEquals(6, phone.performed.size)
    }

    /** The model rewords its reason each step, and the locator places one target a few units apart. */
    @Test
    fun theSameTargetWithOtherReasonsAndPointsIsStuck() = runTest {
        val row = Grounding("the Wi-Fi row", 0.9, null)
        val decisions = listOf(Triple(500, 300, "Open Wi-Fi"), Triple(503, 298, "Try again"), Triple(498, 301, "Once more"))
            .map { (x, y, reason) -> StepDecision.Act(AgentDecision(AgentAction.Tap(x, y), reason = reason, grounding = row)) }
        val phone = FakePhone(results = List(3) { ActionResult.Unchanged })
        assertStuck(run(phone, FakeDecider(decisions[0], decisions[1], decisions[2], act(AgentAction.Home))))
        assertEquals(3, phone.performed.size)
    }

    @Test
    fun anActionThatKeepsFailingIsStuck() = runTest {
        val phone = FakePhone(results = List(3) { ActionResult.Failed("err not ready") })
        assertStuck(run(phone, FakeDecider(act(tap), act(tap), act(tap), act(AgentAction.Home))))
        assertEquals(3, phone.performed.size)
    }

    @Test
    fun differentUnchangedActionsAreNotStuck() = runTest {
        val phone = FakePhone(results = List(6) { ActionResult.Unchanged })
        val other = AgentAction.Tap(101, 200)
        val end = run(
            phone, FakeDecider(act(tap), act(other), act(tap), act(other), act(tap), act(other)), stepLimit = 6,
        )
        assertEquals(RunEnd.Stopped(StopReason.StepLimit(6)), end)
    }

    @Test
    fun waitDoesNotCount() = runTest {
        val phone = FakePhone(results = List(5) { ActionResult.Unchanged })
        val end = run(phone, FakeDecider(act(AgentAction.Wait(1000))), stepLimit = 5)
        assertEquals(RunEnd.Stopped(StopReason.StepLimit(5)), end)
    }

    @Test
    fun waitDoesNotBreakARowOfUnchangedActions() = runTest {
        val wait = act(AgentAction.Wait(500))
        val phone = FakePhone(results = List(5) { ActionResult.Unchanged })
        assertStuck(run(phone, FakeDecider(act(tap), wait, act(tap), wait, act(tap), act(AgentAction.Home))))
        assertEquals(5, phone.performed.size)
    }

    @Test
    fun eachStepGetsTheTraceEventsOfItsOwnTime() = runTest {
        val trace = StepTrace()
        val first = act(tap)
        val second = act(AgentAction.Done("Wi-Fi is on"))
        val decider = FakeDecider(
            listOf(
                {
                    trace.add(TraceEvent("decide 1", 1.0))
                    first
                },
                {
                    trace.add(TraceEvent("decide 2", 1.0))
                    second
                },
            ),
        )
        val phone = FakePhone(onPerform = { trace.add(TraceEvent("act 1", 1.0)) })
        val events = EventLog()
        run(phone, decider, events = events, trace = trace)
        assertEquals(listOf(listOf("decide 1", "act 1"), listOf("decide 2")), events.steps.map { s -> s.trace.map { it.name } })
    }
}
