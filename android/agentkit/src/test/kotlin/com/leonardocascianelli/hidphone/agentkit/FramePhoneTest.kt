package com.leonardocascianelli.hidphone.agentkit

import com.leonardocascianelli.hidphone.framekit.FrameAuth
import com.leonardocascianelli.hidphone.framekit.FrameClient
import com.leonardocascianelli.hidphone.framekit.FrameMeta
import com.leonardocascianelli.hidphone.framekit.FrameOrientation
import com.leonardocascianelli.hidphone.framekit.FrameServer
import com.leonardocascianelli.hidphone.framekit.FrameStore
import java.util.Collections
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking

/** [FramePhone] against the real [FrameServer] on a free loopback port, with real time: the waits read the clock. */
class FramePhoneTest {
    private val server = FrameServer(FrameStore(), FrameServer.Options(port = 0, auth = FrameAuth.Token(TOKEN), lanAddress = { null }))
    private val background = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    /** Starts the server with one frame on it, as the screen before an action, and stops it after [body]. */
    private fun withServer(body: suspend CoroutineScope.(FrameClient) -> Unit) = runBlocking {
        server.start()
        publish("jpeg-1".encodeToByteArray())
        try {
            body(FrameClient(port = server.port!!, token = TOKEN))
        } finally {
            background.cancel()
            server.stop()
        }
    }

    private fun publish(jpeg: ByteArray, orientation: FrameOrientation = FrameOrientation.UP) {
        server.store.publish(FrameMeta(590, 1280, orientation)) { jpeg }
    }

    /** A phone with waits short enough for a test. */
    private fun phone(
        frames: FrameClient,
        settleBound: Duration = 300.milliseconds,
        settleQuiet: Duration = 100.milliseconds,
        execute: suspend (PlanStep) -> ActionResult,
    ): FramePhone {
        val waits = FramePhone.Waits(
            settleBound = settleBound, settleQuiet = settleQuiet, launchQuiet = settleQuiet,
            homeBound = 300.milliseconds, homeQuiet = 100.milliseconds,
        )
        return FramePhone(frames, NO_FRAMES, AwtImageCodec, waits, execute)
    }

    /** Publishes [jpegs] in turn, one every 25 ms, until the test ends or the job is cancelled. */
    private fun cycle(jpegs: List<ByteArray>): Job = background.launch {
        var index = 0
        while (true) {
            delay(25)
            publish(jpegs[index++ % jpegs.size])
        }
    }

    private suspend fun elapsed(body: suspend () -> Unit): Duration {
        val begin = TimeSource.Monotonic.markNow()
        body()
        return begin.elapsedNow()
    }

    @Test
    fun anActionAfterWhichNoFrameArrivesIsUnchanged() = withServer { frames ->
        assertEquals(ActionResult.Unchanged, phone(frames) { ActionResult.Ok }.perform(AgentAction.Tap(500, 500)))
    }

    @Test
    fun anActionFollowedByANewFrameIsOkAndTheScreenshotShowsIt() = withServer { frames ->
        val phone = phone(frames) {
            publish("jpeg-2".encodeToByteArray())
            ActionResult.Ok
        }
        assertEquals(ActionResult.Ok, phone.perform(AgentAction.Tap(500, 500)))
        assertContentEquals("jpeg-2".encodeToByteArray(), phone.screenshot().jpeg)
    }

    @Test
    fun theFirstResultThatIsNotOkEndsTheAction() = withServer { frames ->
        val ran = steps()
        val phone = phone(frames) { step ->
            ran += step
            ActionResult.Failed("bad argument")
        }
        val action = AgentAction.Type("a\nb")
        assertTrue(ActionPlanner.steps(action).size > 1)
        assertEquals(ActionResult.Failed("bad argument"), phone.perform(action))
        assertEquals(ActionPlanner.steps(action).take(1), ran.toList())
    }

    /** With the real waits: a still screen is what a `wait` waits for, so it neither reads as unchanged nor waits out
     * the settle bound. */
    @Test
    fun aWaitOnAStillScreenIsOk() = withServer { frames ->
        val phone = FramePhone(frames, NO_FRAMES, AwtImageCodec) { step ->
            if (step is PlanStep.Pause) delay(step.milliseconds.toLong())
            ActionResult.Ok
        }
        val took = elapsed { assertEquals(ActionResult.Ok, phone.perform(AgentAction.Wait(100))) }
        assertTrue(took < FramePhone.Waits().settleBound / 2, "took $took")
    }

