package com.leonardocascianelli.hidphone.rig

import com.leonardocascianelli.hidphone.boardkit.replyDeadline
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue
import kotlin.time.Duration
import kotlinx.coroutines.test.runTest

/** A device shell that records each command and answers the screen query with [screen]. */
class FakeAdb(
    var screen: String = screenQuery(0),
    private val answer: (String) -> ShellResult = { ShellResult("", 0) },
) : Adb {
    val commands = mutableListOf<String>()

    /** The commands other than the screen queries. */
    val inputs get() = commands.filter { it != Screen.QUERY }

    override suspend fun shell(command: String, timeout: Duration): ShellResult {
        commands += command
        return if (command == Screen.QUERY) ShellResult(screen, 0) else answer(command)
    }
}

/** The output of [Screen.QUERY] for a 1080 x 2400 display at [rotation]. */
fun screenQuery(rotation: Int) =
    "Physical size: 1080x2400\n  Display: mDisplayId=0 rootTasks=4\n    mRotation=$rotation mDeferredRotationPauseCount=0"

/** Runs [line], a command without its id, with the app's reply deadline, as `rig serve` does. */
suspend fun EmulatorBoard.run(line: String) = run(BoardCommand.parse(line), replyDeadline(line))

class EmulatorBoardTest {
    @Test
    fun tapsTheScreenAsItShowsNow() = runTest {
        val adb = FakeAdb()
        val board = EmulatorBoard(adb)
        board.run("tap 16384 16384")
        adb.screen = screenQuery(1)
        board.run("tap 8192 24575")
        assertEquals(listOf("input tap 540 1200", "input tap 1799 809"), adb.inputs)
    }

    /** The touch build's deltas are natural units: in `right` the natural X runs up the screen as shown. */
    @Test
    fun aMovebyInLandscapeMovesAlongTheNaturalAxes() = runTest {
        val adb = FakeAdb(screenQuery(1))
        val board = EmulatorBoard(adb)
        board.run("move 8192 24575")
        board.run("press")
        board.run("moveby 8192 0")
        val inputs = adb.inputs.flatMap { it.split(" && ") }
        assertEquals("input motionevent DOWN 1799 809", inputs.first())
        assertEquals("input motionevent MOVE 1799 539", inputs.last())
    }

    /** A touch screen has no wheel: the touch build refuses `scroll` and touches nothing. */
    @Test
    fun aScrollIsNotInTheTouchBuild() = runTest {
        val adb = FakeAdb()
        val failure = assertFailsWith<CommandFailure> { EmulatorBoard(adb).run("scroll -3") }
        assertEquals("not in this pointer build", failure.reason)
        assertEquals(emptyList(), adb.commands)
    }

    @Test
    fun aLongPressIsASwipeInPlace() = runTest {
        val adb = FakeAdb()
        EmulatorBoard(adb).run("longpress 0 32767 800")
        assertEquals(listOf("input swipe 0 2399 0 2399 800"), adb.inputs)
    }

    @Test
    fun pressMoveAndReleaseHoldOneTouch() = runTest {
        val adb = FakeAdb()
        val board = EmulatorBoard(adb)
        board.run("move 16384 16384")
        assertEquals(emptyList(), adb.inputs, "a move without the button shows nothing on a touch screen")
        board.run("press")
        assertEquals(1, board.buttons)
        board.run("moveby 0 -8192")
        board.run("release")
        assertEquals(0, board.buttons)
        val inputs = adb.inputs.flatMap { it.split(" && ") }
        assertEquals("input motionevent DOWN 540 1200", inputs.first())
        assertEquals("input motionevent MOVE 540 600", inputs[inputs.size - 2])
        assertEquals("input motionevent UP 540 600", inputs.last())
        // A release without a press sends nothing.
        board.run("release")
        assertEquals(inputs.size, adb.inputs.flatMap { it.split(" && ") }.size)
    }

    /** A drag rests before it lifts, as the firmware does, so a list stops where it was dragged to. */
    @Test
    fun aDragRestsBeforeTheLift() = runTest {
        val adb = FakeAdb()
        EmulatorBoard(adb).run("drag 16384 26214 16384 6553 400")
        val (script, lift) = adb.inputs.single().split("; status=\$?; ")
        assertEquals("input motionevent UP 540 480; (exit \$status)", lift)
        val steps = script.split(" && ")
        assertEquals("input motionevent DOWN 540 1919", steps.first())
        val moves = steps.filter { it.startsWith("input motionevent MOVE") }
        // 400 ms at one event per 17 ms, then the four still moves.
        assertEquals(24 + 4, moves.size)
        assertEquals("input motionevent MOVE 540 480", moves[23])
        assertEquals(listOf("input motionevent MOVE 540 481", "sleep 0.03"), steps.takeLast(8).take(2))
    }

    /** The lift follows every step of the gesture whatever its status, so a failed step leaves no touch down. */
    @Test
    fun aFailedFlickStillLifts() = runTest {
        val adb = FakeAdb { ShellResult("Error: injection failed", 1) }
        val board = EmulatorBoard(adb)
        assertFailsWith<CommandFailure> { board.run("flick 16384 26214 16384 6553") }
        assertTrue(adb.inputs.single().endsWith("; status=\$?; input motionevent UP 540 480; (exit \$status)"))
        assertEquals(0, board.buttons)
    }

    /** A shell that dies in the middle of a drag: the lift runs on a new one; when that fails, `reset` lifts. */
    @Test
    fun aDragWhoseShellDiedLiftsOnTheNextShell() = runTest {
        var alive = 0
        val adb = FakeAdb { if (alive-- > 0) ShellResult("", 0) else throw AdbException("adb shell exited") }
        val board = EmulatorBoard(adb)
        assertFailsWith<CommandFailure> { board.run("drag 0 0 100 100") }
        assertEquals("input motionevent UP 3 7", adb.inputs.last())
        assertEquals(1, board.buttons, "the lift failed too: the touch counts as held")
        alive = 1
        board.run("reset")
        assertEquals("input motionevent UP 3 7", adb.inputs.last())
        assertEquals(0, board.buttons)
    }

    @Test
    fun aTypeStopsAtACharacterWithNoKey() = runTest {
        val adb = FakeAdb()
        val failure = assertFailsWith<CommandFailure> { EmulatorBoard(adb).run("type hi there\tok é") }
        assertEquals("typed 12 of 14: bad argument", failure.reason)
        assertEquals(listOf("input text 'hi%sthere' && input keyevent 61 && input text 'ok%s'"), adb.inputs)
    }

    /** `input` prints the exception and can still exit with 0. */
    @Test
    fun anInputErrorIsAReportFailure() = runTest {
        val output = "\nException occurred while executing 'keycombination':\n" +
            "java.lang.IllegalArgumentException: Unknown keycode: 0\n\tat com.android.server.input.InputShellCommand"
        val adb = FakeAdb { ShellResult(output, 0) }
        val failure = assertFailsWith<CommandFailure> { EmulatorBoard(adb).run("key alt+escape") }
        assertEquals("adb: Unknown keycode: 0: report failed (-5)", failure.reason)
    }

    @Test
    fun aShellThatFailsIsAReportFailure() = runTest {
        val adb = object : Adb {
            override suspend fun shell(command: String, timeout: Duration): ShellResult = throw AdbException("adb shell exited")
        }
        val failure = assertFailsWith<CommandFailure> { EmulatorBoard(adb).run("tap 1 2") }
        assertTrue(failure.reason.startsWith("adb: adb shell exited"), failure.reason)
    }
}
