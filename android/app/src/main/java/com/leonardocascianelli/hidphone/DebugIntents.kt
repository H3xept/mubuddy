package com.leonardocascianelli.hidphone

import android.content.Intent
import android.util.Log
import com.leonardocascianelli.hidphone.agentkit.ControlMethod
import com.leonardocascianelli.hidphone.agentkit.ModelRole
import com.leonardocascianelli.hidphone.agentkit.ModelSettings
import com.leonardocascianelli.hidphone.agentkit.ReasoningEffort
import com.leonardocascianelli.hidphone.model.BoardModel
import com.leonardocascianelli.hidphone.model.CapturePhase
import com.leonardocascianelli.hidphone.model.Hint
import com.leonardocascianelli.hidphone.platform.Device
import com.leonardocascianelli.hidphone.run.RunModel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.time.Duration.Companion.seconds

/**
 * The extras through which the rig sets up and starts a run (`make android-run`): `adb shell am start ...
 * --es hidphone.goal "..."`. Only a debug build on the emulator reads them: MainActivity is exported, so on a phone
 * any app could send them, e.g. a model URL that takes the stored key elsewhere. MainActivity passes each intent that
 * starts or reaches it, in `onCreate` and `onNewIntent`.
 */
object DebugIntents {
    private const val PREFIX = "hidphone."

    /** The value of the effort or the max tokens that leaves the option to the server, as the run log writes it. */
    private const val DEFAULT = "default"

    /** How long a goal waits for the capture and the board. */
    private val READY_LIMIT = 60.seconds

    /**
     * In this order: the endpoint extras, `hidphone.method`, `hidphone.capture`, `hidphone.goal` with
     * `hidphone.step_limit`. Each one present is saved as if the user typed it; keys go into the Keystore store and
     * never into a log. The extras are removed from [intent], so that a recreated activity does not repeat them.
     */
    fun handle(intent: Intent, graph: AppGraph) {
        if (!BuildConfig.DEBUG || !Device.isEmulator) return
        val extras = intent.extras ?: return
        val values = extras.keySet().filter { it.startsWith(PREFIX) }
            .associateWith { extras.getString(it) }
            .filterValues { it != null }
            .mapValues { it.value!! }
        if (values.isEmpty()) return
        values.keys.forEach(intent::removeExtra)

        val settings = graph.settings
        val models = settings.models.value
        val edited = edited(models, values)
        for (role in ModelRole.entries) {
            if (edited[role] != models[role]) settings.setEndpoint(role, edited[role])
        }
        values["${PREFIX}method"]?.let { wire ->
            val method = ControlMethod.ofWire(wire)
            if (method != null) settings.setMethod(method) else Log.w(RunModel.TAG, "unknown method $wire")
        }
        if (values["${PREFIX}capture"] == "true" && !graph.capture.isRunning) graph.capture.requestConsent()
        values["${PREFIX}goal"]?.let { goal ->
            val stepLimit = values["${PREFIX}step_limit"]?.toIntOrNull()
            graph.scope.launch { start(graph, goal, stepLimit) }
        }
    }

    /**
     * [models] with the endpoint extras of [values] applied. `default` for the effort or the max tokens sets it to
     * null, the server's default; an empty key deletes the stored one. Any other value that does not parse leaves its
     * field as it is.
     */
    internal fun edited(models: ModelSettings, values: Map<String, String>): ModelSettings {
        fun value(role: ModelRole, field: String): String? = values["$PREFIX${role.wire}_$field"]
        var result = models
        for (role in ModelRole.entries) {
            var endpoint = models[role]
            value(role, "url")?.let { endpoint = endpoint.copy(baseUrl = it) }
            value(role, "model")?.let { endpoint = endpoint.copy(model = it) }
            value(role, "key")?.let { endpoint = endpoint.copy(apiKey = it) }
            value(role, "effort")?.let { wire ->
                if (wire == DEFAULT) endpoint = endpoint.copy(reasoningEffort = null)
                else ReasoningEffort.ofWire(wire)?.let { endpoint = endpoint.copy(reasoningEffort = it) }
            }
            value(role, "max_tokens")?.let { text ->
                if (text == DEFAULT) endpoint = endpoint.copy(maxTokens = null)
                else text.toIntOrNull()?.takeIf { it > 0 }?.let { endpoint = endpoint.copy(maxTokens = it) }
            }
            value(role, "json")?.let { text -> text.toBooleanStrictOrNull()?.let { endpoint = endpoint.copy(jsonMode = it) } }
            result = result.with(role, endpoint)
        }
        return result
    }

    /** Starts a run of [goal] once the capture runs and the board is ready, or logs why it does not. */
    private suspend fun start(graph: AppGraph, goal: String, stepLimit: Int?) {
        val capture = graph.capture
        val board = graph.board
        val ready = coroutineScope {
            // The UI reads /status only while it is resumed; the consent dialog covers it.
            val poll = launch { capture.poll() }
            val ready = withTimeoutOrNull(READY_LIMIT) {
                combine(capture.phase, board.link, board.status) { phase, link, status ->
                    phase is CapturePhase.Running && BoardModel.canAct(link, status)
                }.first { it }
            }
            poll.cancel()
            ready != null
        }
        val run = graph.run
        val missing = graph.settings.models.value.missing(graph.settings.method.value.needs)
        val limit = "after ${READY_LIMIT.inWholeSeconds} s"
        val refusal = when {
            goal.isBlank() -> "the goal is empty"
            run.isActive.value -> "a run is active"
            capture.phase.value !is CapturePhase.Running -> "${Hint.NO_FRAMES} $limit"
            !ready && !board.link.value.isReady -> "${Hint.NO_BOARD} $limit"
            !ready -> "${Hint.BOARD_NOT_READY} $limit"
            missing.isNotEmpty() -> missing.joinToString { "${it.title} not set up" }
            else -> null
        }
        if (refusal != null) {
            Log.w(RunModel.TAG, "run not started: $refusal")
            return
        }
        run.goal.value = goal
        run.start(stepLimit)
    }
}