    @Test
    fun noFrameServerGivesTheTextPassedIn() = withServer { frames ->
        server.stop()
        val phone = phone(frames) { ActionResult.Ok }
        assertEquals(NO_FRAMES, assertFailsWith<PhoneError> { phone.screenshot() }.message)
        assertEquals(NO_FRAMES, assertFailsWith<PhoneError> { phone.perform(AgentAction.Home) }.message)
    }

    /** The app in front redraws by itself, so a new frame arrives after a key that missed. */
    @Test
    fun aHomeThatLeavesTheAppInFrontIsSentOnceMore() = withServer { frames ->
        val app = makeScreen(0.8)
        val redrawn = makeScreen(0.8, band = 0.03)
        val homeScreen = makeScreen(0.2)
        publish(app)
        val ran = steps()
        val phone = phone(frames) { step ->
            ran += step
            publish(if (ran.size == 1) redrawn else homeScreen)
            ActionResult.Ok
        }
        assertEquals(ActionResult.Ok, phone.perform(AgentAction.Home))
        assertEquals(listOf(ActionPlanner.home, ActionPlanner.home), ran.toList())
        assertContentEquals(homeScreen, phone.screenshot().jpeg)
    }

    @Test
    fun aHomeThatShowsAnotherScreenIsSentOnce() = withServer { frames ->
        val homeScreen = makeScreen(0.2)
        publish(makeScreen(0.8))
        val ran = steps()
        val phone = phone(frames) { step ->
            ran += step
            publish(homeScreen)
            ActionResult.Ok
        }
        assertEquals(ActionResult.Ok, phone.perform(AgentAction.Home))
        assertEquals(listOf(ActionPlanner.home), ran.toList())
    }

    /** No frame after the first `home`, and the same screen after the second. */
    @Test
    fun aHomeThatNeverChangesTheScreenIsSentTwiceAndIsUnchanged() = withServer { frames ->
        val redrawn = makeScreen(0.8, band = 0.03)
        publish(makeScreen(0.8))
        val ran = steps()
        val phone = phone(frames) { step ->
            ran += step
            if (ran.size == 2) publish(redrawn)
            ActionResult.Ok
        }
        assertEquals(ActionResult.Unchanged, phone.perform(AgentAction.Home))
        assertEquals(listOf(ActionPlanner.home, ActionPlanner.home), ran.toList())
    }

    /** `back` is a key of the board, with the wait of any other action. */
    @Test
    fun aBackSendsItsKeyAndWaitsForTheScreen() = withServer { frames ->
        val ran = steps()
        val phone = phone(frames) { step ->
            ran += step
            publish(makeScreen(0.3))
            ActionResult.Ok
        }
        assertEquals(ActionResult.Ok, phone.perform(AgentAction.Back))
        assertEquals(ActionPlanner.steps(AgentAction.Back), ran.toList())
    }

    /** A text cursor blinks in one cell: the wait ends one quiet time after the first change, not at the bound. */
    @Test
    fun aCursorBlinkSettlesAfterOneQuietTime() = withServer { frames ->
        val field = makeCellScreen()
        val cursor = makeCellScreen(cells = listOf(12 to 20), ink = 0.4)
        publish(field)
        cycle(listOf(cursor, field))
        val phone = phone(frames, settleBound = 2.seconds, settleQuiet = 200.milliseconds) { ActionResult.Ok }
        val took = elapsed { assertEquals(ActionResult.Ok, phone.perform(AgentAction.Tap(500, 500))) }
        assertTrue(took < 800.milliseconds, "took $took")
    }

    /** A placeholder that pulses between two states over many cells is a change that goes on. */
    @Test
    fun aLargeChangeBetweenTwoStatesRunsToTheBound() = withServer { frames ->
        val dim = makeCellScreen()
        val bright = makeCellScreen(cells = (8 until 24).flatMap { column -> (10 until 14).map { column to it } }, ink = 0.9)
        publish(dim)
        cycle(listOf(bright, dim))
        val phone = phone(frames, settleBound = 600.milliseconds, settleQuiet = 200.milliseconds) { ActionResult.Ok }
        val took = elapsed { assertEquals(ActionResult.Ok, phone.perform(AgentAction.Tap(500, 500))) }
        assertTrue(took >= 600.milliseconds, "took $took")
    }

