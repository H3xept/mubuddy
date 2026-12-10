package com.leonardocascianelli.hidphone.rig

import com.leonardocascianelli.hidphone.boardkit.BoardPoint
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds

/** The reply of [board] to one line, running any command with the outcome [failure]. */
private fun reply(board: Board, line: String, failure: CommandFailure? = null): String =
    when (val step = board.receive(line, 1234.milliseconds)) {
        is Board.Step.Reply -> step.text
        is Board.Step.Run -> board.finish(step.id, failure)
    }

private fun reply(line: String, failure: CommandFailure? = null) = reply(Board(), line, failure)

class CommandLineTest {
    /** The lines that the app's `ActionPlanner` sends on Android; the rig must run every one. */
    @Test
    fun runsEveryLineThatTheAppSends() {
        val lines = listOf(
            "tap 0 32767", "tap 16384 16384", "longpress 16384 0 800", "drag 16384 26214 16384 6553 400",
            "drag 16384 26214 16384 6553", "key alt+escape", "key cmd+escape", "key ctrl+v", "key return",
            "type Hello, world! 42", "type a\tb  ", "type   hi there", "type \nfirst\nsecond\n\n third\n",
            "move 1 2", "moveby -5 7", "press", "release", "click", "flick 1 2 3 4", "home", "scroll -3", "reset",
        )
        for (line in lines) {
            BoardCommand.parse(line)
            assertIs<Board.Step.Run>(Board().receive("7 $line", Duration.ZERO), line)
        }
    }

    @Test
    fun parsesTheValues() {
        assertEquals(BoardCommand.Tap(BoardPoint(16384, 16384)), BoardCommand.parse("tap 16384 16384"))
        assertEquals(BoardCommand.Longpress(BoardPoint(16384, 0), 800), BoardCommand.parse("longpress 16384 0 800"))
        assertEquals(
            BoardCommand.Drag(BoardPoint(16384, 26214), BoardPoint(16384, 6553), 400),
            BoardCommand.parse("drag 16384 26214 16384 6553 400"),
        )
        assertEquals(BoardCommand.Drag(BoardPoint(1, 2), BoardPoint(3, 4), 0), BoardCommand.parse("drag 1  2 3 4"))
        assertEquals(BoardCommand.Key(KeyCombo(KeyCombo.CMD, 0x2C)), BoardCommand.parse("key cmd+space"))
        assertEquals(BoardCommand.Type("a\tb  "), BoardCommand.parse("type a\tb  "))
        assertEquals(BoardCommand.Type("hi there"), BoardCommand.parse("type    hi there"))
        assertEquals(BoardCommand.MoveBy(-32767, 32767), BoardCommand.parse("moveby -32767 32767"))
        assertEquals(BoardCommand.Scroll(-127), BoardCommand.parse("scroll -127"))
        assertEquals(BoardCommand.Home, BoardCommand.parse("home"))
    }
}

class ErrorTextTest {
    @Test
    fun givesTheFirmwareText() {
        val cases = listOf(
            "5 tap 1" to "5 err usage: tap X Y (0-32767)",
            "5 tap 1 32768" to "5 err usage: tap X Y (0-32767)",
            "5 tap 1 2 3" to "5 err usage: tap X Y (0-32767)",
            "5 tap x 2" to "5 err usage: tap X Y (0-32767)",
            "5 move 1" to "5 err usage: move X Y (0-32767)",
            "5 moveby 1 32768" to "5 err usage: moveby DX DY (-32767 to 32767)",
            "5 press 1" to "5 err usage: press",
            "5 longpress 1 2 0" to "5 err usage: longpress X Y MS (X, Y 0-32767; MS 1-60000)",
            "5 longpress 1 2 60001" to "5 err usage: longpress X Y MS (X, Y 0-32767; MS 1-60000)",
            "5 drag 1 2 3" to "5 err usage: drag X1 Y1 X2 Y2 [MS] (0-32767; MS 0-10000)",
            "5 drag 1 2 3 4 10001" to "5 err usage: drag X1 Y1 X2 Y2 [MS] (0-32767; MS 0-10000)",
            "5 flick 1 2 3 4 5" to "5 err usage: flick X1 Y1 X2 Y2 (0-32767)",
            "5 scroll 128" to "5 err usage: scroll N (-127 to 127)",
            "5 type" to "5 err usage: type TEXT",
            "5 type    " to "5 err usage: type TEXT",
            "5 key" to "5 err usage: key COMBO (e.g. cmd+space, return, volup)",
            "5 key cmd+a b" to "5 err usage: key COMBO (e.g. cmd+space, return, volup)",
            "5 key cmd+" to "5 err bad argument",
            "5 key cmd" to "5 err bad argument",
            "5 key cmd+shift" to "5 err bad argument",
            "5 key foo" to "5 err bad argument",
            "5 key a+cmd" to "5 err bad argument",
            "5 key cmd+é" to "5 err bad argument",
            // A media key takes no modifier.
            "5 key cmd+volup" to "5 err bad argument",
            "5 home 1" to "5 err usage: home",
            "5 reset now" to "5 err usage: reset",
            "5 ping 1" to "5 err usage: ping",
            "5 result" to "5 err usage: result ID",
            "5 result -1" to "5 err usage: result ID",
            "5 result 99" to "5 err unknown id",
            // The emulated board has no bonds and no bootloader.
            "5 unpair" to "5 err unknown command",
            "5 bootloader" to "5 err unknown command",
            "5 TAP 1 2" to "5 err unknown command",
            "ping" to "? err usage: <id> <verb> [args]",
            "x ping" to "? err usage: <id> <verb> [args]",
            "-1 ping" to "? err usage: <id> <verb> [args]",
            "2147483648 ping" to "? err usage: <id> <verb> [args]",
            "5" to "? err usage: <id> <verb> [args]",
            "   " to "? err usage: <id> <verb> [args]",
        )
        for ((line, expected) in cases) assertEquals(expected, reply(line), line)
    }

