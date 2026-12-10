package com.leonardocascianelli.hidphone.agentkit

/**
 * What the model wrote down for its own later steps: `plan` and `note` of its replies (docs/protocol.md section 3).
 * `AgentLoop` keeps one per run and shows it to the decider at each step.
 */
data class RunMemory(
    /** The newest plan, at most [PLAN_LIMIT] characters. */
    val plan: String? = null,
    /** The [NOTE_COUNT] newest notes, oldest first, each at most [NOTE_LIMIT] characters and each once. */
    val notes: List<String> = emptyList(),
) {
    /**
     * This memory with the `plan` and the `note` of one reply. A null or blank [plan] keeps the plan that is there;
     * a null or blank [note] adds nothing. A longer text is cut, so that a reply cannot fill every later prompt.
     */
    fun updated(plan: String?, note: String?): RunMemory {
        val newPlan = plan?.trim()?.takeIf { it.isNotEmpty() }?.let { Graphemes.prefix(it, PLAN_LIMIT) } ?: this.plan
        val cut = note?.trim()?.takeIf { it.isNotEmpty() }?.let { Graphemes.prefix(it, NOTE_LIMIT) }
        val newNotes = if (cut == null || cut in notes) notes else (notes + cut).takeLast(NOTE_COUNT)
        return RunMemory(newPlan, newNotes)
    }

    companion object {
        const val PLAN_LIMIT = 600
        const val NOTE_LIMIT = 200
        const val NOTE_COUNT = 8
    }
}

/** What a [Decider] gets for one step. */
data class StepInput(
    val goal: String,
    val screen: Screenshot,
    /** Every earlier step of the run, oldest first. */
    val history: List<HistoryEntry>,
    /** The plan and the notes that the model's earlier replies left. */
    val memory: RunMemory = RunMemory(),
    /** The apps that `open_app` found, and those it did not find in this run. */
    val apps: AppList = AppList(),
)

sealed interface StepDecision {
    data class Act(val decision: AgentDecision) : StepDecision

    /** No action this step; the entry tells the next step why (a reply that did not parse, a target that is not on
     * the screen). */
    data class Skip(val entry: HistoryEntry) : StepDecision
}

/** Turns one step into one decision. Each [ControlMethod] is one adapter; `AgentLoop` does the rest. */
interface Decider {
    /**
     * One instance serves one run, so an adapter may keep state.
     * Throws only when the run cannot go on (model server unreachable, bad key). A bad reply is a [StepDecision.Skip].
     */
    suspend fun decide(input: StepInput): StepDecision
}