    /** The capture sends the still screen again during the pause; the wait ends with its pause. */
    @Test
    fun aWaitOnAScreenThatOnlyRepeatsEndsAfterThePause() = withServer { frames ->
        val field = makeCellScreen()
        publish(field)
        cycle(listOf(field))
        val phone = phone(frames, settleBound = 1500.milliseconds, settleQuiet = 500.milliseconds, execute = ::sleepingThroughPauses)
        val took = elapsed { assertEquals(ActionResult.Ok, phone.perform(AgentAction.Wait(100))) }
        assertTrue(took < 500.milliseconds, "took $took")
    }

    @Test
    fun aWaitWhoseScreenChangedWaitsForTheQuietScreen() = withServer { frames ->
        publish(makeCellScreen())
        val changed = makeCellScreen(cells = listOf(5 to 5, 6 to 5, 7 to 5))
        val phone = phone(frames, settleBound = 1500.milliseconds, settleQuiet = 300.milliseconds) { step ->
            sleepingThroughPauses(step)
            publish(changed)
            ActionResult.Ok
        }
        val took = elapsed { assertEquals(ActionResult.Ok, phone.perform(AgentAction.Wait(100))) }
        assertTrue(took >= 400.milliseconds, "took $took")
    }

    /** The touch build's units follow the phone's natural frame, so a tap turns with the screenshot's orientation. */
    @Test
    fun aTapTurnsWithTheOrientationOfTheScreenshot() = withServer { frames ->
        publish("jpeg-2".encodeToByteArray(), FrameOrientation.RIGHT)
        val ran = steps()
        val phone = phone(frames) { step ->
            ran += step
            ActionResult.Ok
        }
        phone.screenshot()
        phone.perform(AgentAction.Tap(100, 200))
        assertEquals(listOf<PlanStep>(PlanStep.Command("tap 26214 3277")), ran.toList())
    }

    /** Before the first screenshot, the newest frame tells the orientation. */
    @Test
    fun withoutAScreenshotTheNewestFrameTellsTheOrientation() = withServer { frames ->
        publish("jpeg-2".encodeToByteArray(), FrameOrientation.DOWN)
        val ran = steps()
        val phone = phone(frames) { step ->
            ran += step
            ActionResult.Ok
        }
        phone.perform(AgentAction.Tap(100, 200))
        assertEquals(listOf<PlanStep>(PlanStep.Command("tap 29490 26214")), ran.toList())
    }

    /** The points lie on the screenshot the model saw: after a turn they would land elsewhere. Keys still go out. */
    @Test
    fun aPointActionAfterTheScreenTurnedSendsNothing() = withServer { frames ->
        val ran = steps()
        val phone = phone(frames) { step ->
            ran += step
            ActionResult.Ok
        }
        phone.screenshot()
        publish("jpeg-2".encodeToByteArray(), FrameOrientation.LEFT)
        val refused = listOf(
            AgentAction.Tap(500, 500), AgentAction.Longpress(500, 500, 800), AgentAction.Drag(500, 800, 500, 200, 400),
            AgentAction.Swipe(SwipeDirection.UP),
        )
        for (action in refused) assertEquals(FramePhone.TURNED_SINCE_SCREENSHOT, phone.perform(action), "$action")
        assertEquals(emptyList(), ran.toList())
        phone.perform(AgentAction.Key("return"))
        assertEquals(listOf<PlanStep>(PlanStep.Command("key return")), ran.toList())
        phone.screenshot()
        phone.perform(AgentAction.Tap(100, 200))
        assertEquals(PlanStep.Command("tap 6553 29490"), ran.last())
    }

    @Test
    fun anOpenAppWithoutALauncherFailsAndSendsNothing() = withServer { frames ->
        val ran = steps()
        val phone = phone(frames) { step ->
            ran += step
            ActionResult.Ok
        }
        assertEquals(ActionResult.Failed("cannot open apps here"), phone.perform(AgentAction.OpenApp("Notes")))
        assertEquals(emptyList(), ran.toList())
    }

