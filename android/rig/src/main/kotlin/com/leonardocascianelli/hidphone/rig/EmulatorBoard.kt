package com.leonardocascianelli.hidphone.rig

import com.leonardocascianelli.hidphone.boardkit.BoardPoint
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.time.Duration

/**
 * Runs board commands on one Android emulator through its shell, as the board runs them on the phone: each call
 * returns once `input` injected the events. The TCP board of `rig serve` uses it. It runs one command at a time; a
 * caller waits for each [run] before the next.
 *
 * The board is the touch build (`ptr=touch`): a finger on the emulator's screen. Its positions are units of the
 * phone's natural (portrait) frame, and [Screen.pixel] turns each into the pixel of the screen as shown. `press`
 * puts the finger down where the position is, `move` with the finger down glides it, `release` lifts it; a `move`
 * without the finger down shows nothing, as a touch screen has no hover. `moveby` adds its deltas in natural units.
 * A touch screen has no wheel, so `scroll` fails with the touch build's reason. The screen's size and rotation are
 * read before each command that points, as an app can turn the screen at any time.
 */
class EmulatorBoard(private val adb: Adb) {
    private var position = BoardPoint(0, 0)
    private var held = false

    /** The `buttons` field of `info`: 1 while a `press` holds the touch down. */
    val buttons: Int get() = if (held) 1 else 0

    /**
     * Runs [command]; throws the board's reason when it fails, e.g. `typed 3 of 5: bad argument`. A shell call that
     * takes longer than [deadline], the app's wait for the reply, fails.
     */
    suspend fun run(command: BoardCommand, deadline: Duration) {
        try {
            when (command) {
                is BoardCommand.Type -> {
                    val typing = typingSteps(command.text)
                    if (typing.steps.isNotEmpty()) input(typing.steps.map(::typeCommand), deadline)
                    typing.failure?.let { throw it }
                }
                is BoardCommand.Key -> input(listOf(keyCommand(command.combo)), deadline)
                BoardCommand.Home -> input(listOf("input keyevent $KEYCODE_HOME"), deadline)
                is BoardCommand.Scroll -> throw CommandFailure.notInThisPointerBuild()
                BoardCommand.Reset -> if (held) {
                    input(listOf(motion("UP", screen().pixel(position))), deadline)
                    held = false
                }
                else -> point(command, screen(), deadline)
            }
        } catch (e: AdbException) {
            throw CommandFailure.adb(e.message ?: "adb failed")
        }
    }

    /** The commands that move the pointer, on [screen]. */
    private suspend fun point(command: BoardCommand, screen: Screen, deadline: Duration) {
        val pixel = screen::pixel
        when (command) {
            is BoardCommand.Tap -> {
                position = command.point
                input(listOf("input tap ${pixel(command.point).text}"), deadline)
            }
            is BoardCommand.Move -> moveTo(command.point, screen, deadline)
            is BoardCommand.MoveBy -> {
                val to = BoardPoint(clamp(position.x + command.dx), clamp(position.y + command.dy))
                moveTo(to, screen, deadline)
            }
            BoardCommand.Press -> if (!held) {
                input(listOf(motion("DOWN", pixel(position))), deadline)
                held = true
            }
            BoardCommand.Release -> if (held) {
                input(listOf(motion("UP", pixel(position))), deadline)
                held = false
            }
            BoardCommand.Click -> input(listOf("input tap ${pixel(position).text}"), deadline)
            is BoardCommand.Longpress -> {
                position = command.point
                // A long press is a swipe in place.
                val p = pixel(command.point).text
                input(listOf("input swipe $p $p ${command.ms}"), deadline)
            }
            is BoardCommand.Drag -> {
                position = command.to
                gesture(dragScript(command, screen), motion("UP", pixel(command.to)), deadline)
            }
            is BoardCommand.Flick -> {
                position = command.to
                gesture(flickScript(command, screen), motion("UP", pixel(command.to)), deadline)
            }
            else -> error("not a pointer command: $command")
        }
    }

    private suspend fun moveTo(to: BoardPoint, screen: Screen, deadline: Duration) {
        val from = position
        position = to
        // Without the touch down the pointer has nothing to show on a touch screen.
        if (held) input(glide(from, to, BoardCommand.glideMilliseconds(from, to), screen), deadline)
    }

    private suspend fun screen(): Screen {
        val result = adb.shell(Screen.QUERY)
        return Screen.parse(result.output) ?: throw AdbException("cannot read the screen size: ${result.output}")
    }

