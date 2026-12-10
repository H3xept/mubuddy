package com.leonardocascianelli.hidphone.framekit

import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.TimeSource

/** What the screen did after an action, as [FrameClient.settle] saw it. */
sealed interface ScreenChange {
    /**
     * No counted frame newer than the action arrived within the bound: the action changed nothing that `changed`
     * counts. The capture sends no frame while the screen does not change.
     */
    data object Unchanged : ScreenChange

    /** The newest counted frame, after no newer counted frame arrived for the quiet time. */
    data class Settled(val frame: JpegFrame) : ScreenChange

    /** The newest counted frame at the bound. Counted frames still arrived less than the quiet time apart, as during a video. */
    data class Changing(val frame: JpegFrame) : ScreenChange
}

/**
 * The settle wait of the agent loop. Call it with the seq of the latest frame before an action. It waits for the
 * first counted frame with a higher seq, then returns the newest counted frame once no newer counted frame arrived
 * for [quiet]. [bound] limits the whole wait.
 *
 * [changed] tells whether a frame counts, and sees each frame at most once, in seq order; by default every frame
 * counts. A frame that does not count neither starts nor restarts the quiet time, so a still screen that the capture
 * sends again gives [ScreenChange.Unchanged] at the bound. The server keeps only its newest frame, so frames that
 * arrive between two polls are never seen. A server that stops during the wait (the capture ended) throws an
 * `IOException`.
 */
suspend fun FrameClient.settle(
    after: Long,
    bound: Duration,
    quiet: Duration = 300.milliseconds,
    changed: (JpegFrame) -> Boolean = { true },
): ScreenChange = settle(after, null, bound, quiet, changed)

/**
 * The same wait, for a screen that already changed: [from] is the newest counted frame, and its quiet time starts at
 * the call. So the result is never [ScreenChange.Unchanged]: `Settled(from)` when no counted frame follows it for
 * [quiet].
 */
suspend fun FrameClient.settle(
    from: JpegFrame,
    bound: Duration,
    quiet: Duration = 300.milliseconds,
    changed: (JpegFrame) -> Boolean = { true },
): ScreenChange = settle(from.seq, from, bound, quiet, changed)

private suspend fun FrameClient.settle(
    after: Long,
    newest: JpegFrame?,
    bound: Duration,
    quiet: Duration,
    changed: (JpegFrame) -> Boolean,
): ScreenChange {
    val clock = TimeSource.Monotonic
    val deadline = clock.markNow() + bound
    // The next poll waits after the newest frame seen, counted or not: the long poll answers at once with any newer
    // frame, so a frame that did not count would otherwise come back on every poll.
    var seen = after
    var latest = newest
    var quietSince = clock.markNow()
    while (true) {
        val now = clock.markNow()
        latest?.let { if (now - quietSince >= quiet) return ScreenChange.Settled(it) }
        if (now >= deadline) return latest?.let(ScreenChange::Changing) ?: ScreenChange.Unchanged
        val until = if (latest == null) deadline else minOf(deadline, quietSince + quiet)
        val frame = frame(seen, minOf(until - now, FrameClient.MAX_WAIT)) ?: continue
        seen = frame.seq
        if (changed(frame)) {
            latest = frame
            quietSince = clock.markNow()
        }
    }
}