    @Test
    fun anOpenAppOfAMissingAppFailsSendsNothingAndRecordsIt() = withServer { frames ->
        val ran = steps()
        val apps = KnownApps()
        val launcher = ScriptedLauncher { null }
        val phone = phone(frames) { step ->
            ran += step
            ActionResult.Ok
        }
        phone.launcher = launcher
        phone.apps = apps
        assertEquals(
            ActionResult.Failed("no app named \"Notes\" is installed"),
            phone.perform(AgentAction.OpenApp("Notes")),
        )
        assertEquals(emptyList(), ran.toList())
        assertEquals(listOf("Notes"), launcher.opened)
        assertEquals(AppList(missing = listOf("Notes")), apps.list)
    }

    /** The prompt lists the names that the model wrote, so the found app is recorded under the model's name. */
    @Test
    fun anOpenAppThatTheLauncherStartsIsOkAndRecordsIt() = withServer { frames ->
        val ran = steps()
        val apps = KnownApps()
        val launcher = ScriptedLauncher {
            publish(makeScreen(0.3))
            "Google Keep - Notes"
        }
        val phone = phone(frames) { step ->
            ran += step
            ActionResult.Ok
        }
        phone.launcher = launcher
        phone.apps = apps
        assertEquals(ActionResult.Ok, phone.perform(AgentAction.OpenApp("keep")))
        assertEquals(emptyList(), ran.toList())
        assertEquals(AppList(installed = listOf("keep")), apps.list)
    }

    /** The launcher started an app that showed nothing new: the model must not read that as a launch. */
    @Test
    fun aLaunchThatChangesNothingIsUnchanged() = withServer { frames ->
        val phone = phone(frames) { ActionResult.Ok }
        phone.launcher = ScriptedLauncher { "Notes" }
        assertEquals(ActionResult.Unchanged, phone.perform(AgentAction.OpenApp("Notes")))
    }

    /** A tap would land on the agent's own screen. `home` and `open_app` are the ways out. */
    @Test
    fun withTheAgentsAppInFrontOnlyTheWaysOutAreSent() = withServer { frames ->
        val ran = steps()
        val launcher = ScriptedLauncher(onHome = { publish("home".encodeToByteArray()) }) {
            publish("launched".encodeToByteArray())
            it
        }
        val phone = phone(frames) { step ->
            ran += step
            publish("after-${ran.size}".encodeToByteArray())
            ActionResult.Ok
        }
        phone.launcher = launcher
        phone.ownAppInFront = { true }
        val refused = listOf(
            AgentAction.Tap(500, 500), AgentAction.Type("a"), AgentAction.Key("return"),
            AgentAction.Swipe(SwipeDirection.UP), AgentAction.Back,
        )
        for (action in refused) assertEquals(FramePhone.REFUSED_IN_OWN_APP, phone.perform(action))
        assertEquals(emptyList(), ran.toList())
        assertEquals(ActionResult.Ok, phone.perform(AgentAction.Home))
        assertEquals(ActionResult.Ok, phone.perform(AgentAction.OpenApp("Notes")))
        assertEquals(emptyList(), ran.toList())
        assertEquals(1, launcher.homes)
        assertEquals(listOf("Notes"), launcher.opened)
    }

    /** HIDPhone comes to the front between two commands of one action: the rest lands nowhere, and the result says
     * that the first part went out. */
    @Test
    fun theAgentsAppComingToTheFrontMidActionStopsTheRest() = withServer { frames ->
        val ran = steps()
        var inFront = false
        val phone = phone(frames) { step ->
            ran += step
            inFront = true
            ActionResult.Ok
        }
        phone.ownAppInFront = { inFront }
        val action = AgentAction.Type("a\nb")
        assertTrue(ActionPlanner.steps(action).size > 1)
        assertEquals(FramePhone.STOPPED_IN_OWN_APP, phone.perform(action))
        assertEquals(ActionPlanner.steps(action).take(1), ran.toList())
    }

    /** HIDPhone comes to the front after the first check, during the fetch of the frame before the action. */
    @Test
    fun theAgentsAppComingToTheFrontBeforeTheFirstCommandSendsNothing() = withServer { frames ->
        val ran = steps()
        var checks = 0
        val phone = phone(frames) { step ->
            ran += step
            ActionResult.Ok
        }
        phone.ownAppInFront = { ++checks > 1 }
        assertEquals(FramePhone.REFUSED_IN_OWN_APP, phone.perform(AgentAction.Tap(500, 500)))
        assertEquals(emptyList(), ran.toList())
    }

