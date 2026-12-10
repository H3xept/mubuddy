package com.leonardocascianelli.hidphone.boardkit

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlin.test.assertTrue
import kotlin.time.Duration

/** A transport the test drives: it records every write and injects link events. */
class FakeTransport : BoardTransport {
    private val input = Channel<LinkEvent>(Channel.UNLIMITED)
    override val events: Flow<LinkEvent> = input.receiveAsFlow()
    val writes = mutableListOf<ByteArray>()

    @Synchronized
    override fun write(chunk: ByteArray) {
        writes += chunk
    }

    /** Every byte written so far. */
    val bytes: ByteArray get() = synchronized(this) { writes.fold(ByteArray(0)) { all, chunk -> all + chunk } }

    /** The complete lines written so far, without the session's blank flush lines. */
    val lines: List<String>
        get() = bytes.decodeToString().split("\n").dropLast(1).filter { it.isNotBlank() }

    /** The id of the last complete line. */
    val lastId: Int get() = lines.lastOrNull()?.substringBefore(' ')?.toIntOrNull() ?: -1

    fun emit(event: LinkEvent) {
        input.trySend(event)
    }

    fun ready(writeLength: Int = 62) = emit(LinkEvent.State(LinkState.Ready(writeLength)))
    fun down() = emit(LinkEvent.State(LinkState.Connecting))
    fun ack() = emit(LinkEvent.WriteAcknowledged)
    fun reply(line: String) = emit(LinkEvent.Reply("$line\n".encodeToByteArray()))
}

/**
 * A session over a fake transport whose link is ready. The first id is 100. It runs in [TestScope.backgroundScope],
 * so every deadline and retry runs on the test's virtual time.
 */
@OptIn(ExperimentalCoroutinesApi::class)
fun TestScope.readySession(writeLength: Int = 62, firstId: Int = 100): Pair<BoardSession, FakeTransport> {
    val link = FakeTransport()
    val session = BoardSession(link, backgroundScope, firstId)
    link.ready(writeLength)
    runCurrent()
    assertTrue(session.state.value.isReady)
    return session to link
}

/** Sends [command] in the background; a [BoardError] becomes the failure, any other error fails the test. */
@OptIn(ExperimentalCoroutinesApi::class)
fun TestScope.start(session: BoardSession, command: String): Deferred<Result<String>> = backgroundScope.async {
    try {
        Result.success(session.send(command))
    } catch (e: BoardError) {
        Result.failure(e)
    }
}.also { runCurrent() }

/** The task's result, which must be there without any more time passing. */
@OptIn(ExperimentalCoroutinesApi::class)
fun TestScope.outcome(task: Deferred<Result<String>>): Result<String> {
    runCurrent()
    assertTrue(task.isCompleted, "the command has not finished")
    @OptIn(ExperimentalCoroutinesApi::class)
    return task.getCompleted()
}

fun failure(error: BoardError): Result<String> = Result.failure(error)

/** Lets the session act on what it has, then moves virtual time on by [duration]. */
@OptIn(ExperimentalCoroutinesApi::class)
fun TestScope.advance(duration: Duration) {
    runCurrent()
    advanceTimeBy(duration)
    runCurrent()
}

/** The writes' count after the session acted on what it has. */
@OptIn(ExperimentalCoroutinesApi::class)
fun TestScope.writes(link: FakeTransport): Int {
    runCurrent()
    return link.writes.size
}

/** True when the task ended with a cancellation. */
@OptIn(ExperimentalCoroutinesApi::class)
fun Deferred<*>.wasCancelled(): Boolean = isCancelled && getCompletionExceptionOrNull() is CancellationException
