package com.leonardocascianelli.hidphone.boardkit

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

@OptIn(ExperimentalCoroutinesApi::class)
class OrderTest {
    @Test
    fun replyBeforeTheAcknowledgementResolves() = runTest {
        val (session, link) = readySession()
        val task = start(session, "ping")
        assertEquals(1, writes(link))
        link.reply("100 ok")
        link.ack()
        assertEquals(Result.success(""), outcome(task))
    }

    @Test
    fun secondLineWaitsForTheFirstReply() = runTest {
        val (session, link) = readySession()
        val first = start(session, "ping")
        val second = start(session, "info")
        link.ack()
        assertEquals(1, writes(link))
        link.reply("100 ok")
        assertEquals(2, writes(link))
        assertEquals(listOf("100 ping", "101 info"), link.lines)
        link.ack()
        link.reply("101 ok fw=0.3.0")
        assertEquals(Result.success(""), outcome(first))
        assertEquals(Result.success("fw=0.3.0"), outcome(second))
    }

    @Test
    fun idsWrapToZero() = runTest {
        val (session, link) = readySession(firstId = BoardSession.MAX_ID)
        val first = start(session, "ping")
        link.ack()
        link.reply("2147483647 ok")
        assertEquals(Result.success(""), outcome(first))
        val second = start(session, "ping")
        assertEquals(2, writes(link))
        assertEquals(0, link.lastId)
        link.ack()
        link.reply("0 ok")
        assertEquals(Result.success(""), outcome(second))
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class MatchingTest {
    @Test
    fun unknownIdIgnored() = runTest {
        val (session, link) = readySession()
        val task = start(session, "info")
        link.ack()
        link.reply("99 ok stale")
        link.reply("100 ok fresh")
        assertEquals(Result.success("fresh"), outcome(task))
    }

    @Test
    fun lateReplyDoesNotResolveTheNextCommand() = runTest {
        val (session, link) = readySession()
        val first = start(session, "ping")
        link.ack()
        advance(5.seconds)
        assertEquals(failure(BoardError.OutcomeUnknown(UnknownReason.NoReply)), outcome(first))

        val second = start(session, "info")
        assertEquals(2, writes(link))
        link.ack()
        link.reply("100 ok late")
        link.reply("101 ok mine")
        assertEquals(Result.success("mine"), outcome(second))
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class BusyTest {
    @Test
    fun retriesWithFreshIdsThenFails() = runTest {
        val (session, link) = readySession()
        val task = start(session, "tap 1 1")
        for ((attempt, delay) in listOf(100, 200, 400, 800).withIndex()) {
            link.ack()
            link.reply("${100 + attempt} err busy")
            advance((delay - 1).milliseconds)
            assertEquals(attempt + 1, writes(link), "no write before $delay ms")
            advance(1.milliseconds)
            assertEquals(attempt + 2, writes(link))
            assertEquals(101 + attempt, link.lastId)
        }
        link.ack()
        link.reply("104 err busy")
        assertEquals(failure(BoardError.NotRun(NotRunReason.Busy)), outcome(task))
        assertEquals(5, link.lines.size)
    }

    @Test
    fun busyThenOk() = runTest {
        val (session, link) = readySession()
        val task = start(session, "tap 1 1")
        link.ack()
        link.reply("100 err busy")
        advance(100.milliseconds)
        assertEquals(2, writes(link))
        link.ack()
        link.reply("101 ok")
        assertEquals(Result.success(""), outcome(task))
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class ChunkingTest {
    @Test
    fun lineGoesOutInChunksEachAfterTheLastAcknowledgement() = runTest {
        val (session, link) = readySession(writeLength = 20)
        // "100 " and this command make a 210-byte line.
        val command = "type " + "x".repeat(201)
        val task = start(session, command)
        for (count in 1..11) {
            assertEquals(count, writes(link), "chunk ${count + 1} waits for an acknowledgement")
            link.ack()
        }
        assertEquals(List(10) { 20 } + 11, link.writes.map { it.size })
        assertContentEquals("100 $command\n".encodeToByteArray(), link.bytes)
        link.reply("100 ok")
        assertEquals(Result.success(""), outcome(task))
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class ValidationTest {
    @Test
    fun invalidCommandWritesNothing() = runTest {
        val (session, link) = readySession()
        for (command in listOf("tap 1 1\n", "tap\r1 1", "", "   ", "x".repeat(BoardSession.MAX_COMMAND_BYTES + 1))) {
            assertFailsWith<BoardError.InvalidCommand> { session.send(command) }
        }
        assertEquals(0, writes(link))
    }

    @Test
    fun longestCommandFitsTheLargestId() = runTest {
        val (session, link) = readySession(writeLength = 512, firstId = BoardSession.MAX_ID)
        start(session, "type " + "x".repeat(BoardSession.MAX_COMMAND_BYTES - 5))
        assertEquals(1, writes(link))
        assertEquals(256, link.bytes.size)
    }

    @Test
    fun notConnectedWritesNothing() = runTest {
        val link = FakeTransport()
        val session = BoardSession(link, backgroundScope)
        assertFailsWith<BoardError.NotConnected> { session.send("ping") }
        assertEquals(0, writes(link))
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class DeadlineTest {
    /** The command and its budget plus the 2 s margin. */
    private val cases: List<Pair<String, Duration>> = listOf(
        "longpress 1 1 1500" to 4500.milliseconds,
        "drag 1 1 2 2 700" to 3700.milliseconds,
        "drag 1 1 2 2" to 5.seconds,
        "drag 1 1 2 2 0" to 5.seconds,
        "type hello" to 3200.milliseconds,
        "tap 1 1" to 5.seconds,
    )

    @Test
    fun replyJustBeforeTheDeadlineResolves() {
        for ((command, deadline) in cases) runTest {
            val (session, link) = readySession()
            val task = start(session, command)
            link.ack()
            advance(deadline - 1.milliseconds)
            link.reply("100 ok")
            assertEquals(Result.success(""), outcome(task), command)
        }
    }

    @Test
    fun noReplyAtTheDeadlineFails() {
        for ((command, deadline) in cases) runTest {
            val (session, link) = readySession()
            val task = start(session, command)
            link.ack()
            advance(deadline)
            assertEquals(failure(BoardError.OutcomeUnknown(UnknownReason.NoReply)), outcome(task), command)
        }
    }
}
