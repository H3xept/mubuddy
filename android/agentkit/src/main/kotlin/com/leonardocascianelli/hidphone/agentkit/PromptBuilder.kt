package com.leonardocascianelli.hidphone.agentkit

/** One earlier step as the model sees it: what was asked and what happened. */
data class HistoryEntry(
    /** The action, usually [AgentDecision.jsonText]; for a reply that failed to parse, the raw reply. */
    val action: String,
    /** The outcome, e.g. `ok`, a board error such as `err not ready: ...`, or a parse error message. */
    val result: String,
    /**
     * How the action ended on the phone; null for a step that sent nothing to the phone (a skip, `ask_user`).
     * A decider reads it where the text of [result] would be a guess.
     */
    val outcome: ActionResult? = null,
) {
    constructor(decision: AgentDecision, result: String, outcome: ActionResult? = null) :
        this(decision.jsonText, result, outcome)
}

/**
 * Builds the prompt for each step from the step's input: the goal, the run memory, the app list and the history.
 * The system text is the same every step; the user text goes next to the screenshot.
 */
data class PromptBuilder(val pointing: Pointing = Pointing.COORDINATES) {
    /** [note], when given, tells the model what the decider did on its own since the last reply. */
    fun build(input: StepInput, note: String? = null): Prompt = Prompt(
        system = if (pointing == Pointing.COORDINATES) PromptText.coordinatesSystem else PromptText.targetSystem,
        user = PromptText.user(input.goal, input.history, input.memory, input.apps, note),
    )
}
