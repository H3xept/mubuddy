package com.leonardocascianelli.hidphone.framekit

import kotlin.time.ComparableTimeMark
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

/**
 * Decides which captured frames the capture keeps, so that at most `fpsCap` frames per second pass over a long time.
 *
 * Time is cut into slots of `1 / fpsCap` seconds, and each slot lets one frame pass. A frame that arrives late for its
 * slot does not move the next slot. So a screen that delivers 30 frames per second keeps all of them at `fpsCap` 30,
 * although its frames arrive a fraction of a millisecond early or late. The cost: after a late frame, the next kept
 * frame can follow sooner than `1 / fpsCap`. Not thread-safe.
 */
class CaptureThrottle {
    /** The start of the slot that the last kept frame used. */
    private var slot: ComparableTimeMark? = null

    /** Whether to keep the frame that arrives at [at]. The first frame is kept. [fpsCap] may differ on every call. */
    fun keep(at: ComparableTimeMark, fpsCap: Double): Boolean {
        val interval = interval(fpsCap)
        val slot = slot
        if (slot == null) {
            this.slot = at
            return true
        }
        if (at - slot < interval) return false
        // A source that paused does not save up slots: the slot start trails `at` by one interval at most.
        this.slot = maxOf(slot + interval, at - interval)
        return true
    }

    /**
     * How long after [at] a frame would be kept; zero when [keep] would keep it at [at]. The capture holds the newest
     * frame back for this long instead of dropping it, because the screen may send no further frame.
     */
    fun delay(at: ComparableTimeMark, fpsCap: Double): Duration {
        val slot = slot ?: return Duration.ZERO
        return (slot + interval(fpsCap) - at).coerceAtLeast(Duration.ZERO)
    }

    private fun interval(fpsCap: Double): Duration = (1 / fpsCap).seconds
}
