package com.leonardocascianelli.hidphone.agentkit

import kotlin.time.DurationUnit
import kotlin.time.TimeSource
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext

/**
 * The one agent loop: screenshot, decide, act, remember, until the goal is reached or a stop rule ends the run.
 * It never retries an action; the HTTP clients retry their own transient failures.
 *
 * @param stepLimit how many steps a run may take, skips included. A value below 1 counts as 1.
 * @param apps what `open_app` found; the phone writes it, and each step shows it to the decider.
 * @param trace the run's trace, which the decider's clients and the phone add to; each step drains it.
 */
class AgentLoop(
    private val phone: Phone,
    private val decider: Decider,
    val stepLimit: Int = 30,
    private val apps: KnownApps? = null,
    private val trace: StepTrace? = null,
) {
    /**
     * Each step takes a screenshot, emits [RunEvent.Deciding], asks the decider, acts, adds a [HistoryEntry], and
     * emits [RunEvent.Step].
     * - The decider gets the goal, the screenshot, the history, the run's [RunMemory] and the [AppList] of `apps`,
     *   read at the start of the step. Every act updates the memory with its `plan` and `note` before it acts.
     * - `done` ends the run with its summary, `give_up` as [StopReason.GaveUp]. `ask_user` calls [ask]: the answer
     *   becomes the step's result, and null ends the run as [StopReason.Unanswered] after a step with the result
     *   `no answer`. Every other action goes to the phone, and its [HistoryEntry] carries the [ActionResult] as its
     *   `outcome`. An action that went to the phone is always emitted as a step, also when the phone threw or the
     *   run was stopped while it ran (outcome `unknown: ...`); then the run ends.
     * - The run is stuck after 3 skips in a row, or after 3 identical actions in a row that each left the screen
     *   unchanged or failed (`wait` does not count). Identical means the same action without its `reason`, `plan`
     *   and `note`, and the same target for a located tap: a locator can place one target a few units apart.
     * - A cancelled coroutine ends the run as [StopReason.Cancelled], and no action follows: the loop checks before
     *   each step, after each suspension, and first after any throw, because a cancelled request can throw another
     *   exception than `CancellationException`. Otherwise an error of the phone ends it as [StopReason.Phone], and an
     *   error of the decider as [StopReason.Model].
     * - Each step carries the events that `trace` got since the step before: its screenshot, its decision and its
     *   action. An event that arrives after its step was emitted goes into the next step.
     *
     * [onEvent] runs even after Stop, so that the step of an action that reached the phone is never lost (AGENTS.md
     * rule 18). [ask] gets the question of an `ask_user` action and returns the user's answer, or null to end the
     * run; a cancellation while it waits counts as no answer.
     */
    suspend fun run(
        goal: String,
        ask: suspend (String) -> String?,
        onEvent: suspend (RunEvent) -> Unit,
    ): RunEnd {
        val history = mutableListOf<HistoryEntry>()
        var memory = RunMemory()
        var skips = 0
        val unchanged = UnchangedStreak()
        val steps = maxOf(stepLimit, 1)
        try {
            for (index in 1..steps) {
                checkCancellation()
                val apps = apps?.list ?: AppList()
                val screen = attempt(StopReason::Phone) { phone.screenshot() }
                emit(onEvent, RunEvent.Deciding(index, screen))
                checkCancellation()

                val decideStart = TimeSource.Monotonic.markNow()
                val decision = attempt(StopReason::Model) {
                    decider.decide(StepInput(goal, screen, history.toList(), memory, apps))
                }
                val decideSeconds = decideStart.elapsedNow().toDouble(DurationUnit.SECONDS)

                val actStart = TimeSource.Monotonic.markNow()
                val result: String
                var end: RunEnd? = null
                when (decision) {
                    is StepDecision.Skip -> {
                        skips += 1
                        result = decision.entry.result
                        history += decision.entry
                    }
                    is StepDecision.Act -> {
                        skips = 0
                        val chosen = decision.decision
                        memory = memory.updated(chosen.plan, chosen.note)
                        var outcome: ActionResult? = null
                        when (val action = chosen.action) {
                            is AgentAction.Done -> {
                                result = action.summary
                                end = RunEnd.Done(action.summary)
                            }
                            is AgentAction.GiveUp -> {
                                result = action.reason
                                end = RunEnd.Stopped(StopReason.GaveUp(action.reason))
                            }
                            is AgentAction.AskUser -> {
                                val answer = try {
                                    ask(action.question)
                                } catch (_: kotlinx.coroutines.CancellationException) {
                                    null
                                }
                                if (answer != null) {
                                    result = PromptText.userAnswered + answer
                                } else {
                                    result = NO_ANSWER
                                    end = RunEnd.Stopped(StopReason.Unanswered(action.question))
                                }
                            }
                            else -> {
                                val performed = try {
                                    phone.perform(action).also { unchanged.add(chosen, it) }
                                } catch (error: Exception) {
                                    end = RunEnd.Stopped(StopReason.Phone(error.text))
                                    ActionResult.Unknown(if (isCancelled()) "the run was stopped" else error.text)
                                }
                                result = performed.text
                                outcome = performed
                            }
                        }
                        history += HistoryEntry(chosen, result, outcome)
                    }
                }
                emit(
                    onEvent,
                    RunEvent.Step(
                        StepRecord(
                            index, screen, decision, result, decideSeconds,
                            actStart.elapsedNow().toDouble(DurationUnit.SECONDS), trace?.drain().orEmpty(),
                        ),
                    ),
                )
                // A cancellation ends the run as cancelled, whatever else the step said.
                checkCancellation()
                end?.let { return it }
                if (skips == STUCK_COUNT) {
                    throw Stop(StopReason.Stuck("$skips steps in a row gave no action. The last one: $result"))
                }
                if (unchanged.count == STUCK_COUNT) {
                    throw Stop(StopReason.Stuck("the same action changed nothing ${unchanged.count} times"))
                }
            }
            return RunEnd.Stopped(StopReason.StepLimit(steps))
        } catch (stop: Stop) {
            return RunEnd.Stopped(stop.reason)
        }
    }

    /**
     * Runs [body], then checks for cancellation. On a throw it checks for cancellation FIRST: a cancelled request
     * can throw an `IOException` rather than `CancellationException`. Any other error ends the run with [reason].
     */
    private suspend fun <T> attempt(reason: (String) -> StopReason, body: suspend () -> T): T {
        val value = try {
            body()
        } catch (error: Exception) {
            checkCancellation()
            throw Stop(reason(error.text))
        }
        checkCancellation()
        return value
    }

    /** The loop's events reach the caller also after Stop: the step of an action that reached the phone counts. */
    private suspend fun emit(onEvent: suspend (RunEvent) -> Unit, event: RunEvent) {
        withContext(NonCancellable) { onEvent(event) }
    }

    private suspend fun isCancelled(): Boolean = !currentCoroutineContext().isActive

    private suspend fun checkCancellation() {
        if (isCancelled()) throw Stop(StopReason.Cancelled)
    }

    companion object {
        /** How many skips in a row, or identical actions in a row that changed nothing, end the run as stuck. */
        const val STUCK_COUNT = 3

        /** The result of an `ask_user` step that got no answer. */
        const val NO_ANSWER = "no answer"
    }
}

/** Ends a run from anywhere in a step. */
private class Stop(val reason: StopReason) : Exception(null, null, false, false)

/** An error as the user and the model read it. */
private val Exception.text: String get() = message?.takeIf { it.isNotBlank() } ?: toString()

/**
 * The identical actions in a row that each changed nothing: the screen stayed as it was, or the phone refused the
 * action. An action compares as the history shows it, without its `reason`, so a located tap compares by its
 * target. A `wait` on a still screen is normal, so it neither counts nor breaks the row.
 */
private class UnchangedStreak {
    private var action: String? = null
    var count = 0
        private set

    fun add(decision: AgentDecision, outcome: ActionResult) {
        if (decision.action is AgentAction.Wait) return
        val action = decision.copy(reason = null).jsonText
        count = when (outcome) {
            ActionResult.Unchanged, is ActionResult.Failed -> if (action == this.action) count + 1 else 1
            ActionResult.Ok, is ActionResult.Unknown -> 0
        }
        this.action = action
    }
}
