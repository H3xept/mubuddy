package com.leonardocascianelli.hidphone.agentkit

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.attribute.BasicFileAttributes
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.util.Locale
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull

/**
 * How one step went, judged from its action and its result. A run log shows it first, so that a reader finds the step
 * where the run went wrong.
 */
enum class StepOutcome(
    /** The class name of a report. */
    val wire: String,
    /** One or two words for a report. */
    val title: String,
) {
    /** The model said the goal is reached. Only the screenshot proves it. */
    DONE("done", "Done"),

    /** The action ran and the screen changed, a `wait` ran, or the user answered the question. */
    OK("ok", "OK"),

    /** The action ran, and the screen stayed as it was. */
    UNCHANGED("unchanged", "No change"),

    /** The phone refused the action or may not have run it, the model gave up, or the question got no answer. */
    FAILED("failed", "Failed"),

    /** No action: the reply did not parse, or the locator did not find the target. */
    SKIPPED("skipped", "No action"),
    ;

    companion object {
        /**
         * [action] is the contract name of the step's action (`tap`, `give_up`), null for a step without an action.
         * [result] is the step's result as the log holds it.
         */
        fun of(action: String?, result: String): StepOutcome = when (action) {
            null -> SKIPPED
            AgentAction.Kind.DONE.wire -> DONE
            AgentAction.Kind.GIVE_UP.wire -> FAILED
            AgentAction.Kind.ASK_USER.wire -> if (result == AgentLoop.NO_ANSWER) FAILED else OK
            else -> when (result) {
                ActionResult.Ok.text -> OK
                // A `wait` on a still screen is normal, as in the stuck rule.
                ActionResult.Unchanged.text -> if (action == AgentAction.Kind.WAIT.wire) OK else UNCHANGED
                else -> FAILED
            }
        }
    }
}

/** A point on the screenshot, 0..1000 on each axis, top-left origin. */
data class ScreenPoint(val x: Int, val y: Int)

/** A run directory that cannot be read: run.json is missing or not an object of strings. */
class RunLogError(message: String) : IOException(message)

/**
 * The directory of one run, as [RunRecorder] wrote it, read back. It reads every version of the log: a run that never
 * finished (the app was ended mid-run) has no `end`, and a log older than `reason` has none.
 *
 * The constructor reads `run.json` and `steps.jsonl`, and throws an [IOException] when either cannot be read. A line
 * of `steps.jsonl` that is neither a step nor the `end_trace` is left out: the app can end in the middle of a write.
 */
class RunLog(val directory: File) {
    data class End(
        val isDone: Boolean,
        /** The [StopReason.code] of a stopped run. */
        val reason: String?,
        /** The summary of `done`, or the sentence of the stop reason. */
        val text: String,
    )

    data class Step(
        val index: Int,
        /** The file name of the screenshot that the decider saw, in the run directory. */
        val screen: String,
        /** [AgentDecision.title]; null for a step without an action. */
        val title: String?,
        /** The contract name of the action; null for a step without an action. */
        val action: String?,
        /** The decision's fields as compact JSON; for a step without an action, what the model replied. */
        val actionText: String,
        val reason: String?,
        /** The `target` of a located tap, with the locator's confidence and box (left, top, right, bottom). */
        val target: String?,
        val confidence: Double?,
        val box: List<Int>?,
        /** Where the touch ended, and for a drag or a swipe where it started. */
        val touchStart: ScreenPoint?,
        val touchEnd: ScreenPoint?,
        val result: String,
        val outcome: StepOutcome,
        val decideSeconds: Double,
        val actSeconds: Double,
        /** The step's trace events; empty for a log from before the trace. */
        val trace: List<TraceEvent>,
    )

    /**
     * When the run started, in epoch milliseconds: from the name of an app run directory (`yyyyMMdd-HHmmss-SSS`, local
     * time), which a copy keeps, else from the creation of the directory.
     */
    val started: Long?

    /** run.json without the end: the goal, the method, the model names, and what the caller added. */
    val info: Map<String, String>
    val end: End?
    val steps: List<Step>

    /** The trace events that no step took, e.g. of a decision that failed or was stopped; empty when there were none. */
    val endTrace: List<TraceEvent>

    val name: String get() = directory.name
    val goal: String get() = info["goal"] ?: ""

    /** The time the steps took, without the time spent waiting for the user's answer outside a step. */
    val seconds: Double get() = steps.sumOf { it.decideSeconds + it.actSeconds }

    init {
        started = startOf(directory.name) ?: creation(directory)
        val run = try {
            Json.parseToJsonElement(File(directory, RunRecorder.RUN_FILE).readText())
        } catch (error: IllegalArgumentException) {
            throw RunLogError("run.json is not JSON")
        }
        val strings = (run as? JsonObject)?.mapValues { (_, value) ->
            (value as? JsonPrimitive)?.takeIf { it.isString }?.content
        }
        if (strings == null || strings.values.any { it == null }) throw RunLogError("run.json is not an object of strings")
        val info = strings.mapValues { it.value!! }.toMutableMap()
        val end = info.remove("end")
        val text = info.remove("text")
        val reason = info.remove("reason")
        this.info = info
        this.end = end?.let { End(it == "done", reason, text ?: "") }
        val steps = mutableListOf<Step>()
        var endTrace = emptyList<TraceEvent>()
        for (line in File(directory, RunRecorder.STEPS_FILE).readText().split('\n')) {
            if (line.isEmpty()) continue
            val obj = try {
                Json.parseToJsonElement(line) as? JsonObject
            } catch (_: IllegalArgumentException) {
                null
            } ?: continue
            val events = obj["end_trace"] as? JsonArray
            if (events != null) {
                endTrace = events.mapNotNull { (it as? JsonObject)?.let(::traceEvent) }
            } else {
                step(obj)?.let(steps::add)
            }
        }
        this.steps = steps
        this.endTrace = endTrace
    }

