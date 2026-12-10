package com.leonardocascianelli.hidphone.run

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Log
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.ProcessLifecycleOwner
import com.leonardocascianelli.hidphone.agentkit.AgentLoop
import com.leonardocascianelli.hidphone.agentkit.AppLauncher
import com.leonardocascianelli.hidphone.agentkit.FramePhone
import com.leonardocascianelli.hidphone.agentkit.ImageCodec
import com.leonardocascianelli.hidphone.agentkit.KnownApps
import com.leonardocascianelli.hidphone.agentkit.RunEnd
import com.leonardocascianelli.hidphone.agentkit.RunEvent
import com.leonardocascianelli.hidphone.agentkit.RunLog
import com.leonardocascianelli.hidphone.agentkit.RunRecorder
import com.leonardocascianelli.hidphone.agentkit.RunReport
import com.leonardocascianelli.hidphone.agentkit.RunStatus
import com.leonardocascianelli.hidphone.agentkit.ScreenReader
import com.leonardocascianelli.hidphone.agentkit.Screenshot
import com.leonardocascianelli.hidphone.agentkit.StepDecision
import com.leonardocascianelli.hidphone.agentkit.StepRecord
import com.leonardocascianelli.hidphone.agentkit.StepTrace
import com.leonardocascianelli.hidphone.agentkit.StopReason
import com.leonardocascianelli.hidphone.agentkit.ControlMethod
import com.leonardocascianelli.hidphone.agentkit.makeDecider
import com.leonardocascianelli.hidphone.boardkit.BoardSession
import com.leonardocascianelli.hidphone.framekit.FrameClient
import com.leonardocascianelli.hidphone.model.AgentSettings
import com.leonardocascianelli.hidphone.model.Hint
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.DelicateCoroutinesApi
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json
import java.io.File
import java.io.IOException
import kotlin.time.Duration.Companion.minutes

sealed interface RunPhase {
    data object Idle : RunPhase

    /** Taking the screenshot of this step. */
    data class Looking(val step: Int) : RunPhase

    /** The decider has the step's screenshot; the action follows within the same step. */
    data class Deciding(val step: Int, val screen: Bitmap) : RunPhase

    data class Asking(val question: String) : RunPhase

    /** Stop was pressed; the run ends at the loop's next check. */
    data object Stopping : RunPhase

    data class Ended(val end: RunEnd) : RunPhase
}

/** One finished step, with the thumbnail the list shows. */
class RunStep(val record: StepRecord, val thumbnail: Bitmap) {
    val id: Int get() = record.index
}

/**
 * Hosts one agent run at a time: its state for the Agent screen, Stop, and the answer to a question. The steps and
 * the end of the last run stay until the next run starts or the user clears them. Each run is logged to
 * [runsDirectory]`/<yyyyMMdd-HHmmss-SSS>/`, with its `report.html` after the end.
 *
 * The run lives in the application's scope: Android does not suspend an app whose capture service runs in the
 * foreground, so the run goes on once the agent leaves the app. Meanwhile [RunNotifier] shows its status, a question
 * and the end.
 */
