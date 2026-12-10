package com.leonardocascianelli.hidphone.framekit

import kotlin.math.roundToLong
import kotlin.time.ComparableTimeMark
import kotlin.time.Duration.Companion.seconds

/** Counts events in the last 2 s and reports them as events per second, rounded to 0.1. Not thread-safe. */
internal class RateMeter {
    private val times = ArrayDeque<ComparableTimeMark>()

    fun record(time: ComparableTimeMark) {
        trim(time)
        times.addLast(time)
    }

    fun rate(at: ComparableTimeMark): Double {
        trim(at)
        return (times.size / WINDOW_SECONDS * 10).roundToLong() / 10.0
    }

    private fun trim(time: ComparableTimeMark) {
        val cutoff = time - WINDOW
        while (times.isNotEmpty() && times.first() <= cutoff) times.removeFirst()
    }

    private companion object {
        val WINDOW = 2.seconds
        const val WINDOW_SECONDS = 2.0
    }
}