    /** A focused text field consumes the Escape of `key alt+escape`; the launcher's start leaves any app. */
    @Test
    fun aHomeThroughTheLauncherThatLeavesSendsNoKey() = withServer { frames ->
        publish(makeScreen(0.8))
        val homeScreen = makeScreen(0.2)
        val ran = steps()
        val launcher = ScriptedLauncher(onHome = { publish(homeScreen) }) { null }
        val phone = phone(frames) { step ->
            ran += step
            ActionResult.Ok
        }
        phone.launcher = launcher
        val trace = StepTrace()
        phone.trace = trace
        assertEquals(ActionResult.Ok, phone.perform(AgentAction.Home))
        assertEquals(emptyList(), ran.toList())
        assertEquals(1, launcher.homes)
        assertEquals(mapOf("end" to "left", "via" to "launcher"), trace.drain().single { it.name == "home" }.labels)
    }

    /** Android can refuse the start silently: the screen stays, and the second try sends the board's key. */
    @Test
    fun aHomeThroughTheLauncherThatStayedSendsTheKey() = withServer { frames ->
        publish(makeScreen(0.8))
        val homeScreen = makeScreen(0.2)
        val ran = steps()
        val launcher = ScriptedLauncher(onHome = { publish(makeScreen(0.8, band = 0.03)) }) { null }
        val phone = phone(frames) { step ->
            ran += step
            publish(homeScreen)
            ActionResult.Ok
        }
        phone.launcher = launcher
        val trace = StepTrace()
        phone.trace = trace
        assertEquals(ActionResult.Ok, phone.perform(AgentAction.Home))
        assertEquals(listOf(ActionPlanner.home), ran.toList())
        assertEquals(1, launcher.homes)
        assertEquals(mapOf("end" to "left", "via" to "launcher+key"), trace.drain().single { it.name == "home" }.labels)
    }

    /** A start that Android refuses with an error is a try that stayed. */
    @Test
    fun aHomeThatTheLauncherCannotStartSendsTheKey() = withServer { frames ->
        publish(makeScreen(0.8))
        val homeScreen = makeScreen(0.2)
        val ran = steps()
        val phone = phone(frames) { step ->
            ran += step
            publish(homeScreen)
            ActionResult.Ok
        }
        phone.launcher = ScriptedLauncher(onHome = { throw SecurityException("blocked") }) { null }
        assertEquals(ActionResult.Ok, phone.perform(AgentAction.Home))
        assertEquals(listOf(ActionPlanner.home), ran.toList())
    }

    /** Stop holds between the commands of one action (AGENTS.md rule 18). */
    @Test
    fun aCancelledActionSendsNoFurtherStep() = withServer { frames ->
        val ran = steps()
        val phone = phone(frames) { step ->
            ran += step
            cancelCurrentCoroutine()
            ActionResult.Ok
        }
        val action = AgentAction.Type("a\nb")
        val task = async { phone.perform(action) }
        assertFailsWith<CancellationException> { task.await() }
        assertEquals(ActionPlanner.steps(action).take(1), ran.toList())
    }

    /** Stop before the launcher answers: no app starts after it. */
    @Test
    fun aCancelledOpenAppStartsNoApp() = withServer { frames ->
        val launcher = ScriptedLauncher { it }
        val phone = phone(frames) { ActionResult.Ok }
        phone.launcher = launcher
        val task = async {
            cancelCurrentCoroutine()
            phone.perform(AgentAction.OpenApp("Notes"))
        }
        assertFailsWith<CancellationException> { task.await() }
        assertEquals(emptyList(), launcher.opened)
    }

    private companion object {
        const val TOKEN = "frame-phone-test"
        const val NO_FRAMES = "Start the capture again."

        fun steps(): MutableList<PlanStep> = Collections.synchronizedList(mutableListOf())
    }
}

/** An executor that sleeps through a pause and runs every other step at once. */
private suspend fun sleepingThroughPauses(step: PlanStep): ActionResult {
    if (step is PlanStep.Pause) delay(step.milliseconds.toLong())
    return ActionResult.Ok
}

/** A launcher that answers with [label], runs [onHome] for `home`, and records each name and home it got. */
private class ScriptedLauncher(
    private val onHome: () -> Unit = {},
    private val label: (String) -> String?,
) : AppLauncher {
    val opened: MutableList<String> = Collections.synchronizedList(mutableListOf())

    @Volatile
    var homes = 0
        private set

    override suspend fun open(name: String): String? {
        opened += name
        return label(name)
    }

    override suspend fun home() {
        homes += 1
        onHome()
    }
}
