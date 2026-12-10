package com.leonardocascianelli.hidphone.agentkit

import java.util.Locale
import kotlin.math.abs
import kotlin.time.TimeMark

/**
 * One timed part of a step: an HTTP attempt, a model request, the board's commands, a settle wait.
 * The run log keeps it, so that a slow step shows where its time went.
 * [labels] are named facts, e.g. `connection: reused`; never a key, a header or a query (AGENTS.md rule 16).
 */
data class TraceEvent(
    val name: String,
    val seconds: Double,
    val numbers: Map<String, Double> = emptyMap(),
    val labels: Map<String, String> = emptyMap(),
) {
    /** One line for a reader: `http 5.21 s: connection=new host=openrouter.ai status=200 connect_s=0.31`.
     * The labels come first, then the numbers, each sorted by key; a whole number shows without decimals. */
    val text: String
        get() {
            val facts = labels.toSortedMap().map { "${it.key}=${it.value}" } +
                numbers.toSortedMap().map { "${it.key}=${number(it.value)}" }
            val head = "$name ${String.format(Locale.ROOT, "%.2f", seconds)} s"
            return if (facts.isEmpty()) head else head + ": " + facts.joinToString(" ")
        }

    private fun number(value: Double): String =
        if (value == Math.rint(value) && abs(value) < 1e15) value.toLong().toString()
        else String.format(Locale.ROOT, "%.2f", value)
}

/**
 * Collects the trace events of one run. The HTTP transport, the model clients and the phone add events from their
 * own coroutines; `AgentLoop` drains them into each `StepRecord`. An event that arrives after its step was recorded
 * goes into the next step.
 */
class StepTrace {
    private val events = mutableListOf<TraceEvent>()

    fun add(event: TraceEvent) {
        synchronized(events) { events.add(event) }
    }

    /** An event [name] that started at [start] and ends now. */
    fun add(name: String, start: TimeMark, numbers: Map<String, Double> = emptyMap(), labels: Map<String, String> = emptyMap()) {
        add(TraceEvent(name, start.elapsedNow().inWholeNanoseconds / 1e9, numbers, labels))
    }

    /** The events since the last call, oldest first. */
    fun drain(): List<TraceEvent> = synchronized(events) { events.toList().also { events.clear() } }
}
