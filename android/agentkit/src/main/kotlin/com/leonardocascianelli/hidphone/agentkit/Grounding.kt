package com.leonardocascianelli.hidphone.agentkit

/** What a [Locator] answered for the `target` of a tap or a long press. */
data class Grounding(
    /** The sentence the model wrote, e.g. `the Wi-Fi row`. */
    val target: String,
    /** How sure the locator is that the target is on the screen, 0..1. */
    val confidence: Double,
    /** Left, top, right, bottom, 0..1000 on the screenshot; null when the locator gives a point only. */
    val box: List<Int>?,
)