    @Test
    fun reportsHowFarATypeGot() {
        val typing = typingSteps("ab\tcé!")
        assertEquals(listOf(TypeStep.Text("ab"), TypeStep.Key(61), TypeStep.Text("c")), typing.steps)
        assertEquals(CommandFailure("typed 4 of 7: bad argument"), typing.failure)
        assertEquals("9 err typed 4 of 7: bad argument", reply("9 type   ab\tcé!", typing.failure))
    }
}

class BoardStateTest {
    @Test
    fun answersPingAndInfo() {
        assertEquals("5 ok", reply("5 ping"))
        assertEquals("42 ok fw=sim ptr=touch ready=1 buttons=0 bonds=1 pair=0 up=1234", reply("  42   info"))
        assertEquals(
            "42 ok fw=sim ptr=touch ready=1 buttons=1 bonds=1 pair=0 up=7",
            (Board().receive("42 info", 7.milliseconds, buttons = 1) as Board.Step.Reply).text,
        )
    }

    @Test
    fun resultReturnsTheNewestStoredReply() {
        val board = Board()
        assertEquals("5 ok", reply(board, "5 tap 1 2"))
        assertEquals("6 err usage: tap X Y (0-32767)", reply(board, "6 tap 1"))
        assertEquals("6 err adb: no: report failed (-5)", reply(board, "6 home", CommandFailure.adb("no")))
        assertEquals("7 ok ok", reply(board, "7 result 5"))
        assertEquals("8 ok ok ok", reply(board, "8 result 7"))
        assertEquals("9 ok err adb: no: report failed (-5)", reply(board, "9 result 6"))
        // A reply without an id takes no slot.
        assertEquals("? err usage: <id> <verb> [args]", reply(board, "x ping"))
        assertEquals("10 err unknown id", reply(board, "10 result 404"))
    }

    @Test
    fun ringKeepsTheLastEightReplies() {
        val board = Board()
        for (id in 1..8) reply(board, "$id ping")
        assertEquals("9 ok ok", reply(board, "9 result 1"))
        // That result took a slot, so 1 is gone now.
        assertEquals("10 err unknown id", reply(board, "10 result 1"))
    }

    @Test
    fun storesAtMost127Bytes() {
        val board = Board()
        val long = "x".repeat(200)
        reply(board, "1 home", CommandFailure(long))
        assertEquals("2 ok " + ("err $long").take(127), reply(board, "2 result 1"))
    }
}

class LineReaderTest {
    private fun LineReader.feed(text: String) = feed(text.toByteArray())

    @Test
    fun splitsLinesLikeTheFirmware() {
        val reader = LineReader()
        assertEquals(emptyList(), reader.feed("1 pi"))
        assertEquals(
            listOf(LineReader.Event.Line("1 ping"), LineReader.Event.Line("2 home")),
            reader.feed("ng\r\n\n\r\n2 home\n"),
        )
        val max = "a".repeat(255)
        assertEquals(listOf(LineReader.Event.Line(max)), reader.feed(max + "\n"))
    }

    @Test
    fun theFlushLineDropsAPartialLine() {
        val reader = LineReader()
        assertEquals(emptyList(), reader.feed("12 tap 1"))
        assertEquals(
            listOf(LineReader.Event.TooLong, LineReader.Event.Line("13 ping")),
            reader.feed(" ".repeat(256) + "\n13 ping\n"),
        )
    }
}

class GlideTest {
    @Test
    fun glidesAtTheFirmwareSpeed() {
        val a = BoardPoint(16384, 26214)
        assertEquals(8, BoardCommand.glideMilliseconds(a, a))
        assertEquals(88, BoardCommand.glideMilliseconds(a, BoardPoint(16384, 26214 - 2450)))
        assertEquals(1072, BoardCommand.glideMilliseconds(BoardPoint(0, 0), BoardPoint(0, 32767)))
        assertEquals(1072, BoardCommand.glideMilliseconds(BoardPoint(0, 0), BoardPoint(32767, 32767)))
        assertEquals(136, BoardCommand.flickMilliseconds(BoardPoint(0, 0), BoardPoint(0, 32767)))
    }
}
