package com.leonardocascianelli.hidphone.agentkit

/** One finished step of a run. */
data class StepRecord(
    /** 1-based. */
    val index: Int,
    /** What the decider saw. */
    val screen: Screenshot,
    /** An [StepDecision.Act] carries its `grounding`. */
    val decision: StepDecision,
    /** [ActionResult.text], the user's answer, the summary of `done`, or the skip entry's result. */
    val result: String,
    val decideSeconds: Double,
    val actSeconds: Double,
    /** Where the step's time went: the events that the run's [StepTrace] got since the step before. */
    val trace: List<TraceEvent> = emptyList(),
)

sealed interface RunEvent {
    /** The decider got this screenshot and is choosing. */
    data class Deciding(val step: Int, val screen: Screenshot) : RunEvent
    data class Step(val record: StepRecord) : RunEvent
}

sealed interface StopReason {
    data object Cancelled : StopReason
    data class StepLimit(val steps: Int) : StopReason
    data class Stuck(val why: String) : StopReason
    data class Unanswered(val question: String) : StopReason

    /** The model's `give_up`, with its reason. */
    data class GaveUp(val reason: String) : StopReason
    data class Phone(val message: String) : StopReason
    data class Model(val message: String) : StopReason

    /** One sentence for the user. */
    val text: String
        get() = when (this) {
            Cancelled -> "Stopped."
            is StepLimit -> "Stopped after $steps steps without reaching the goal."
            is Stuck -> "Stuck: $why"
            is Unanswered -> "No answer to the question: $question"
            is GaveUp -> "Gave up: $reason"
            is Phone -> "The phone cannot go on: $message"
            is Model -> "The model cannot go on: $message"
        }

    /** A stable name for the run log: `cancelled`, `step_limit`, `stuck`, `unanswered`, `gave_up`, `phone`, `model`. */
    val code: String
        get() = when (this) {
            Cancelled -> "cancelled"
            is StepLimit -> "step_limit"
            is Stuck -> "stuck"
            is Unanswered -> "unanswered"
            is GaveUp -> "gave_up"
            is Phone -> "phone"
            is Model -> "model"
        }
}

sealed interface RunEnd {
    data class Done(val summary: String) : RunEnd
    data class Stopped(val reason: StopReason) : RunEnd
}

/**
 * What a run is doing, in the few words that a notification has room for. The app builds one from each change of
 * the run; the run's notification shows it.
 *
 * [detail] is one sentence, or empty: the last action, the setback, the question, the summary, or the reason. The
 * constructor makes it capitalized, on one line, and at most [DETAIL_LIMIT] characters.
 */
class RunStatus(
    val kind: Kind,
    /** The step the run is on, 1-based; after the end, the steps it took. */
    val step: Int,
    /** One or two words: "Thinking", "Stuck", "Done". */
    val title: String,
    detail: String = "",
) {
    val detail: String = sentence(detail)

    enum class Kind(val wire: String) {
        /** The agent takes a screenshot, decides, or acts. */
        THINKING("thinking"),

        /** The last step gave no action, or its action failed or changed nothing. The run goes on, and a stuck end
         * follows after 3 such steps in a row. */
        TROUBLE("trouble"),

        /** The agent waits for the user's answer. */
        ASKING("asking"),

        /** Stop was pressed; no further action reaches the phone. */
        STOPPING("stopping"),
        DONE("done"),

        /** The run ended without reaching the goal: stuck, gave up, unanswered, out of steps, or an error. */
        FAILED("failed"),

        /** The user stopped the run. */
        STOPPED("stopped"),
    }

    /**
     * True while the run waits for the user or has ended for a reason the user did not give: the moments that
     * deserve an alert when the user is not in the app.
     */
    val needsUser: Boolean
        get() = when (kind) {
            Kind.ASKING, Kind.DONE, Kind.FAILED -> true
            Kind.THINKING, Kind.TROUBLE, Kind.STOPPING, Kind.STOPPED -> false
        }

    override fun equals(other: Any?): Boolean =
        other is RunStatus && kind == other.kind && step == other.step && title == other.title && detail == other.detail

    override fun hashCode(): Int = listOf(kind, step, title, detail).hashCode()

    override fun toString(): String = "RunStatus(kind=$kind, step=$step, title=$title, detail=$detail)"

    companion object {
        /** The most a [detail] holds: a notification shows about 2 lines. */
        const val DETAIL_LIMIT = 200

        /** The first step, before any screenshot. */
        val started = RunStatus(Kind.THINKING, 1, "Thinking")

        /**
         * The status for the step after [record]: trouble when [record] was a setback, else thinking, with the action
         * that [record] took.
         */
        fun after(record: StepRecord): RunStatus {
            val next = record.index + 1
            val decision = when (val d = record.decision) {
                is StepDecision.Skip -> return RunStatus(Kind.TROUBLE, next, "No action", record.result)
                is StepDecision.Act -> d.decision
            }
            when (decision.action) {
                is AgentAction.Wait -> return RunStatus(Kind.THINKING, next, "Thinking", decision.title)
                is AgentAction.AskUser -> return RunStatus(Kind.THINKING, next, "Thinking", record.result)
                else -> Unit
            }
            if (record.result == ActionResult.Unchanged.text) {
                return RunStatus(Kind.TROUBLE, next, "No change", "${decision.title}: the screen did not change")
            }
            if (record.result.startsWith(ActionResult.Failed("").text)) {
                return RunStatus(Kind.TROUBLE, next, "Action failed", "${decision.title}: ${record.result}")
            }
            return RunStatus(Kind.THINKING, next, "Thinking", decision.title)
        }

        fun asking(question: String, step: Int): RunStatus = RunStatus(Kind.ASKING, step, "Question", question)

        fun stopping(step: Int): RunStatus = RunStatus(Kind.STOPPING, step, "Stopping")

        /** The status after the end of a run of [steps] steps. */
        fun ended(end: RunEnd, steps: Int): RunStatus = when (end) {
            is RunEnd.Done -> RunStatus(Kind.DONE, steps, "Done", end.summary)
            is RunEnd.Stopped -> when (val reason = end.reason) {
                StopReason.Cancelled -> RunStatus(Kind.STOPPED, steps, "Stopped")
                is StopReason.Stuck -> RunStatus(Kind.FAILED, steps, "Stuck", reason.why)
                is StopReason.GaveUp -> RunStatus(Kind.FAILED, steps, "Gave up", reason.reason)
                is StopReason.Unanswered -> RunStatus(Kind.FAILED, steps, "No answer", reason.question)
                is StopReason.StepLimit -> RunStatus(Kind.FAILED, steps, "Out of steps", reason.text)
                is StopReason.Phone -> RunStatus(Kind.FAILED, steps, "Phone error", reason.message)
                is StopReason.Model -> RunStatus(Kind.FAILED, steps, "Model error", reason.message)
            }
        }

        /** Capitalized, on one line, and at most [DETAIL_LIMIT] characters. */
        private fun sentence(text: String): String {
            val line = text.split(newlines).filter { it.isNotEmpty() }.joinToString(" ")
            val first = Graphemes.prefix(line, 1)
            val capital = first.uppercase() + line.substring(first.length)
            return if (Graphemes.count(capital) > DETAIL_LIMIT) Graphemes.prefix(capital, DETAIL_LIMIT - 1) + "…"
            else capital
        }
    }
}

/** Every line break that Swift's `isNewline` knows; a top-level value, so it exists before `RunStatus.started`. */
private val newlines = Regex("\r\n|[\n\r\u000B\u000C\u0085\u2028\u2029]")
