package com.leonardocascianelli.hidphone.rig

import com.leonardocascianelli.hidphone.boardkit.replyDeadline
import kotlin.time.Duration

/**
 * The board's side of docs/protocol.md section 1 without the gestures: ids, `ping`, `info`, `result`, the error
 * texts of `firmware/src/cmd.c`, and the ring of replies that `result` reads. It handles one line at a time.
 */
class Board {
    sealed interface Step {
        /** The reply line, without its `\n`. */
        data class Reply(val text: String) : Step

        /** A command to run on the emulator within [deadline], the app's wait for the reply; [finish] then gives its reply. */
        data class Run(val id: Int, val command: BoardCommand, val deadline: Duration) : Step
    }

    private val ring = ReplyRing()

    /** [uptime] goes into the `up=` field of `info`, [buttons] into its `buttons=` field. */
    fun receive(line: String, uptime: Duration, buttons: Int = 0): Step {
        val (idWord, afterId) = splitWord(line)
        val (verb, rest) = splitWord(afterId)
        val id = idWord.toIntOrNull()
        if (verb.isEmpty() || id == null || id < 0) return Step.Reply("? err usage: <id> <verb> [args]")
        return try {
            when (verb) {
                "ping" -> {
                    Form.PING.integers(rest)
                    Step.Reply(remember(id, "ok"))
                }
                "info" -> {
                    Form.INFO.integers(rest)
                    val ms = uptime.inWholeMilliseconds
                    Step.Reply(remember(id, "ok fw=sim ptr=touch ready=1 buttons=$buttons bonds=1 pair=0 up=$ms"))
                }
                "result" -> {
                    val asked = Form.RESULT.integers(rest)[0]
                    val stored = ring.text(asked) ?: throw CommandFailure.unknownId()
                    Step.Reply(remember(id, "ok $stored"))
                }
                else -> {
                    val command = BoardCommand.parse(verb, rest) ?: throw CommandFailure.unknownCommand()
                    Step.Run(id, command, replyDeadline(afterId))
                }
            }
        } catch (failure: CommandFailure) {
            Step.Reply(remember(id, "err ${failure.reason}"))
        }
    }

    /** The reply to a command that [receive] gave to run: `ok`, or the failure's reason. */
    fun finish(id: Int, failure: CommandFailure?): String =
        remember(id, failure?.let { "err ${it.reason}" } ?: "ok")

    private fun remember(id: Int, text: String): String {
        ring.put(id, text)
        return "$id $text"
    }

    companion object {
        const val LINE_TOO_LONG = "? err line too long (max 255)"
    }
}

/**
 * The last 8 replies that carry an id, as `firmware/src/reply_ring.c`: each without its id and cut at 127 bytes;
 * the newest one wins when several have the same id.
 */
class ReplyRing {
    private val entries = ArrayDeque<Pair<Int, String>>()

    fun put(id: Int, text: String) {
        if (entries.size == CAPACITY) entries.removeFirst()
        entries.addLast(id to cut(text))
    }

    fun text(id: Int): String? = entries.lastOrNull { it.first == id }?.second

    /** At most [MAX_BYTES] bytes of UTF-8; a character cut in two is dropped. */
    private fun cut(text: String): String {
        val bytes = text.toByteArray()
        if (bytes.size <= MAX_BYTES) return text
        return String(bytes, 0, MAX_BYTES).trimEnd('\uFFFD')
    }

    companion object {
        const val CAPACITY = 8
        const val MAX_BYTES = 127
    }
}

/**
 * Splits the client's bytes into lines, as `line_buf_put()` in `firmware/src/line.c`: drops `\r`, skips an empty
 * line, and reports a line of more than 255 bytes once, at its `\n`.
 */
class LineReader {
    sealed interface Event {
        data class Line(val text: String) : Event
        data object TooLong : Event
    }

    private val buffer = java.io.ByteArrayOutputStream()
    private var overflow = false

    fun feed(bytes: ByteArray, count: Int = bytes.size): List<Event> {
        val events = mutableListOf<Event>()
        for (i in 0 until count) {
            when (val byte = bytes[i]) {
                CR -> continue
                LF -> {
                    if (overflow) {
                        events += Event.TooLong
                    } else if (buffer.size() > 0) {
                        events += Event.Line(buffer.toString(Charsets.UTF_8))
                    }
                    buffer.reset()
                    overflow = false
                }
                else -> if (buffer.size() < MAX_BYTES) buffer.write(byte.toInt()) else overflow = true
            }
        }
        return events
    }

    companion object {
        const val MAX_BYTES = 255
        private const val CR = '\r'.code.toByte()
        private const val LF = '\n'.code.toByte()
    }
}
