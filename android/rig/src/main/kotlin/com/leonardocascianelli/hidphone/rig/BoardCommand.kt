package com.leonardocascianelli.hidphone.rig

import com.leonardocascianelli.hidphone.boardkit.BoardPoint
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** A board command that acts on the phone. `ping`, `info` and `result` concern the board itself; [Board] answers them. */
sealed interface BoardCommand {
    data class Tap(val point: BoardPoint) : BoardCommand
    data class Move(val point: BoardPoint) : BoardCommand
    data class MoveBy(val dx: Int, val dy: Int) : BoardCommand
    data object Press : BoardCommand
    data object Release : BoardCommand
    data object Click : BoardCommand
    data class Longpress(val point: BoardPoint, val ms: Int) : BoardCommand
    /** [ms] 0 is the firmware's speed-based glide. */
    data class Drag(val from: BoardPoint, val to: BoardPoint, val ms: Int) : BoardCommand
    data class Flick(val from: BoardPoint, val to: BoardPoint) : BoardCommand
    data object Home : BoardCommand
    data class Scroll(val steps: Int) : BoardCommand
    /** The text after the spaces that follow `type`; never empty. */
    data class Type(val text: String) : BoardCommand
    data class Key(val combo: KeyCombo) : BoardCommand
    data object Reset : BoardCommand

    companion object {
        /**
         * Parses `<verb> [args]`, a line without its id, as `firmware/src/cmd.c` does.
         * Throws the firmware's reason: `unknown command`, `usage: ...` or `bad argument`.
         */
        fun parse(command: String): BoardCommand {
            val (verb, rest) = splitWord(command)
            return parse(verb, rest) ?: throw CommandFailure.unknownCommand()
        }

        /** Null when [verb] is not one of these commands. [rest] starts after the single space that follows the verb. */
        internal fun parse(verb: String, rest: String): BoardCommand? = when (verb) {
            "tap" -> Form.TAP.integers(rest).let { Tap(BoardPoint(it[0], it[1])) }
            "move" -> Form.MOVE.integers(rest).let { Move(BoardPoint(it[0], it[1])) }
            "moveby" -> Form.MOVEBY.integers(rest).let { MoveBy(it[0], it[1]) }
            "press" -> Form.PRESS.integers(rest).let { Press }
            "release" -> Form.RELEASE.integers(rest).let { Release }
            "click" -> Form.CLICK.integers(rest).let { Click }
            "longpress" -> Form.LONGPRESS.integers(rest).let { Longpress(BoardPoint(it[0], it[1]), it[2]) }
            "drag" -> Form.DRAG.integers(rest).let {
                Drag(BoardPoint(it[0], it[1]), BoardPoint(it[2], it[3]), if (it.size == 5) it[4] else 0)
            }
            "flick" -> Form.FLICK.integers(rest).let { Flick(BoardPoint(it[0], it[1]), BoardPoint(it[2], it[3])) }
            "home" -> Form.HOME.integers(rest).let { Home }
            "scroll" -> Form.SCROLL.integers(rest).let { Scroll(it[0]) }
            "reset" -> Form.RESET.integers(rest).let { Reset }
            "type" -> {
                // The board drops every space between `type` and the text.
                val text = rest.trimStart(' ')
                if (text.isEmpty()) throw CommandFailure.usage("type TEXT")
                Type(text)
            }
            "key" -> {
                val words = rest.split(' ').filter { it.isNotEmpty() }
                if (words.size != 1) throw CommandFailure.usage("key COMBO (e.g. cmd+space, return, volup)")
                Key(KeyCombo.parse(words[0]) ?: throw CommandFailure.badArgument())
            }
            else -> null
        }

        /**
         * The glide of a `drag` with MS 0 in `firmware/src/actions.c`: one 8 ms report per 245 units of the longer
         * axis, plus one, at most 250.
         */
        fun glideMilliseconds(from: BoardPoint, to: BoardPoint): Int = reports(from, to, 245) * 8

        /** The stroke of a `flick`: one 8 ms report per 2000 units of the longer axis, plus one, at most 250. */
        fun flickMilliseconds(from: BoardPoint, to: BoardPoint): Int = reports(from, to, 2000) * 8

        private fun reports(from: BoardPoint, to: BoardPoint, step: Int): Int {
            val distance = max(abs(to.x - from.x), abs(to.y - from.y))
            return min(distance / step + 1, 250)
        }
    }
}

