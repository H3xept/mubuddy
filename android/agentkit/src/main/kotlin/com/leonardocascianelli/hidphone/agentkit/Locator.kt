package com.leonardocascianelli.hidphone.agentkit

import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.sign

/** Where a [Locator] found a target. */
sealed interface Location {
    /** [x], [y] are 0..1000 on the screenshot. */
    data class Found(val x: Int, val y: Int, val grounding: Grounding) : Location

    data class NotVisible(val confidence: Double) : Location
}

/** Finds the element that a sentence describes, e.g. `the Wi-Fi row`, on a screenshot. */
interface Locator {
    suspend fun locate(target: String, screen: Screenshot): Location

    /** Whether [screen] shows [text] typed into the element [target]. `ChatDecider` asks it before it sends the
     * Return of a `type` with a target, so a tap that missed the field never submits anything. */
    suspend fun holds(text: String, target: String, screen: Screenshot): Boolean
}

/**
 * A [Locator] over Jev: one request with a Box question (where the element is) and a Noul `visible` (whether it is
 * there at all, because a Box always returns a box). The tap point is the centre of the box.
 *
 * The defaults are the verdict of `docs/spike-agent-loop.md`: the tap point was inside the target for 94.5 % of 238
 * iPhone targets at 1024 px and JPEG quality 60; `visible` >= 0.7 accepted 95 % of the present targets and refused
 * 94 % of the absent ones. [minVisible] is the threshold below which the answer is [Location.NotVisible]; it lives
 * here and nowhere else. [maxSide] is the long side, in px, and [quality] the JPEG quality, 0..1, of the image that
 * is sent; [codec] fits the screenshot to them.
 */
class JevLocator(
    val client: JevClient,
    private val codec: ImageCodec,
    val minVisible: Double = 0.7,
    val maxSide: Int = 1024,
    val quality: Double = 0.6,
) : Locator {
    override suspend fun locate(target: String, screen: Screenshot): Location =
        location(target, ask(target, screen, op = "locate"))

    /** One request: the locator's two questions on [target] and [typedQuestion] on [text]. True only when the
     * element is visible and holds the text, each at its threshold. */
    override suspend fun holds(text: String, target: String, screen: Screenshot): Boolean {
        val answers = ask(target, screen, mapOf("typed" to typedQuestion), mapOf("text" to text), op = "holds")
        val visible = answers.noul("visible")
        val typed = answers.noul("typed")
        if (visible == null || typed == null) {
            throw ModelClientError.MalformedResponse("no answer to the visible or typed question")
        }
        return visible >= minVisible && typed >= minTyped
    }

    /**
     * One request with the locator's two questions on [target] (state key `task`), plus [questions] on the same
     * screenshot with [state]. `PlanDecider` asks its own questions in the request that locates its target.
     * [op] names the use in the trace.
     */
    internal suspend fun ask(
        target: String,
        screen: Screenshot,
        questions: Map<String, JevQuestion> = emptyMap(),
        state: Map<String, String> = emptyMap(),
        op: String,
    ): JevAnswers = client.ask(
        state + ("task" to target),
        screen.fitted(maxSide, quality, codec),
        questions + locatorQuestions,
        op,
    )

    /** What the locator's two questions in [answers] say about [target]. */
    internal fun location(target: String, answers: JevAnswers): Location {
        val visible = answers.noul("visible")
        val box = answers.box("box")
        if (visible == null || box == null) {
            throw ModelClientError.MalformedResponse("no answer to the box or visible question")
        }
        if (visible < minVisible) return Location.NotVisible(visible)
        // Fractions of the fitted image are fractions of the screenshot: fitting keeps the aspect ratio. Jev is an
        // outside model, so a box edge past the image is possible; the tap point stays on the screen.
        val e = box.edges
        fun centre(low: Double, high: Double): Int = rounded((low + high) * 500).coerceIn(ActionLimits.coordinate)
        return Location.Found(
            centre(e[0], e[2]),
            centre(e[1], e[3]),
            Grounding(target, visible, e.map { rounded(it * 1000) }),
        )
    }

    internal companion object {
        /** The questions as the spike measured them; `task` holds the target sentence. */
        private val locatorQuestions = mapOf(
            "box" to JevQuestion.Box("the element in the phone screenshot `screen` that the user must tap to do `task`"),
            "visible" to JevQuestion.Noul(
                "Is the element that the user must tap to do `task` visible in the phone screenshot `screen`?",
            ),
        )

        /**
         * The question of [holds]. Jev cannot tell whether the cursor is in an element, so the check asks for the
         * typed text itself: a text that shows in the element proves that the typing reached it. The question allows
         * another case, because the phone capitalises the first letter of a field. [minTyped] favours a wrong "no"
         * over a wrong "yes": a "no" costs one request to the chat model, and a "yes" on the wrong field sends a
         * Return. The AgentKit README gives the measurement: no field without the text passed, and the highest such
         * score with a visible target was 0.68.
         */
        val typedQuestion = JevQuestion.Noul(
            "Read the text inside the text field that `task` describes in the phone screenshot `screen`; that field " +
                "must be the one `task` names, not another field on the same screen and not a field on a sheet or " +
                "page that covers it. Is the text exactly `text`, apart from upper or lower case and spaces that the " +
                "phone added (a grey completion after it is fine)?",
        )
        const val minTyped = 0.85

        /** [value] rounded to the nearest whole number, a half away from zero, as Swift's `rounded()`. */
        private fun rounded(value: Double): Int = (sign(value) * floor(abs(value) + 0.5)).toInt()
    }
}