class RunModel(
    context: Context,
    private val scope: CoroutineScope,
    private val settings: AgentSettings,
    private val frames: FrameClient,
    private val board: BoardSession,
    private val codec: ImageCodec,
    private val reader: ScreenReader,
    private val launcher: AppLauncher,
) {
    private val context = context.applicationContext

    val goal = MutableStateFlow("")

    private val phases = MutableStateFlow<RunPhase>(RunPhase.Idle)
    val phase: StateFlow<RunPhase> = phases.asStateFlow()

    private val stepList = MutableStateFlow(emptyList<RunStep>())
    val steps: StateFlow<List<RunStep>> = stepList.asStateFlow()

    private val methods = MutableStateFlow(ControlMethod.DEFAULT)

    /** The method of the current or last run, which a change in Settings does not touch. */
    val method: StateFlow<ControlMethod> = methods.asStateFlow()

    private val startTimes = MutableStateFlow(System.currentTimeMillis())

    /** Epoch ms. */
    val started: StateFlow<Long> = startTimes.asStateFlow()

    private val endTimes = MutableStateFlow(System.currentTimeMillis())

    /** Epoch ms. */
    val ended: StateFlow<Long> = endTimes.asStateFlow()

    private val active = MutableStateFlow(false)

    /**
     * True from Run until the run's coroutine ends, Stop included. The activity keeps the screen on meanwhile
     * (`FLAG_KEEP_SCREEN_ON`): a screen lock ends the capture, and with it the run. Once the agent leaves the app,
     * the screen timeout counts again.
     */
    val isActive: StateFlow<Boolean> = active.asStateFlow()

    /** `filesDir/Runs`. Backups are off for the app: the screenshots show the user's phone. */
    val runsDirectory = File(this.context.filesDir, "Runs")

    private val appsFile = File(this.context.filesDir, "apps.json")
    private val notifier = RunNotifier(this.context) { !inFront() }
    private val clipboard = AgentClipboard(this.context)
    private val runner = ActionRunner(board) { clipboard.put(it) }

    init {
        // Back in the app, the Agent tab shows the end of the last run, so its notification goes.
        ProcessLifecycleOwner.get().lifecycle.addObserver(
            LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_RESUME) notifier.dismissEnd() },
        )
    }

    // Main thread only.
    private var job: Job? = null
    private var pending: CompletableDeferred<String?>? = null

    /** Forgets the last run and its goal, so that the Agent screen is empty again. Does nothing during a run. */
    fun clear() {
        if (job != null) return
        stepList.value = emptyList()
        phases.value = RunPhase.Idle
        goal.value = ""
    }

    /** Starts a run of [goal] with the settings' method and models. [stepLimit] null: the loop's own limit. */
    // ATOMIC is delicate only because the body runs once even when cancelled first: that is the point here.
    @OptIn(DelicateCoroutinesApi::class)
    fun start(stepLimit: Int? = null) {
        if (job != null) return
        val goal = goal.value.trim()
        val method = settings.method.value
        val models = settings.models.value
        val info = method.runInfo(models) + ("goal" to goal)
        val apps = knownApps()
        // One trace for the run: the loop drains it into each step.
        val trace = StepTrace()
        val phone = FramePhone(frames, "${Hint.NO_FRAMES}. ${Hint.START_FRAMES}", codec) { runner.run(it) }
        phone.trace = trace
        phone.launcher = launcher
        phone.apps = apps
        // Also on the emulator: the app and the driven phone are the same device there.
        phone.ownAppInFront = { withContext(Dispatchers.Main.immediate) { inFront() } }
        val decider = method.makeDecider(models, reader, codec, trace = trace)
        val loop = if (stepLimit != null) {
            AgentLoop(phone, decider, stepLimit = stepLimit, apps = apps, trace = trace)
        } else {
            AgentLoop(phone, decider, apps = apps, trace = trace)
        }

        methods.value = method
        stepList.value = emptyList()
        phases.value = RunPhase.Looking(1)
        val started = System.currentTimeMillis()
        startTimes.value = started
        active.value = true
        notifier.show(RunStatus.started, goal, started)
        Log.i(TAG, "run started: method ${method.wire}, step limit ${loop.stepLimit}")

        // ATOMIC: a Stop before the body starts still reaches `finally`, which ends the phase. The loop checks for
        // the cancellation before its first action, so nothing reaches the phone after Stop (AGENTS.md rule 18).
        job = scope.launch(Dispatchers.Default, start = CoroutineStart.ATOMIC) {
            var end: RunEnd = RunEnd.Stopped(StopReason.Cancelled)
            var recorder: RunRecorder? = null
            try {
                // A run without its log is still a run: the log is for later study, not for the user now.
                recorder = try {
                    RunRecorder(RunDirectory.next(runsDirectory, KEPT_RUNS), info)
                } catch (e: IOException) {
                    Log.w(TAG, "no run log: ${e.message}")
                    null
                }
                end = loop.run(goal, ask = { ask(it) }) { event ->
                    when (event) {
                        is RunEvent.Deciding -> show(RunPhase.Deciding(event.step, thumbnail(event.screen)))
                        is RunEvent.Step -> {
                            val record = event.record
                            try {
                                recorder?.record(record)
                            } catch (e: IOException) {
                                Log.w(TAG, "step ${record.index} not logged: ${e.message}")
                            }
                            log(record)
                            add(RunStep(record, thumbnail(record.screen)), goal)
                        }
                    }
                }
            } finally {
                withContext(NonCancellable) { wrapUp(end, recorder, trace, goal) }
            }
        }
    }

    /**
     * Ends the run so that no further action reaches the phone, then aborts the board's command in flight. Any Stop
     * button of the app calls it, also without a run: the board's abort is its own use.
     */
    fun stop() {
        job?.let {
            it.cancel()
            phases.value = RunPhase.Stopping
            notifier.show(RunStatus.stopping(stepList.value.size + 1), goal.value.trim(), startTimes.value)
        }
        reply(null)
        scope.launch { board.abort() }
    }

    /** Answers the pending question; null ends the run. */
    fun reply(answer: String?) {
        val pending = pending ?: return
        this.pending = null
        notifier.clearQuestion()
        show(RunPhase.Looking(stepList.value.size + 1))
        pending.complete(answer)
    }

    /** The reply field of question [number]'s notification. A reply to an older question goes nowhere. */
    internal fun answer(number: Int, text: String) {
        if (notifier.isOpen(number) && text.isNotEmpty()) reply(text)
    }

    private suspend fun ask(question: String): String? = withContext(Dispatchers.Main.immediate) {
        // Stop runs on the main thread too: before this point it cancelled the run, after it, it answers null.
        if (!this.isActive) return@withContext null
        val answer = CompletableDeferred<String?>()
        pending = answer
        phases.value = RunPhase.Asking(question)
        val goal = goal.value.trim()
        notifier.show(RunStatus.asking(question, stepList.value.size + 1), goal, startTimes.value)
        notifier.ask(question, goal)
        val limit = scope.launch {
            delay(ANSWER_LIMIT)
            if (pending === answer) reply(null)
        }
        try {
            answer.await()
        } finally {
            limit.cancel()
        }
    }

    private fun show(phase: RunPhase) {
        phases.update { if (it == RunPhase.Stopping) it else phase }
    }

    private suspend fun add(step: RunStep, goal: String) {
        stepList.update { it + step }
        show(RunPhase.Looking(step.id + 1))
        withContext(Dispatchers.Main) {
            if (phases.value != RunPhase.Stopping) notifier.show(RunStatus.after(step.record), goal, startTimes.value)
        }
    }

    /** The log, its report, the end notification, and the end of the phase; also after a Stop. */
    private suspend fun wrapUp(end: RunEnd, recorder: RunRecorder?, trace: StepTrace, goal: String) {
        if (recorder != null) {
            try {
                // The events of a decision that failed or was stopped: no step took them.
                recorder.finish(end, trace.drain())
                RunReport.write(RunLog(recorder.directory))
            } catch (e: IOException) {
                Log.w(TAG, "run log not finished: ${e.message}")
            }
        }
        withContext(Dispatchers.Main) {
            val status = RunStatus.ended(end, stepList.value.size)
            Log.i(TAG, "run ended: ${status.title} after ${status.step} steps${status.detail.let { if (it.isEmpty()) "" else ": $it" }}")
            pending?.let { reply(null) }
            notifier.ended(status, goal)
            job = null
            endTimes.value = System.currentTimeMillis()
            phases.value = RunPhase.Ended(end)
            active.value = false
        }
    }

    /** One line per step for `adb logcat -s HIDPhone`: the index, the action, the result. Never a key. */
    private fun log(record: StepRecord) {
        val action = when (val decision = record.decision) {
            is StepDecision.Act -> decision.decision.title
            is StepDecision.Skip -> "no action"
        }
        Log.i(TAG, "step ${record.index}: $action -> ${record.result}")
    }

    private fun inFront(): Boolean =
        ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)

    /**
     * The app names that `open_app` found among the launcher's apps, kept for the next run in `apps.json`: the model
     * then knows an app's name from the first step. A file that is missing or does not decode gives an empty list,
     * and a save that fails loses only that: `open_app` finds each app again.
     */
    private fun knownApps(): KnownApps {
        val names = ListSerializer(String.serializer())
        val stored = try {
            Json.decodeFromString(names, appsFile.readText())
        } catch (_: IOException) {
            null
        } catch (_: SerializationException) {
            null
        } catch (_: IllegalArgumentException) {
            null
        }
        return KnownApps(stored.orEmpty()) { installed ->
            try {
                val partial = File(appsFile.parentFile, "${appsFile.name}.partial")
                partial.writeText(Json.encodeToString(names, installed))
                if (!partial.renameTo(appsFile)) partial.delete()
            } catch (_: IOException) {
            }
        }
    }

    companion object {
        /** The run directories kept on the phone, the newest included. Each holds up to 30 screenshots of the phone. */
        const val KEPT_RUNS = 20

        /** A question that gets no answer for this long ends the run. */
        val ANSWER_LIMIT = 5.minutes

        const val TAG = "HIDPhone"

        /** The width of a step's thumbnail: 3 times the 40 dp of a row's; the full screenshot is decoded only when the
         * user opens it. */
        private const val THUMBNAIL_WIDTH = 120

        private fun thumbnail(screen: Screenshot): Bitmap {
            val height = maxOf(1, THUMBNAIL_WIDTH * screen.height / maxOf(1, screen.width))
            var sample = 1
            while (screen.width / (sample * 2) >= THUMBNAIL_WIDTH) sample *= 2
            val options = BitmapFactory.Options().apply { inSampleSize = sample }
            val decoded = BitmapFactory.decodeByteArray(screen.jpeg, 0, screen.jpeg.size, options)
                ?: return Bitmap.createBitmap(THUMBNAIL_WIDTH, height, Bitmap.Config.ARGB_8888)
            val scaled = Bitmap.createScaledBitmap(decoded, THUMBNAIL_WIDTH, height, true)
            if (scaled !== decoded) decoded.recycle()
            return scaled
        }
    }
}
