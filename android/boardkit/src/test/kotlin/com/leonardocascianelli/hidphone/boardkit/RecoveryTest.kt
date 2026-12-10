package com.leonardocascianelli.hidphone.boardkit

import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

/** "100 type" and 40 characters: a 50-byte line, 3 chunks at a write length of 20. */
private val threeChunkCommand = "type " + "x".repeat(40)

private val disconnected = failure(BoardError.OutcomeUnknown(UnknownReason.Disconnected))

/**
 * Sends `ping` as id 100, lets the board acknowledge it (or not), takes the link down, and brings it back; the
 * session then writes `result 100`.
 */
@OptIn(ExperimentalCoroutinesApi::class)
private fun TestScope.pingThenReconnect(
    acknowledged: Boolean = true,
    writeLength: Int = 62,
): Triple<BoardSession, FakeTransport, Deferred<Result<String>>> {
    val (session, link) = readySession(writeLength)
    val task = start(session, "ping")
    if (acknowledged) link.ack()
    runCurrent()
    link.down()
    runCurrent()
    link.ready(writeLength)
    assertEquals(2, writes(link))
    return Triple(session, link, task)
}

@OptIn(ExperimentalCoroutinesApi::class)
class DisconnectTest {
    @Test
    fun lastChunkNotWrittenFailsAtOnce() = runTest {
        val (session, link) = readySession(writeLength = 20)
        val task = start(session, threeChunkCommand)
        link.ack()
        assertEquals(2, writes(link))
        link.down()
        assertEquals(failure(BoardError.NotRun(NotRunReason.LinkLost)), outcome(task))
        assertEquals(2, link.writes.size)
    }

    @Test
    fun recoveredOkWithDetail() = runTest {
        val (_, link, task) = pingThenReconnect()
        assertEquals("101 result 100", link.lines.last())
        link.ack()
        link.reply("101 ok ok fw=0.3.0")
        assertEquals(Result.success("fw=0.3.0"), outcome(task))
    }

    @Test
    fun recoveredBusyFails() = runTest {
        val (_, link, task) = pingThenReconnect()
        link.ack()
        link.reply("101 ok err busy")
        assertEquals(failure(BoardError.Board(BoardReason.Busy, null)), outcome(task))
    }

    @Test
    fun unknownIdAfterTheAcknowledgementIsUnknown() = runTest {
        val (_, link, task) = pingThenReconnect()
        link.ack()
        link.reply("101 err unknown id")
        assertEquals(disconnected, outcome(task))
    }

    @Test
    fun unknownIdWithoutTheAcknowledgementDidNotRun() = runTest {
        val (_, link, task) = pingThenReconnect(acknowledged = false, writeLength = 512)
        assertEquals("101 result 100", link.lines.last())
        link.ack()
        link.reply("101 err unknown id")
        assertEquals(failure(BoardError.NotRun(NotRunReason.LinkLost)), outcome(task))
    }

    @Test
    fun noLinkWithinEightSeconds() = runTest {
        val (session, link) = readySession()
        val task = start(session, "ping")
        link.ack()
        link.down()
        advance(8.seconds - 1.milliseconds)
        assertTrue(!task.isCompleted)
        advance(1.milliseconds)
        assertEquals(disconnected, outcome(task))
        assertEquals(1, link.writes.size)
    }

    @Test
    fun secondDisconnectDuringRecovery() = runTest {
        val (_, link, task) = pingThenReconnect()
        link.down()
        assertEquals(disconnected, outcome(task))
    }

