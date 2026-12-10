package com.leonardocascianelli.hidphone.agentkit

import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.job

/** A phone that records each action. `perform` answers from [results], then `ok`. */
class FakePhone(
    results: List<ActionResult> = emptyList(),
    private val screenshotError: PhoneError? = null,
    private val performError: Exception? = null,
    /** Runs inside the loop's coroutine before each action ends, e.g. to cancel it. */
    private val onPerform: suspend () -> Unit = {},
) : Phone {
    private val results = results.toMutableList()
    var screenshots = 0
        private set
    val performed = mutableListOf<AgentAction>()

    override suspend fun screenshot(): Screenshot {
        screenshots += 1
        screenshotError?.let { throw it }
        return Screenshot(byteArrayOf(screenshots.toByte()), 590, 1280)
    }

    override suspend fun perform(action: AgentAction): ActionResult {
        performed += action
        onPerform()
        performError?.let { throw it }
        return if (results.isEmpty()) ActionResult.Ok else results.removeAt(0)
    }
}

/** A decider that answers each step from a script, the last entry repeated, and records what it got. */
class FakeDecider(steps: List<suspend (StepInput) -> StepDecision>) : Decider {
    constructor(vararg decisions: StepDecision) : this(decisions.map { decision -> { _: StepInput -> decision } })

    private val steps = steps.toMutableList()
    val inputs = mutableListOf<StepInput>()

    override suspend fun decide(input: StepInput): StepDecision {
        inputs += input
        val step = if (steps.size > 1) steps.removeAt(0) else steps[0]
        return step(input)
    }
}

/** A locator with one fixed answer, or one error, that records each target. */
class FakeLocator private constructor(
    private val answer: Result<Location>,
    private val holdsAnswer: Result<Boolean>,
) : Locator {
    /** `holds` answers whether the text shows in the target. */
    constructor(location: Location, holds: Result<Boolean> = Result.success(true)) : this(Result.success(location), holds)

    constructor(error: ModelClientError) : this(Result.failure(error), Result.failure(error))

    val targets = mutableListOf<String>()

    /** The text and the target of each `holds` call. */
    val checks = mutableListOf<List<String>>()

    override suspend fun locate(target: String, screen: Screenshot): Location {
        targets += target
        return answer.getOrThrow()
    }

    override suspend fun holds(text: String, target: String, screen: Screenshot): Boolean {
        checks += listOf(text, target)
        return holdsAnswer.getOrThrow()
    }
}

/**
 * A screen reader that answers each read from a script, the last entry repeated, and records each screenshot. An entry
 * is the texts of the lines, or the error that the read throws.
 */
class FakeReader(reads: List<Result<List<String>>>) : ScreenReader {
    private val reads = reads.toMutableList()
    val screens = mutableListOf<Screenshot>()

    override suspend fun lines(screen: Screenshot): List<TextLine> {
        screens += screen
        val read = if (reads.size > 1) reads.removeAt(0) else reads[0]
        return read.getOrThrow().map { TextLine(it, listOf(0, 0, 1000, 50)) }
    }

    companion object {
        /** Reads that each find these lines. */
        fun lines(vararg lines: List<String>): FakeReader = FakeReader(lines.map { Result.success(it) })
    }
}

/** Cancels the coroutine that runs the caller. */
suspend fun cancelCurrentCoroutine() {
    currentCoroutineContext().job.cancel()
}
