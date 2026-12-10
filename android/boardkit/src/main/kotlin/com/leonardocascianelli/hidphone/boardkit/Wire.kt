package com.leonardocascianelli.hidphone.boardkit

import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

/**
 * Joins the `reply` notifications into lines: splits at `\n`, drops `\r`, and discards a line longer than
 * [MAX_BYTES] whole, so that the next line still parses.
 */
internal class LineSplitter {
    private val buffer = java.io.ByteArrayOutputStream()
    private var overflow = false

    fun feed(data: ByteArray): List<String> {
        val lines = mutableListOf<String>()
        for (byte in data) {
            when (byte) {
                CR -> continue
                LF -> {
                    // Not `toString(Charset)`: Android has it only from API 33, and the app runs on 31.
                    if (!overflow && buffer.size() > 0) lines += String(buffer.toByteArray(), Charsets.UTF_8)
                    reset()
                }
                else -> if (buffer.size() < MAX_BYTES) buffer.write(byte.toInt()) else overflow = true
            }
        }
        return lines
    }

    fun reset() {
        buffer.reset()
        overflow = false
    }

    companion object {
        const val MAX_BYTES = 512
        private const val CR = '\r'.code.toByte()
        private const val LF = '\n'.code.toByte()
    }
}

/** A reply line, split as the firmware's `line_id()` does. */
internal sealed interface ReplyLine {
    /** `<id> <text>`. */
    data class Reply(val id: Int, val text: String) : ReplyLine

    /** `? err <reason>`: the board found no valid id in a line. */
    data class NoId(val reason: String) : ReplyLine

    /** Anything else. */
    data object Other : ReplyLine

    companion object {
        fun parse(line: String): ReplyLine {
            val trimmed = line.trimStart(' ')
            if (trimmed.startsWith("? err ")) return NoId(trimmed.substring(6))
            val digits = trimmed.takeWhile { it in '0'..'9' }
            val rest = trimmed.substring(digits.length)
            val id = digits.takeIf { it.length in 1..10 }?.toLong()
            if (id == null || id > BoardSession.MAX_ID || !(rest.isEmpty() || rest[0] == ' ')) return Other
            return Reply(id.toInt(), rest.trimStart(' '))
        }
    }
}

/** The 12-byte value of the `status` characteristic (docs/protocol.md section 1). */
data class BoardStatus(
    val hidReady: Boolean,
    val buttonHeld: Boolean,
    val pairingOpen: Boolean,
    val absolutePointer: Boolean,
    /** Commands waiting in the board's queue, without the running one. */
    val queued: Int,
    val bonds: Int,
    val uptimeSeconds: Long,
    /** The id of the last command that ran to its reply; null before the first. */
    val lastId: Long?,
) {
    companion object {
        /** Null for a value of the wrong length or an unknown version. */
        fun parse(value: ByteArray): BoardStatus? {
            if (value.size != 12 || value[0] != 1.toByte()) return null
            fun u8(at: Int) = value[at].toInt() and 0xFF
            fun le32(at: Int) = (0..3).fold(0L) { sum, i -> sum or (u8(at + i).toLong() shl (8 * i)) }
            val flags = u8(1)
            val last = le32(8)
            return BoardStatus(
                hidReady = flags and 1 != 0,
                buttonHeld = flags and 2 != 0,
                pairingOpen = flags and 4 != 0,
                absolutePointer = flags and 8 != 0,
                queued = u8(2),
                bonds = u8(3),
                uptimeSeconds = le32(4),
                lastId = last.takeIf { it != 0xFFFF_FFFFL },
            )
        }
    }
}

/**
 * How long a client waits for the reply to [command], a line without its id: its run budget plus
 * [BoardSession.REPLY_MARGIN] (docs/protocol.md section 1, "Client rules", rule 5).
 */
fun replyDeadline(command: String): Duration = runBudget(command) + BoardSession.REPLY_MARGIN

/**
 * An upper bound of the board's run time for a command, from firmware/src/actions.c.
 * A report normally leaves at once: the board has 10 transmit buffers for an 8 ms step.
 */
internal fun runBudget(command: String): Duration {
    val words = command.split(' ').filter { it.isNotEmpty() }
    // Every MS argument is at most 60000; the clamp keeps a bad one from overflowing.
    fun ms(index: Int): Long = words.getOrNull(index)?.toLongOrNull()?.coerceIn(0, 60_000) ?: 0
    return when (words.firstOrNull()) {
        // Settle 60 ms, then hold MS.
        "longpress" -> ms(3).milliseconds + 1.seconds
        // Settle 60 ms, a glide of MS (or at most 250 steps of 8 ms), 120 ms of rest.
        "drag" -> ms(5).let { glide -> if (glide > 0) glide.milliseconds + 1.seconds else 3.seconds }
        // 16 ms per character; the whole command counts, as an upper bound.
        "type" -> (20L * command.encodeToByteArray().size).milliseconds + 1.seconds
        // The longest is a glide while the button is held: 250 steps of 8 ms.
        else -> 3.seconds
    }
}
