package com.leonardocascianelli.hidphone.boardkit

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.seconds

class ReassemblyTest {
    private val splitter = LineSplitter()
    private fun feed(text: String) = splitter.feed(text.encodeToByteArray())

    @Test
    fun replySplitOverThreeNotifications() {
        assertEquals(emptyList(), feed("42 ok fw=0.3.0 ptr=abs"))
        assertEquals(emptyList(), feed(" ready=1 buttons=0 bonds=2"))
        assertEquals(listOf("42 ok fw=0.3.0 ptr=abs ready=1 buttons=0 bonds=2 pair=0 up=1"), feed(" pair=0 up=1\n"))
    }

    @Test
    fun twoRepliesInOneNotification() {
        assertEquals(listOf("1 ok", "2 err busy"), feed("1 ok\n2 err busy\n3"))
        assertEquals(listOf("3 ok"), feed(" ok\n"))
    }

    @Test
    fun carriageReturnDropped() {
        assertEquals(listOf("7 ok"), feed("7 ok\r\n"))
    }

    @Test
    fun overlongLineDiscardedAndNextParsed() {
        assertEquals(emptyList(), feed("x".repeat(LineSplitter.MAX_BYTES + 1)))
        assertEquals(listOf("8 ok"), feed("tail\n8 ok\n"))
    }

    @Test
    fun lineAtTheLimitKept() {
        val line = "x".repeat(LineSplitter.MAX_BYTES)
        assertEquals(listOf(line), feed("$line\n"))
    }
}

class ReplyLineTest {
    @Test
    fun splitsId() {
        val cases = listOf(
            "42 ok" to ReplyLine.Reply(42, "ok"),
            "2147483647 err busy" to ReplyLine.Reply(2147483647, "err busy"),
            "2147483648 ok" to ReplyLine.Other,
            "? err line too long (max 255)" to ReplyLine.NoId("line too long (max 255)"),
            "42ok" to ReplyLine.Other,
            "log hid ready" to ReplyLine.Other,
        )
        for ((line, expected) in cases) assertEquals(expected, ReplyLine.parse(line), line)
    }
}

class StatusTest {
    private fun bytes(vararg values: Int) = ByteArray(values.size) { values[it].toByte() }

    @Test
    fun fieldLayout() {
        val status = assertNotNull(BoardStatus.parse(bytes(1, 0b1011, 3, 2, 0x10, 0x27, 0, 0, 0x2A, 0, 0, 0x80)))
        assertTrue(status.hidReady)
        assertTrue(status.buttonHeld)
        assertFalse(status.pairingOpen)
        assertTrue(status.absolutePointer)
        assertEquals(3, status.queued)
        assertEquals(2, status.bonds)
        assertEquals(10000, status.uptimeSeconds)
        assertEquals(0x8000_002AL, status.lastId)
    }

    @Test
    fun noLastIdBeforeTheFirstCommand() {
        assertNull(assertNotNull(BoardStatus.parse(bytes(1, 0, 0, 1, 5, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF))).lastId)
    }

    @Test
    fun wrongLengthRejected() {
        assertNull(BoardStatus.parse(bytes(1, 0, 0, 1, 5, 0, 0, 0, 0, 0, 0)))
        assertNull(BoardStatus.parse(bytes(1, 0, 0, 1, 5, 0, 0, 0, 0, 0, 0, 0, 0)))
    }

    @Test
    fun wrongVersionRejected() {
        assertNull(BoardStatus.parse(bytes(2, 0, 0, 1, 5, 0, 0, 0, 0, 0, 0, 0)))
    }
}

class ReplyErrorTest {
    @Test
    fun everyReasonOfTheTable() {
        val cases = listOf(
            "err usage: tap X Y (0-32767)" to BoardReason.Usage("tap X Y (0-32767)"),
            "err unknown command" to BoardReason.UnknownCommand,
            "err not ready: pair the board, turn on AssistiveTouch" to BoardReason.NotReady,
            "err not in this pointer build" to BoardReason.NotInThisPointerBuild,
            "err bad argument" to BoardReason.BadArgument,
            "err report failed (-128)" to BoardReason.ReportFailed(-128),
            "err busy" to BoardReason.Busy,
            "err unknown id" to BoardReason.UnknownId,
            "err flash on fire" to BoardReason.Unlisted("flash on fire"),
        )
        for ((text, reason) in cases) {
            assertEquals(failure(BoardError.Board(reason, null)), parseReply(text), text)
            assertEquals(text.substring(4), BoardError.Board(reason, null).message, "the board's own text")
        }
    }

    @Test
    fun detailBeforeTheReason() {
        assertEquals(
            failure(BoardError.Board(BoardReason.BadArgument, "typed 3 of 5")),
            parseReply("err typed 3 of 5: bad argument"),
        )
        assertEquals(
            failure(BoardError.Board(BoardReason.NotReady, "typed 0 of 2")),
            parseReply("err typed 0 of 2: not ready: pair the board, turn on AssistiveTouch"),
        )
        assertEquals("typed 3 of 5: bad argument", BoardError.Board(BoardReason.BadArgument, "typed 3 of 5").message)
    }

    @Test
    fun okDetail() {
        assertEquals(Result.success(""), parseReply("ok"))
        assertEquals(Result.success("fw=0.3.0 ptr=abs"), parseReply("ok fw=0.3.0 ptr=abs"))
    }

    @Test
    fun neitherOkNorErr() {
        assertEquals(failure(BoardError.ProtocolError("maybe")), parseReply("maybe"))
    }
}

class BudgetTest {
    /** The board refuses it with `usage`; the budget must not overflow. */
    @Test
    fun hugeDurationArgumentIsClamped() {
        assertEquals(61.seconds, runBudget("longpress 1 1 9223372036854775807"))
    }
}

class BoardPointTest {
    /** A point off the diagonal, so that a swapped axis shows. */
    @Test
    fun fractionsKeepTheirAxes() {
        assertEquals(BoardPoint(8192, 3277), BoardPoint.fromFractions(0.25, 0.1))
    }

    @Test
    fun centreMatchesTheProtocolExample() {
        assertEquals(BoardPoint(16384, 16384), BoardPoint.fromFractions(0.5, 0.5))
    }

    @Test
    fun fractionsOutsideThePictureAreClamped() {
        assertEquals(BoardPoint(0, 32767), BoardPoint.fromFractions(-0.01, 1.01))
    }
}
