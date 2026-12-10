package com.leonardocascianelli.hidphone.agentkit

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.Locale
import kotlin.math.roundToLong
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * Writes the log of one run into one directory:
 * - `run.json`: `info` as it was given, and, once the run ended, `end` (`done` or `stopped`), `text`, and for a
 *   stopped run `reason`, the [StopReason.code].
 * - `steps.jsonl`: one JSON object per step: `step`, `title` (for an action), `action` (the decision's fields, with
 *   `x`, `y` and `target` for a located tap and the reply's `plan` and `note`; the raw reply for a skip), `grounding`
 *   (`confidence`, `box`), `result`, `decide_s`, `act_s`, and `screen`, the name of its screenshot. A step with trace
 *   events has `trace`: one flat object per event, `{"name": ..., "s": ...}` plus each of its numbers and labels,
 *   oldest first. The seconds and each number whose key ends in `_s` are rounded to milliseconds. The last line can be
 *   `{"end_trace": [...]}` instead: the events that no step took, in the same shape.
 * - `NNN.jpg`: the screenshot that the decider saw at step NNN. With the grounding it is the record of each Box answer.
 *
 * The constructor creates [directory] and writes `run.json` with [info] as it is (goal, method, model names; never a
 * key) and an empty `steps.jsonl`. Each call throws an [IOException] when a file cannot be written.
 */
class RunRecorder(val directory: File, private val info: Map<String, String>) {
    init {
        if (!directory.isDirectory && !directory.mkdirs()) throw IOException("cannot create ${directory.path}")
        write(JsonObject(info.mapValues { JsonPrimitive(it.value) }), RUN_FILE)
        File(directory, STEPS_FILE).writeBytes(ByteArray(0))
    }

    /** Appends one line to steps.jsonl and writes NNN.jpg. */
    fun record(step: StepRecord) {
        val screen = String.format(Locale.ROOT, "%03d.jpg", step.index)
        File(directory, screen).writeBytes(step.screen.jpeg)
        val line = mutableMapOf<String, JsonElement>(
            "step" to JsonPrimitive(step.index),
            "screen" to JsonPrimitive(screen),
            "result" to JsonPrimitive(step.result),
            "decide_s" to JsonPrimitive(rounded(step.decideSeconds)),
            "act_s" to JsonPrimitive(rounded(step.actSeconds)),
        )
        when (val decision = step.decision) {
            is StepDecision.Act -> {
                line["title"] = JsonPrimitive(decision.decision.title)
                line["action"] = JsonObject(decision.decision.fields)
                decision.decision.grounding?.let { grounding ->
                    val fields = mutableMapOf<String, JsonElement>("confidence" to JsonPrimitive(grounding.confidence))
                    grounding.box?.let { box -> fields["box"] = JsonArray(box.map(::JsonPrimitive)) }
                    line["grounding"] = JsonObject(fields)
                }
            }
            is StepDecision.Skip -> line["action"] = JsonPrimitive(decision.entry.action)
        }
        if (step.trace.isNotEmpty()) line["trace"] = JsonArray(step.trace.map(::traceObject))
        append(JsonObject(line))
    }

    /**
     * Adds the end to run.json. [trace] holds the events that no step took, e.g. of a decision that failed or was
     * stopped; when there are any, they go into steps.jsonl as its last line.
     */
    fun finish(end: RunEnd, trace: List<TraceEvent> = emptyList()) {
        if (trace.isNotEmpty()) append(JsonObject(mapOf("end_trace" to JsonArray(trace.map(::traceObject)))))
        val fields = info.toMutableMap()
        when (end) {
            is RunEnd.Done -> {
                fields["end"] = "done"
                fields["text"] = end.summary
            }
            is RunEnd.Stopped -> {
                fields["end"] = "stopped"
                fields["text"] = end.reason.text
                fields["reason"] = end.reason.code
            }
        }
        write(JsonObject(fields.mapValues { JsonPrimitive(it.value) }), RUN_FILE)
    }

    private fun append(line: JsonObject) {
        File(directory, STEPS_FILE).appendText(sortedJson(line).toString() + "\n")
    }

    /** Writes [obj] pretty and with sorted keys through a temporary file, so that a reader never sees half of it. */
    private fun write(obj: JsonObject, name: String) {
        val temporary = File(directory, "$name.tmp")
        temporary.writeText(pretty.encodeToString(JsonElement.serializer(), sortedJson(obj)))
        Files.move(
            temporary.toPath(), File(directory, name).toPath(),
            StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE,
        )
    }

    companion object {
        const val RUN_FILE = "run.json"
        const val STEPS_FILE = "steps.jsonl"

        @OptIn(ExperimentalSerializationApi::class)
        private val pretty = Json {
            prettyPrint = true
            prettyPrintIndent = "  "
        }

        /** One trace event as one flat object, which a reader of the log can filter without nesting. */
        private fun traceObject(event: TraceEvent): JsonObject {
            val obj = mutableMapOf<String, JsonElement>()
            event.labels.forEach { (key, value) -> obj[key] = JsonPrimitive(value) }
            event.numbers.forEach { (key, value) -> obj[key] = JsonPrimitive(if (key.endsWith("_s")) rounded(value) else value) }
            obj["name"] = JsonPrimitive(event.name)
            obj["s"] = JsonPrimitive(rounded(event.seconds))
            return JsonObject(obj)
        }

        /** Milliseconds are enough for a log. */
        private fun rounded(seconds: Double): Double = (seconds * 1000).roundToLong() / 1000.0
    }
}