    /**
     * Runs a gesture that puts the touch down, and then [lift], also when a step of [script] fails. When the shell
     * itself dies or takes too long, the lift runs again on a new shell; when that fails too, the touch counts as
     * held, and `release` or `reset` lifts it.
     */
    private suspend fun gesture(script: List<String>, lift: String, deadline: Duration) {
        held = true
        val result = try {
            adb.shell("${script.joinToString(" && ")}; status=\$?; $lift; (exit \$status)", deadline)
        } catch (e: AdbException) {
            runCatching { adb.shell(lift) }.onSuccess { held = false }
            throw e
        }
        held = false
        requireSuccess(result)
    }

    /** Runs [commands] in one shell call, each after the one before it succeeded. */
    private suspend fun input(commands: List<String>, deadline: Duration) {
        requireSuccess(adb.shell(commands.joinToString(" && "), deadline))
    }

    /** Throws the failure of an `input` run. */
    private fun requireSuccess(result: ShellResult) {
        // `input` prints an exception and still exits with 0 for some errors, e.g. an argument it cannot read.
        val lines = result.output.lines()
        val failure = lines.firstOrNull { "Exception: " in it }?.substringAfter("Exception: ")
            ?: lines.firstOrNull { "Exception" in it || it.startsWith("Error") }
        if (result.status != 0 || failure != null) {
            throw AdbException(failure ?: result.output.ifBlank { "exit status ${result.status}" })
        }
    }

    companion object {
        private const val KEYCODE_HOME = 3

        /**
         * What one `input motionevent` costs on the API 35 emulator: 52 in a shell loop took 868 ms. A glide sends
         * one event per this many milliseconds of its length, with no sleep between them: each event is a step.
         */
        const val MOTION_EVENT_MS = 17

        private val Pixel.text get() = "$x $y"
        private fun clamp(unit: Int) = unit.coerceIn(0, BoardPoint.MAX_UNIT)
        private fun motion(action: String, p: Pixel) = "input motionevent $action ${p.text}"

        /** The shell command of one step of a `type`. */
        fun typeCommand(step: TypeStep): String = when (step) {
            is TypeStep.Text -> inputTextCommand(step.text)
            is TypeStep.Key -> "input keyevent ${step.keycode}"
        }

        /** A key alone is `input keyevent`; a key with modifiers is `input keycombination` (API 33 and later). */
        fun keyCommand(combo: KeyCombo): String {
            val codes = combo.keycodes
            return if (codes.size == 1) "input keyevent ${codes[0]}" else "input keycombination ${codes.joinToString(" ")}"
        }

        /**
         * A `drag` as `actions.c` makes it, without its lift: the touch goes down at the start and waits 30 ms, glides
         * to the end over MS (or at the firmware's speed for MS 0), and rests with small still moves for 120 ms so
         * that a dragged list stops where it is. An `input swipe` would lift while moving, and the list would fling on.
         */
        fun dragScript(drag: BoardCommand.Drag, screen: Screen): List<String> {
            val ms = if (drag.ms > 0) drag.ms else BoardCommand.glideMilliseconds(drag.from, drag.to)
            val end = screen.pixel(drag.to)
            val rest = (0 until 4).flatMap { i ->
                // About one pixel down and back, as `rest_still()` does with 16 units.
                listOf(motion("MOVE", Pixel(end.x, if (i % 2 == 0) minOf(end.y + 1, screen.height - 1) else end.y)), "sleep 0.03")
            }
            return listOf(motion("DOWN", screen.pixel(drag.from)), "sleep 0.03") + glide(drag.from, drag.to, ms, screen) + rest
        }

        /** A `flick` without its lift: down, a fast stroke at 2000 units a step, and 20 ms before the lift, no rest. */
        fun flickScript(flick: BoardCommand.Flick, screen: Screen): List<String> =
            listOf(motion("DOWN", screen.pixel(flick.from)), "sleep 0.03") +
                glide(flick.from, flick.to, BoardCommand.flickMilliseconds(flick.from, flick.to), screen) +
                listOf("sleep 0.02")

        /** The MOVE events of a glide of [ms] from [from] to [to]: evenly spaced, the last one at [to]. */
        fun glide(from: BoardPoint, to: BoardPoint, ms: Int, screen: Screen): List<String> {
            val n = max(1, (ms.toDouble() / MOTION_EVENT_MS).roundToInt())
            return (1..n).map { i ->
                val p = BoardPoint(from.x + (to.x - from.x) * i / n, from.y + (to.y - from.y) * i / n)
                motion("MOVE", screen.pixel(p))
            }
        }
    }
}