    companion object {
        /** The name that the app gives a run directory, in local time. */
        const val NAME_PATTERN = "yyyyMMdd-HHmmss-SSS"

        private val nameFormat = DateTimeFormatter.ofPattern(NAME_PATTERN, Locale.ROOT)

        /** The name of a run directory that starts at [epochMillis], in local time. */
        fun directoryName(epochMillis: Long): String =
            nameFormat.format(java.time.Instant.ofEpochMilli(epochMillis).atZone(ZoneId.systemDefault()))

        /** The run directories under [root], newest first. A directory without a readable run.json is left out. */
        fun all(root: File): List<RunLog> {
            val directories = root.listFiles()?.filter { !it.isHidden && it.isDirectory } ?: emptyList()
            return directories.mapNotNull { runCatching { RunLog(it) }.getOrNull() }
                .sortedWith(compareByDescending<RunLog> { it.started ?: Long.MIN_VALUE }.thenByDescending { it.name })
        }

        private fun startOf(name: String): Long? = try {
            LocalDateTime.parse(name, nameFormat).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
        } catch (_: DateTimeParseException) {
            null
        }

        private fun creation(directory: File): Long? = try {
            Files.readAttributes(directory.toPath(), BasicFileAttributes::class.java).creationTime().toMillis()
        } catch (_: IOException) {
            null
        } catch (_: UnsupportedOperationException) {
            null
        }

        /** One line of steps.jsonl; null when it lacks the step number, the screenshot or the result. */
        private fun step(line: JsonObject): Step? {
            val index = line["step"].int() ?: return null
            val screen = line["screen"].string() ?: return null
            val result = line["result"].string() ?: return null
            val trace = (line["trace"] as? JsonArray)?.mapNotNull { (it as? JsonObject)?.let(::traceEvent) }
                ?: emptyList()
            val grounding = line["grounding"] as? JsonObject
            val box = (grounding?.get("box") as? JsonArray)?.map { it.int() }
                ?.takeIf { it.size == 4 && it.all { value -> value != null } }?.map { it!! }
            val fields = line["action"] as? JsonObject
            val action = fields?.get("action").string()
            val (touchStart, touchEnd) = fields?.let(::touch) ?: (null to null)
            return Step(
                index = index,
                screen = screen,
                title = line["title"].string(),
                // A step without an action keeps the model's reply as a string.
                action = action,
                actionText = if (fields != null) sortedJson(fields).toString() else line["action"].string() ?: "",
                reason = fields?.get("reason").string(),
                target = fields?.get("target").string(),
                confidence = grounding?.get("confidence").double(),
                box = box,
                touchStart = touchStart,
                touchEnd = touchEnd,
                result = result,
                outcome = if (fields == null) StepOutcome.SKIPPED else StepOutcome.of(action, result),
                decideSeconds = line["decide_s"].double() ?: 0.0,
                actSeconds = line["act_s"].double() ?: 0.0,
                trace = trace,
            )
        }

        /** The touch of a tap, a long press, a drag, or a swipe, as [ActionPlanner] carries it out. */
        private fun touch(fields: JsonObject): Pair<ScreenPoint?, ScreenPoint?> {
            fun point(x: String, y: String): ScreenPoint? {
                val px = fields[x].int() ?: return null
                val py = fields[y].int() ?: return null
                return ScreenPoint(px, py)
            }
            return when (fields["action"].string()) {
                AgentAction.Kind.TAP.wire, AgentAction.Kind.LONGPRESS.wire -> null to point("x", "y")
                AgentAction.Kind.DRAG.wire -> point("x1", "y1") to point("x2", "y2")
                AgentAction.Kind.SWIPE.wire -> {
                    val direction = fields["direction"].string()?.let(SwipeDirection::ofWire)
                    val drag = direction?.let(ActionPlanner::drag) as? AgentAction.Drag ?: return null to null
                    ScreenPoint(drag.x1, drag.y1) to ScreenPoint(drag.x2, drag.y2)
                }
                else -> null to null
            }
        }

        /**
         * One object of a step's `trace`, as [RunRecorder] flattened it: a JSON number is a number, a JSON string a
         * label. Null without a name.
         */
        private fun traceEvent(obj: JsonObject): TraceEvent? {
            val name = obj["name"].string() ?: return null
            val numbers = mutableMapOf<String, Double>()
            val labels = mutableMapOf<String, String>()
            for ((key, value) in obj) {
                if (key == "name" || key == "s") continue
                val primitive = value as? JsonPrimitive ?: continue
                if (primitive.isString) labels[key] = primitive.content else primitive.doubleOrNull?.let { numbers[key] = it }
            }
            return TraceEvent(name, obj["s"].double() ?: 0.0, numbers, labels)
        }

        private fun JsonElement?.string(): String? = (this as? JsonPrimitive)?.takeIf { it.isString }?.content

        private fun JsonElement?.int(): Int? = (this as? JsonPrimitive)?.takeIf { !it.isString }?.intOrNull

        private fun JsonElement?.double(): Double? = (this as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull
    }
}

/** [element] with the keys of every object sorted, as the logs write JSON. */
internal fun sortedJson(element: JsonElement): JsonElement = when (element) {
    is JsonObject -> JsonObject(element.mapValues { sortedJson(it.value) }.toSortedMap())
    is JsonArray -> JsonArray(element.map(::sortedJson))
    else -> element
}
