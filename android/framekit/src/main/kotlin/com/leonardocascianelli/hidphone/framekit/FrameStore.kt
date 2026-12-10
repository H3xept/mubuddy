package com.leonardocascianelli.hidphone.framekit

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.time.ComparableTimeMark
import kotlin.time.Duration
import kotlin.time.TimeSource

/**
 * Holds only the latest frame. There is no frame queue anywhere.
 *
 * The capture calls [publish] for every kept frame. The store numbers frames 1, 2, 3, ..., keeps the newest encoder,
 * and runs it only when a client asks for a JPEG and the cached JPEG belongs to an older `seq`. One encode runs at a
 * time, so one `seq` is encoded once however many clients ask at the same time. A frame whose encoder throws is
 * tried again on the next request.
 *
 * @param now the clock for frame ages and fps. Tests inject their own.
 */
class FrameStore(internal val now: () -> ComparableTimeMark = { TimeSource.Monotonic.markNow() }) {
    private class Frame(
        val seq: Long,
        val meta: FrameMeta,
        val capturedAt: ComparableTimeMark,
        val encode: () -> ByteArray,
    )

    private val lock = Any()
    private var latest: Frame? = null
    private var cache: EncodedFrame? = null
    private var live = true
    private val fpsIn = RateMeter()
    private val fpsOut = RateMeter()
    private var clients = 0

    /** The latest `seq`, for the waiters: long polls and streams. */
    private val published = MutableStateFlow(0L)
    private val encoding = Mutex()

    /**
     * Makes [meta] the latest frame and wakes long polls and streams waiting for a newer `seq`. [encode] runs later,
     * only if a client asks for this frame, and again only if it threw. It runs on the client's thread, never at the
     * same time as another encoder of this store. Returns the `seq` assigned to the frame.
     */
    fun publish(meta: FrameMeta, encode: () -> ByteArray): Long {
        val time = now()
        val seq = synchronized(lock) {
            val seq = (latest?.seq ?: 0) + 1
            latest = Frame(seq, meta, meta.capturedAt ?: time, encode)
            cache = null
            fpsIn.record(time)
            published.value = seq
            seq
        }
        return seq
    }

    /**
     * Sets the `live` flag that `/status` reports. Call `setLive(false)` when the capture stops. `/status` reports
     * `live: false` until the first frame regardless.
     */
    fun setLive(live: Boolean) {
        synchronized(lock) { this.live = live }
    }

    /** The latest `seq`; 0 before the first frame. */
    val seq: Long
        get() = synchronized(lock) { latest?.seq ?: 0 }

    /** The `/status` body, with [lan] as the server reports it. */
    internal fun status(lan: Boolean = false): FrameStatus {
        val time = now()
        return synchronized(lock) {
            val frame = latest
            FrameStatus(
                live = live && frame != null,
                seq = frame?.seq ?: 0,
                ageMs = frame?.let { ageMs(it.capturedAt, time) } ?: 0,
                width = frame?.meta?.width ?: 0,
                height = frame?.meta?.height ?: 0,
                orientation = frame?.meta?.orientation ?: FrameOrientation.UP,
                fpsIn = fpsIn.rate(time),
                fpsOut = fpsOut.rate(time),
                clients = clients,
                lan = lan,
            )
        }
    }

    internal fun ageMs(frame: EncodedFrame): Int = ageMs(frame.capturedAt, now())

    /** The JPEG of the latest frame, encoding it if the cache holds an older `seq`. `null` before the first frame. */
    internal suspend fun latestJpeg(): EncodedFrame? {
        synchronized(lock) {
            val frame = latest ?: return null
            cache?.takeIf { it.seq == frame.seq }?.let { return it }
        }
        // Re-reads the latest frame under the mutex, so requests queued behind one encode reuse its result.
        return encoding.withLock {
            val (frame, cached) = synchronized(lock) { latest!! to cache }
            if (cached != null && cached.seq == frame.seq) return@withLock cached
            val encoded = EncodedFrame(
                frame.seq,
                frame.meta.width,
                frame.meta.height,
                frame.meta.orientation,
                frame.capturedAt,
                frame.encode(),
            )
            synchronized(lock) {
                if (latest?.seq == encoded.seq) cache = encoded
            }
            encoded
        }
    }

    /** Suspends until a frame with `seq > after` exists. */
    internal suspend fun waitForFrame(after: Long) {
        published.first { it > after }
    }

    /** Like [waitForFrame], but gives up and returns `false` after [timeout]. */
    internal suspend fun waitForFrame(after: Long, timeout: Duration): Boolean {
        if (seq > after) return true
        return withTimeoutOrNull(timeout) { waitForFrame(after) } != null
    }

    internal fun clientBegan() {
        synchronized(lock) { clients += 1 }
    }

    internal fun clientEnded() {
        synchronized(lock) { clients -= 1 }
    }

    /** Counts one JPEG written to a client, for `fpsOut`. */
    internal fun noteFrameSent() {
        val time = now()
        synchronized(lock) { fpsOut.record(time) }
    }

    private fun ageMs(capturedAt: ComparableTimeMark, time: ComparableTimeMark): Int =
        (time - capturedAt).inWholeMilliseconds.coerceIn(0, Int.MAX_VALUE.toLong()).toInt()
}
