package com.leonardocascianelli.hidphone.agentkit

import com.leonardocascianelli.hidphone.framekit.FrameClient
import com.leonardocascianelli.hidphone.framekit.JpegFrame
import com.leonardocascianelli.hidphone.framekit.ScreenChange
import com.leonardocascianelli.hidphone.framekit.settle
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.DurationUnit
import kotlin.time.TimeSource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

/**
 * The [Phone] whose screen a frame server shows: the app's own capture on the phone. It runs the steps that
 * [ActionPlanner] makes of an action through an executor, the one part that differs between the app and the rig: the
 * app's sends board commands.
 *
 * `open_app` sends no board command: [launcher] starts the app (docs/protocol.md section 3, "On Android"). With a
 * launcher, the first try of `home` sends none either: see [home].
 *
 * @param noFrames the text of the [PhoneError] when the frame server does not answer or has no frame. The user reads
 *   it, so it says how to bring the frames back.
 * @param codec decodes frames for [SameScreen].
 * @param execute runs one step and tells how it ended; [ActionResult.Ok] when it ran. Throws [PhoneError] when no
 *   later action can work either, for example when the board is not connected.
 */
class FramePhone internal constructor(
    private val frames: FrameClient,
    private val noFrames: String,
    private val codec: ImageCodec,
    private val waits: Waits,
    private val execute: suspend (PlanStep) -> ActionResult,
) : Phone {
    constructor(
        frames: FrameClient,
        noFrames: String,
        codec: ImageCodec,
        execute: suspend (PlanStep) -> ActionResult,
    ) : this(frames, noFrames, codec, Waits(), execute)

    /**
     * Starts the app of `open_app`, and the home screen on the first try of `home`. Null: `open_app` fails with
     * "cannot open apps here", and `home` sends the board's key on each try.
     */
    var launcher: AppLauncher? = null

    /**
     * Says whether the agent's own app is in front of the phone. While it is, only `home`, `open_app` and `wait` are
     * sent: a tap would land on the agent's own screen, on its Stop button too. Null: every action is sent.
     */
    var ownAppInFront: (suspend () -> Boolean)? = null

    /** Gets what `open_app` found. Null: nothing is recorded. */
    var apps: KnownApps? = null

    /** Gets what each action's time went into: `commands`, `launch`, `settle`, `home`. Null: nothing is traced. */
    var trace: StepTrace? = null

    /** Where the last action left the mouse pointer, as far as the phone knows. */
    @Volatile
    private var pointer: ScreenPoint? = null

    /** How long each wait of an action lasts. */
    internal data class Waits(
        /** The whole wait after an action. A frame shows a change 0.1 to 0.6 s after the board's reply
         * (docs/simulator.md). The bound is 5 times the latest first frame and ends the wait during a video or a
         * spinner; it is also what an action that changed nothing costs. */
        val settleBound: Duration = 3.seconds,
        /** The quiet time after every action except `open_app`. During an animation frames arrive 0.2 s apart, the
         * interval of the default 5 fps cap, so 0.5 s is 2.5 frame intervals. Not measured on the phone: the
         * `settle` event of the trace shows whether a screen still changed after the wait ended. */
        val settleQuiet: Duration = 500.milliseconds,
        /** The quiet time after `open_app`. An app that loads pauses longer than an animation: Settings on the rig
         * sent its launch in bursts 0.8 s apart. */
        val launchQuiet: Duration = 1.seconds,
        /** The quiet time when the first frame after an action changed nothing but the pointer's place. The pointer
         * moves at once and the screen's own change can follow up to 0.6 s after the board's reply, so the shorter
         * [settleQuiet] could end the wait between the two. */
        val pointerQuiet: Duration = 800.milliseconds,
        /** The wait of the check after a `home`. On the iPhone 16, Safari left the screen 0.78 to 0.90 s after the
         * board's reply (docs/spikes.md), so the bound of 1.5 s covers the animation, and the home screen does not
         * load in bursts as an app does: a quiet time of 0.5 s ends the animation. Twice the bound is what a `home`
         * on the home screen costs. */
        val homeBound: Duration = 1500.milliseconds,
        val homeQuiet: Duration = 500.milliseconds,
    )

    override suspend fun screenshot(): Screenshot {
        val frame = framesCall { frames.frame(0, FIRST_FRAME_WAIT) } ?: throw PhoneError(noFrames)
        return frame.screenshot
    }

    /**
     * Runs the steps of [action] and returns the first result that is not ok at once: the next screenshot shows what
     * it did. Otherwise waits until the screen is quiet, counting only the frames that [ScreenWatch] counts as a
     * change since the frame before the action; [ActionResult.Unchanged] when none arrived within the bound. On the
     * phone a tap moves the mouse pointer, so a tap is almost never unchanged.
     *
     * A `wait` is never unchanged. After its pause it compares the newest frame with the frame before, and waits for
     * a quiet screen only when that frame counts as a change: on a still screen the bound would only make it longer,
     * and a change that came and went during the pause does not make it longer either.
     *
     * While [ownAppInFront] says yes, only `home`, `open_app` and `wait` are sent; every other action, `back` too,
     * fails with [REFUSED_IN_OWN_APP]. The app can come to the front at any moment, during the frame fetch or between
     * the commands of one action (the chunks of a `type`), so the check runs again before each step of such an
     * action: a step after the first that it stops ends the action with [STOPPED_IN_OWN_APP], since the earlier steps
     * went out. Every `home` runs with the check of [home]. A coroutine cancelled during an action sends no further
     * step and throws `CancellationException` (AGENTS.md rule 18).
     */
    override suspend fun perform(action: AgentAction): ActionResult {
        val guarded = when (action) {
            AgentAction.Home -> {
                // The key of `home` leaves the app, and the user may move the pointer in the app that opens.
                pointer = null
                return home()
            }
            is AgentAction.OpenApp -> {
                pointer = null
                return openApp(action.appName)
            }
            is AgentAction.Wait -> false
            else -> {
                if (inOwnApp()) return REFUSED_IN_OWN_APP
                true
            }
        }
        val before = latestFrame()
        val pointerBefore = pointer
        val pointerAfter = pointer(action) ?: pointerBefore
        val watch = ScreenWatch(codec, before, pointerBefore, pointerAfter)
        // A command that failed can leave the pointer anywhere on its way.
        pointer = null
        run(ActionPlanner.steps(action), guarded)?.let { return it }
        pointer = pointerAfter
        if (action is AgentAction.Wait) {
            val newest = latestFrame()
            if (newest == null || newest.seq == before?.seq || !watch.counts(newest)) return ActionResult.Ok
            framesCall { frames.settle(newest, waits.settleBound, waits.settleQuiet) { watch.counts(it) } }
            return ActionResult.Ok
        }
        return settle(before?.seq ?: 0, watch, waits.settleQuiet)
    }

    /**
     * `open_app`: [launcher] looks the name up among the apps that the launcher shows and starts the one it names.
     * Found: the name is recorded as installed, and the wait after the launch has the quiet time of a loading app,
     * counting the changes since the frame before the launch. Not found: nothing is sent, and the name is recorded as
     * missing, so that later prompts list it.
     */
    private suspend fun openApp(name: String): ActionResult {
        val launcher = launcher ?: return ActionResult.Failed("cannot open apps here")
        val before = latestFrame()
        currentCoroutineContext().ensureActive()
        val start = TimeSource.Monotonic.markNow()
        val label = launcher.open(name)
        trace?.add("launch", start, labels = mapOf("end" to if (label == null) "missing" else "started"))
        if (label == null) {
            apps?.absent(name)
            return ActionResult.Failed("no app named \"$name\" is installed")
        }
        // The prompt lists the names that the model wrote, as `KnownApps` keeps them.
        apps?.found(name)
        return settle(before?.seq ?: 0, ScreenWatch(codec, before), waits.launchQuiet)
    }

    /**
     * Runs [steps] in order. The first result that is not ok, or null when every step ran. [guarded]: before each
     * step, an [ownAppInFront] that says yes ends the run with the refusal.
     */
    private suspend fun run(steps: List<PlanStep>, guarded: Boolean = false): ActionResult? {
        val start = TimeSource.Monotonic.markNow()
        try {
            for ((index, step) in steps.withIndex()) {
                currentCoroutineContext().ensureActive()
                if (guarded && inOwnApp()) return if (index == 0) REFUSED_IN_OWN_APP else STOPPED_IN_OWN_APP
                val result = send(step)
                if (result != ActionResult.Ok) return result
            }
            return null
        } finally {
            trace?.add("commands", start, mapOf("steps" to steps.size.toDouble()))
        }
    }

    private suspend fun inOwnApp(): Boolean = ownAppInFront?.invoke() == true

    /** Hands one step to the executor, unless the coroutine was cancelled. */
    private suspend fun send(step: PlanStep): ActionResult {
        currentCoroutineContext().ensureActive()
        return execute(step)
    }

    /**
     * Leaves the app in front and waits until the screen is quiet. With a [launcher] the first try starts the home
     * screen without the board: Android's Alt+Escape reaches HOME only as a fallback of the key character map, and a
     * focused text field, such as a search field, consumes the Escape first, while the start leaves any app. The
     * second try sends the board's key [ActionPlanner.home], for when Android refused the start. Without a launcher
     * both tries send the key.
     *
     * After each try the screen is checked: a new frame does not prove that the app left, because the app in front
     * can redraw by itself, as HIDPhone does during a run. So [SameScreen] compares the frame from before with the
     * quiet one, and the next try follows when the screen stayed. [ActionResult.Unchanged] when the screen stayed
     * after the last try too: the phone was on the home screen already, or every try missed. The trace's `via` says
     * how each try went: `launcher`, `key`, or both joined by `+`.
     */
    private suspend fun home(): ActionResult {
        val start = TimeSource.Monotonic.markNow()
        val via = mutableListOf<String>()
        fun traced(result: ActionResult): ActionResult {
            trace?.add(
                "home", start, mapOf("tries" to via.size.toDouble()),
                mapOf("end" to if (result == ActionResult.Ok) "left" else "stayed", "via" to via.joinToString("+")),
            )
            return result
        }
        val before = latestFrame()
        var seen = before?.seq ?: 0
        repeat(HOME_TRIES) { index ->
            val launcher = launcher
            if (index == 0 && launcher != null) {
                currentCoroutineContext().ensureActive()
                via += "launcher"
                try {
                    launcher.home()
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    // Android refused the start: the key of the next try is the way out.
                    return@repeat
                }
            } else {
                val result = send(ActionPlanner.home)
                if (result != ActionResult.Ok) return result
                via += "key"
            }
            val frame = when (val change = framesCall { frames.settle(seen, waits.homeBound, waits.homeQuiet) }) {
                ScreenChange.Unchanged -> return@repeat
                is ScreenChange.Settled -> change.frame
                is ScreenChange.Changing -> change.frame
            }
            // With no frame from before, nothing says that the screen stayed.
            if (before == null || !SameScreen.holds(before.jpeg, frame.jpeg, codec)) return traced(ActionResult.Ok)
            seen = frame.seq
        }
        return traced(ActionResult.Unchanged)
    }

    /** The newest frame without a wait; null when the server has none yet. */
    private suspend fun latestFrame(): JpegFrame? = framesCall { frames.frame(0, Duration.ZERO) }

    /**
     * Waits until the screen is quiet after an action, counting the frames after [seq] that [watch] counts.
     * [ActionResult.Unchanged] when none came within the bound. The quiet time is [quiet], or [Waits.pointerQuiet] if
     * that is longer and the first counted frame changed only the pointer's place. So the wait has two parts: up to
     * the first counted frame, and from that frame to the quiet screen.
     */
    private suspend fun settle(seq: Long, watch: ScreenWatch, quiet: Duration): ActionResult {
        val start = TimeSource.Monotonic.markNow()
        var lastCounted = start
        fun seconds(mark: TimeSource.Monotonic.ValueTimeMark): Double = (mark - start).toDouble(DurationUnit.SECONDS)
        fun traced(end: String, first: TimeSource.Monotonic.ValueTimeMark?) {
            val numbers = mutableMapOf(
                "seen" to watch.seen.toDouble(),
                "counted" to watch.counted.toDouble(),
                "spot_ignored" to watch.ignoredAtSpot.toDouble(),
            )
            val labels = mutableMapOf("end" to end)
            if (first != null) {
                numbers["first_s"] = seconds(first)
                numbers["last_s"] = seconds(lastCounted)
                labels["first"] = if (watch.firstWasPointerOnly) "pointer" else "screen"
            }
            trace?.add("settle", start, numbers, labels)
        }
        val first = framesCall { frames.settle(seq, waits.settleBound, Duration.ZERO) { watch.counts(it) } }
        if (first !is ScreenChange.Settled) {
            traced("unchanged", null)
            return ActionResult.Unchanged
        }
        val firstAt = TimeSource.Monotonic.markNow()
        lastCounted = firstAt
        val quietTime = if (watch.firstWasPointerOnly) maxOf(quiet, waits.pointerQuiet) else quiet
        val rest = framesCall {
            frames.settle(first.frame, waits.settleBound - (firstAt - start), quietTime) {
                if (!watch.counts(it)) return@settle false
                lastCounted = TimeSource.Monotonic.markNow()
                true
            }
        }
        traced(if (rest is ScreenChange.Settled) "settled" else "changing", firstAt)
        return ActionResult.Ok
    }

    /**
     * A frame server that does not answer, or answers with an error, means that the capture ended: the user stopped
     * it, or the system did.
     */
    private suspend fun <T> framesCall(body: suspend () -> T): T = try {
        body()
    } catch (error: CancellationException) {
        throw error
    } catch (_: Exception) {
        throw PhoneError(noFrames)
    }

    companion object {
        /** How long [screenshot] waits for a first frame: a capture's first frame arrives a moment after its start. */
        val FIRST_FRAME_WAIT: Duration = 5.seconds

        /** The most tries that one `home` makes: the launcher's start or the board's key, then the key. */
        const val HOME_TRIES = 2

        /** The result of an action that was not sent because the agent's own app is in front. */
        val REFUSED_IN_OWN_APP: ActionResult = ActionResult.Failed(
            "the agent's own app is in front, so nothing was sent. Leave it first with open_app or home",
        )

        /**
         * The result of an action whose first commands went out before the agent's own app came to the front: the
         * rest was not sent. It says so, because [REFUSED_IN_OWN_APP]'s "nothing was sent" would make the model
         * repeat what already reached the phone.
         */
        val STOPPED_IN_OWN_APP: ActionResult = ActionResult.Failed(
            "the agent's own app came to the front, so the rest of the action was not sent. Leave it first with " +
                "open_app or home",
        )

        /** Where [action] leaves the mouse pointer; null for an action that does not move it. */
        private fun pointer(action: AgentAction): ScreenPoint? = when (action) {
            is AgentAction.Tap -> ScreenPoint(action.x, action.y)
            is AgentAction.Longpress -> ScreenPoint(action.x, action.y)
            is AgentAction.Drag -> ScreenPoint(action.x2, action.y2)
            is AgentAction.Swipe -> pointer(ActionPlanner.drag(action.direction))
            else -> null
        }
    }
}