/** Why the board refused or failed a command: the `<reason>` of `<id> err <reason>`, in the firmware's words. */
class CommandFailure(val reason: String) : Exception(reason) {
    override fun equals(other: Any?): Boolean = other is CommandFailure && other.reason == reason
    override fun hashCode(): Int = reason.hashCode()

    companion object {
        fun unknownCommand() = CommandFailure("unknown command")
        fun badArgument() = CommandFailure("bad argument")
        fun unknownId() = CommandFailure("unknown id")
        fun usage(synopsis: String) = CommandFailure("usage: $synopsis")

        /** A verb that the board's pointer build lacks, such as `scroll` on the touch build. */
        fun notInThisPointerBuild() = CommandFailure("not in this pointer build")

        /** A `type` that stopped at a character with no US key, after [typed] of [total] bytes. */
        fun typed(typed: Int, total: Int) = CommandFailure("typed $typed of $total: bad argument")

        /**
         * The emulator refused the input. The board's closest reason is a report that Bluetooth refused (errno EIO);
         * the adb message goes before it as the detail.
         */
        fun adb(message: String): CommandFailure {
            val line = message.lines().map { it.trim() }.filter { it.isNotEmpty() }.joinToString(" ")
            return CommandFailure("adb: $line: report failed (-5)")
        }
    }
}

/** The integer arguments of one verb: its synopsis and a range per argument, as `commands[]` in `firmware/src/cmd.c`. */
internal class Form(val synopsis: String, val ranges: List<IntRange>, val required: Int = ranges.size) {
    /** The space-separated integers of [rest]. A missing, extra, non-decimal or out-of-range one is a usage error. */
    fun integers(rest: String): List<Int> {
        val words = rest.split(' ').filter { it.isNotEmpty() }
        if (words.size < required || words.size > ranges.size) throw CommandFailure.usage(synopsis)
        return words.zip(ranges) { word, range ->
            word.toIntOrNull()?.takeIf { it in range } ?: throw CommandFailure.usage(synopsis)
        }
    }

    companion object {
        private val COORDINATE = 0..BoardPoint.MAX_UNIT
        private val DELTA = -BoardPoint.MAX_UNIT..BoardPoint.MAX_UNIT
        val TAP = Form("tap X Y (0-32767)", listOf(COORDINATE, COORDINATE))
        val MOVE = Form("move X Y (0-32767)", listOf(COORDINATE, COORDINATE))
        val MOVEBY = Form("moveby DX DY (-32767 to 32767)", listOf(DELTA, DELTA))
        val PRESS = Form("press", emptyList())
        val RELEASE = Form("release", emptyList())
        val CLICK = Form("click", emptyList())
        val LONGPRESS = Form("longpress X Y MS (X, Y 0-32767; MS 1-60000)", listOf(COORDINATE, COORDINATE, 1..60_000))
        val DRAG = Form(
            "drag X1 Y1 X2 Y2 [MS] (0-32767; MS 0-10000)",
            listOf(COORDINATE, COORDINATE, COORDINATE, COORDINATE, 0..10_000), required = 4,
        )
        val FLICK = Form("flick X1 Y1 X2 Y2 (0-32767)", listOf(COORDINATE, COORDINATE, COORDINATE, COORDINATE))
        val HOME = Form("home", emptyList())
        val SCROLL = Form("scroll N (-127 to 127)", listOf(-127..127))
        val RESET = Form("reset", emptyList())
        val PING = Form("ping", emptyList())
        val INFO = Form("info", emptyList())
        val RESULT = Form("result ID", listOf(0..Int.MAX_VALUE))
    }
}

/**
 * Splits off the first space-separated word, as `next_word()` in `firmware/src/cmd.c`: the rest starts after the
 * single space that ends the word.
 */
internal fun splitWord(text: String): Pair<String, String> {
    val start = text.trimStart(' ')
    val end = start.indexOf(' ').let { if (it < 0) start.length else it }
    return start.substring(0, end) to start.substring(minOf(end + 1, start.length))
}