    @Test
    fun resultWithoutReply() = runTest {
        val (_, link, task) = pingThenReconnect()
        link.ack()
        advance(5.seconds)
        assertEquals(disconnected, outcome(task))
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class AbortTest {
    private fun TestScope.abort(session: BoardSession) = backgroundScope.launch { session.abort() }.also { runCurrent() }

    @Test
    fun queuedAndInFlightFailWithCancelled() = runTest {
        val (session, link) = readySession()
        val inFlight = start(session, "tap 1 1")
        val queued = start(session, "tap 2 2")
        link.ack()
        val abort = abort(session)
        assertEquals(failure(BoardError.Cancelled), outcome(inFlight))
        assertEquals(failure(BoardError.Cancelled), outcome(queued))
        assertEquals(2, writes(link))
        assertEquals(listOf("100 tap 1 1", "101 reset"), link.lines)
        link.ack()
        link.reply("101 ok")
        runCurrent()
        assertTrue(abort.isCompleted)
    }

    @Test
    fun resetFollowsTheUnfinishedChunks() = runTest {
        val (session, link) = readySession(writeLength = 20)
        val task = start(session, threeChunkCommand)
        link.ack()
        assertEquals(2, writes(link))
        val abort = abort(session)
        assertEquals(failure(BoardError.Cancelled), outcome(task))
        link.ack()
        assertEquals(3, writes(link))
        link.ack()
        assertEquals(4, writes(link))
        assertContentEquals("100 $threeChunkCommand\n101 reset\n".encodeToByteArray(), link.bytes)
        link.ack()
        link.reply("101 ok")
        runCurrent()
        assertTrue(abort.isCompleted)
    }

    @Test
    fun abortDuringRecoveryWritesResetAfterTheResultLine() = runTest {
        val (session, link, task) = pingThenReconnect()
        val abort = abort(session)
        assertEquals(failure(BoardError.Cancelled), outcome(task))
        link.ack()
        assertEquals(3, writes(link))
        assertEquals(listOf("100 ping", "101 result 100", "102 reset"), link.lines)
        link.ack()
        link.reply("102 ok")
        runCurrent()
        assertTrue(abort.isCompleted)
    }

    @Test
    fun abortWithTheLinkDownWritesNothing() = runTest {
        val (session, link) = readySession()
        val task = start(session, "tap 1 1")
        link.ack()
        link.down()
        runCurrent()
        session.abort()
        assertEquals(failure(BoardError.Cancelled), outcome(task))
        link.ready()
        assertEquals(1, writes(link))
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class CancellationTest {
    @Test
    fun cancelledSendEndsAtOnceAndItsLateReplyIsDropped() = runTest {
        val (session, link) = readySession()
        val first = start(session, "tap 1 1")
        link.ack()
        first.cancel()
        runCurrent()
        assertTrue(first.wasCancelled())

        val second = start(session, "info")
        assertEquals(1, writes(link), "the cancelled command keeps the line until its reply")
        link.reply("100 ok")
        assertEquals(2, writes(link))
        link.ack()
        link.reply("101 ok mine")
        assertEquals(Result.success("mine"), outcome(second))
    }

    @Test
    fun sendFromACancelledCoroutineWritesNothing() = runTest {
        val (session, link) = readySession()
        val task = backgroundScope.launch(start = CoroutineStart.UNDISPATCHED) {
            coroutineContext.cancel()
            session.send("tap 1 1")
        }
        runCurrent()
        assertTrue(task.isCancelled)
        assertEquals(0, writes(link))
    }

    @Test
    fun cancelDuringTheBusyBackoffWritesNoRetry() = runTest {
        val (session, link) = readySession()
        val task = start(session, "tap 1 1")
        link.ack()
        link.reply("100 err busy")
        advance(50.milliseconds)
        task.cancel()
        advance(2.seconds)
        assertEquals(1, link.writes.size)
    }

    @Test
    fun queuedSendCancelledAsTheLineFreesUpWritesNothing() = runTest {
        val (session, link) = readySession()
        val first = start(session, "tap 1 1")
        val second = start(session, "tap 2 2")
        link.ack()
        runCurrent()
        // The reply frees the line before the cancelled caller reaches the session.
        link.reply("100 ok")
        second.cancel()
        runCurrent()
        assertEquals(Result.success(""), outcome(first))
        assertEquals(1, link.writes.size)
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class DamagedStreamTest {
    @Test
    fun noIdErrorFailsTheCommandInFlight() = runTest {
        val (session, link) = readySession()
        val task = start(session, "ping")
        link.ack()
        link.reply("? err usage: <id> <verb> [args]")
        assertEquals(failure(BoardError.ProtocolError("usage: <id> <verb> [args]")), outcome(task))
    }

    @Test
    fun noIdErrorWhileIdleIsDropped() = runTest {
        val (session, link) = readySession()
        link.reply("? err busy")
        runCurrent()
        val task = start(session, "ping")
        link.ack()
        link.reply("100 ok")
        assertEquals(Result.success(""), outcome(task))
    }

    @Test
    fun failedWriteIsReportedAndTheNextLineFlushesThePartialLine() = runTest {
        val (session, link) = readySession(writeLength = 20)
        val first = start(session, threeChunkCommand)
        link.ack()
        assertEquals(2, writes(link))
        link.emit(LinkEvent.WriteFailed(15))
        assertEquals(failure(BoardError.NotRun(NotRunReason.WriteFailed(15))), outcome(first))

        val second = start(session, "ping")
        // 256 spaces, `\n` and "101 ping\n": 266 bytes, 14 chunks, each acknowledged.
        repeat(14) {
            link.ack()
            runCurrent()
        }
        val written = link.writes.drop(2).fold(ByteArray(0)) { all, chunk -> all + chunk }
        assertContentEquals((" ".repeat(256) + "\n101 ping\n").encodeToByteArray(), written)
        link.reply("? err line too long (max 255)")
        link.reply("101 ok")
        assertEquals(Result.success(""), outcome(second))
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class StatusUpdateTest {
    @Test
    fun statusFollowsTheBoardAndClearsWhenTheLinkGoesDown() = runTest {
        val (session, link) = readySession()
        val value = byteArrayOf(1, 1, 0, 2, 9, 0, 0, 0, 7, 0, 0, 0)
        link.emit(LinkEvent.Status(value))
        runCurrent()
        assertEquals(BoardStatus.parse(value), session.status.value)
        link.down()
        runCurrent()
        assertNull(session.status.value)
        assertEquals(LinkState.Connecting, session.state.value)
    }
}