private val JpegFrame.screenshot: Screenshot get() = Screenshot(jpeg, width, height)

/**
 * Tells which frames of a settle wait show a change of the screen, by [SameScreen.changedCells] against the frames
 * that counted before. Three kinds of frame neither start nor restart the quiet time:
 * - the same screen again: on a still screen the capture can send it again;
 * - a text cursor that blinks between two states;
 * - after the first counted frame, a change at the mouse pointer's place alone: the system dims and hides a pointer
 *   that rests, long after the action's own change.
 *
 * @param reference the frame before the action; null when the server had none, and then the first frame counts.
 * @param pointerBefore where the pointer was before the action; null when that is not known.
 * @param pointer where the action leaves the pointer; null when that is not known, and then no frame is taken as a
 *   change of the pointer alone.
 */
internal class ScreenWatch(
    private val codec: ImageCodec,
    reference: JpegFrame?,
    pointerBefore: ScreenPoint? = null,
    pointer: ScreenPoint? = null,
) {
    private var last: SameScreen.Thumbnail? = reference?.let { SameScreen.Thumbnail.of(it.jpeg, codec) }
    private var beforeLast: SameScreen.Thumbnail? = null

    /** The pointer's place after the action, and both of its places: the action moves it from one to the other. */
    private val spot = pointer?.let { SameScreen.Spot(it.x, it.y) }
    private val bothSpots = listOfNotNull(pointerBefore, pointer).map { SameScreen.Spot(it.x, it.y) }

    /** The frames that [counts] got, those that counted, and those that changed the pointer's place alone. */
    var seen = 0
        private set
    var counted = 0
        private set
    var ignoredAtSpot = 0
        private set

    /** Whether the first counted frame changed nothing outside the pointer's two places. */
    var firstWasPointerOnly = false
        private set

    /**
     * Whether [frame] counts as a change; a frame that counts becomes the last counted one.
     * - A frame that is not an image counts: nothing says that the screen stayed.
     * - A frame with no changed cell against the last counted one does not count.
     * - A frame with at most [BLINK_CELLS] changed cells against the last counted one, and none against the one
     *   before it, does not count: the screen went back, as at a cursor blink.
     * - The first frame that passes these rules counts, also when only the pointer moved: the action did reach the
     *   phone. A later frame whose changed cells all lie at the pointer's place does not count.
     */
    fun counts(frame: JpegFrame): Boolean {
        seen += 1
        val thumbnail = SameScreen.Thumbnail.of(frame.jpeg, codec)
        val last = last
        if (thumbnail != null && last != null) {
            val cells = SameScreen.changedCells(last, thumbnail)
            if (cells == 0) return false
            val beforeLast = beforeLast
            if (cells <= BLINK_CELLS && beforeLast != null && SameScreen.changedCells(beforeLast, thumbnail) == 0) {
                return false
            }
            if (spot != null) {
                if (counted == 0) {
                    firstWasPointerOnly = SameScreen.changedCells(last, thumbnail, bothSpots) == 0
                } else if (SameScreen.changedCells(last, thumbnail, listOf(spot)) == 0) {
                    ignoredAtSpot += 1
                    return false
                }
            }
        }
        counted += 1
        beforeLast = last
        this.last = thumbnail
        return true
    }

    companion object {
        /** The most cells that a change back to the frame before can change and still not count. A text cursor blink
         * changed 1 or 2 cells on the phone. A larger change between two states, such as a pulsing placeholder, keeps
         * counting, so the wait runs to its bound. */
        const val BLINK_CELLS = 2
    }
}
