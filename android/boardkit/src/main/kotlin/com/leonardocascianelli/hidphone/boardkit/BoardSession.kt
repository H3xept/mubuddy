package com.leonardocascianelli.hidphone.boardkit

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.coroutines.ContinuationInterceptor
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Job as CoroutineJob

/** The state of the link to the board. */
sealed interface LinkState {
    /** No board found: no bonded board offers the command service. */
    data object Searching : LinkState

    /** A connect is pending, or the link discovers the service and subscribes. */
    data object Connecting : LinkState

    /** Both subscriptions are confirmed. The session writes chunks of [writeLength] bytes. */
    data class Ready(val writeLength: Int) : LinkState
    data object PoweredOff : LinkState
    data object Unauthorized : LinkState
    data object Unsupported : LinkState
    data object Resetting : LinkState

    /** The host shows: forget the board on the phone and pair again. */
    data class Unavailable(val reason: UnavailableReason) : LinkState

    val isReady: Boolean get() = this is Ready
}

sealed interface UnavailableReason {
    /** The command service or a characteristic is missing after a second discovery. */
    data object GattOutOfDate : UnavailableReason

    /** The board refused a subscription with this ATT code (null: a Bluetooth error without one). */
    data class SubscribeRefused(val attCode: Int?) : UnavailableReason
}

/** Everything a transport reports, in the order it happened. */
sealed interface LinkEvent {
    /** A state other than [LinkState.Ready] fails every pending write. */
    data class State(val state: LinkState) : LinkEvent
    data object WriteAcknowledged : LinkEvent

    /** The board refused a write with this ATT error code, or the Bluetooth stack failed it (null). */
    data class WriteFailed(val attCode: Int?) : LinkEvent

    /** A `reply` notification: part of a line, or several lines. */
    class Reply(val bytes: ByteArray) : LinkEvent

    /** A `status` notification. */
    class Status(val bytes: ByteArray) : LinkEvent
}

/** The link under a [BoardSession]: `BleBoardLink` on a phone, [TcpBoardTransport] on an emulator, a fake in tests. */
interface BoardTransport {
    /** Every event, in order. The session collects it once. */
    val events: Flow<LinkEvent>

    /** Writes one chunk to `cmd` with response. The result arrives as an event. Safe to call from any thread. */
    fun write(chunk: ByteArray)
}

/**
 * Sends command lines to the board, one at a time, and returns each reply. docs/protocol.md section 1, "Client
 * rules", is the specification.
 *
 * Every field belongs to one coroutine at a time: the session runs on a view of [scope]'s dispatcher with a
 * parallelism of 1, which takes the place of the Swift actor.
 *
 * @param firstId the first command id; random by default.
 * @param sleep the time source of every deadline and retry.
 */
class BoardSession(
    private val transport: BoardTransport,
    private val scope: CoroutineScope,
    firstId: Int = (0..MAX_ID).random(),
    private val sleep: suspend (Duration) -> Unit = { delay(it) },
) {
    private val confined =
        (scope.coroutineContext[ContinuationInterceptor] as? CoroutineDispatcher ?: Dispatchers.Default)
            .limitedParallelism(1)
    private val states = MutableStateFlow<LinkState>(LinkState.Searching)
    private val statuses = MutableStateFlow<BoardStatus?>(null)

    private var link: LinkState = LinkState.Searching
    private val splitter = LineSplitter()
    private var nextId = firstId

    /** The board may hold a partial line from this session. */
    private var dirty = false

    private val queue = ArrayDeque<Request>()
    private var current: Request? = null
    private var draining = false
    private val signals = Channel<Signal>(Channel.UNLIMITED)
    private var timer: CoroutineJob? = null
    private var timerToken = 0

    /** The link state; it starts at [LinkState.Searching]. */
    val state: StateFlow<LinkState> = states.asStateFlow()

    /** The board's status value; null while the link is not ready. */
    val status: StateFlow<BoardStatus?> = statuses.asStateFlow()

    init {
        scope.launch(confined) { transport.events.collect { handle(it) } }
    }

    /**
     * Sends one command line, without id and `\n`, and returns the reply detail on `ok`. Throws [BoardError]; a
     * cancelled caller gets its [CancellationException], and a caller that is cancelled already writes nothing.
     */
    suspend fun send(command: String): String {
        val bytes = command.encodeToByteArray()
        if (bytes.any { it == LF || it == CR } || bytes.size > MAX_COMMAND_BYTES || bytes.all { it == SPACE }) {
            throw BoardError.InvalidCommand
        }
        return submit(Request(command, runBudget(command)), first = false).getOrThrow()
    }

    /**
     * Fails every queued command and the one in flight with [BoardError.Cancelled]. With the link ready, writes
     * `reset` after the current line's chunks, and returns at its reply or deadline.
     */
    suspend fun abort() {
        val reset = withContext(confined) {
            queue.forEach { it.finish(Result.failure(BoardError.Cancelled)) }
            queue.clear()
            var budget = runBudget("reset")
            current?.let {
                it.finish(Result.failure(BoardError.Cancelled))
                it.interrupted = true
                post(Signal.Interrupt)
                // The board runs reset after the current command.
                budget += it.budget
            }
            Request("reset", budget)
        }
        submit(reset, first = true)
    }

    // Queue

    private class Request(val command: String, val budget: Duration) {
        val result = CompletableDeferred<Result<String>>()
        var interrupted = false

        /** The caller's job. Its cancellation shows at once on any thread, before the caller reaches the session. */
        var caller: CoroutineJob? = null

        /** Somebody waits for the result. */
        val waiting: Boolean get() = !result.isCompleted && caller?.isActive != false

        fun finish(outcome: Result<String>) {
            result.complete(outcome)
        }
    }

    /** Queues [request] while the link is ready, and waits for its result. */
    private suspend fun submit(request: Request, first: Boolean): Result<String> = try {
        request.caller = currentCoroutineContext()[CoroutineJob]
        withContext(confined) {
            // A caller that is cancelled already writes nothing.
            ensureActive()
            if (!link.isReady) return@withContext request.finish(Result.failure(BoardError.NotConnected))
            if (first) queue.addFirst(request) else queue.addLast(request)
            if (!draining) {
                draining = true
                scope.launch(confined) { drain() }
            }
        }
        request.result.await()
    } catch (e: CancellationException) {
        withContext(NonCancellable + confined) { cancel(request) }
        throw e
    }

    /** The caller is gone at once; a request in flight runs on, so that its late reply is dropped. */
    private fun cancel(request: Request) {
        if (queue.remove(request) || current === request) request.finish(Result.failure(BoardError.Cancelled))
    }

    private suspend fun drain() {
        while (queue.isNotEmpty()) {
            val request = queue.removeFirst()
            current = request
            request.finish(execute(request))
            current = null
        }
        draining = false
    }

    private suspend fun execute(request: Request): Result<String> {
        for ((index, delay) in (listOf(Duration.ZERO) + BUSY_RETRIES).withIndex()) {
            if (index > 0 && wait(delay, untilReady = false) == Wake.Interrupted) {
                return Result.failure(BoardError.Cancelled)
            }
            // No line for a caller that is gone (AGENTS.md rule 18): its cancellation can reach the session after
            // the queue took the request, or during the busy backoff.
            if (!request.waiting) return Result.failure(BoardError.Cancelled)
            if (!link.isReady) {
                return Result.failure(if (index == 0) BoardError.NotConnected else BoardError.NotRun(NotRunReason.LinkLost))
            }
            val (id, end) = attempt(request.command, request.budget)
            val error: BoardError = when (end) {
                is End.Reply -> {
                    val result = parseReply(end.text)
                    // A busy command did not run: retry it, unless nobody waits for it.
                    if (result.exceptionOrNull() != BUSY || !request.waiting || request.interrupted) return result
                    continue
                }
                is End.Damaged -> BoardError.ProtocolError(end.reason)
                End.NoReply -> BoardError.OutcomeUnknown(UnknownReason.NoReply)
                End.CutOff -> BoardError.NotRun(NotRunReason.LinkLost)
                is End.WriteFailed -> BoardError.NotRun(NotRunReason.WriteFailed(end.attCode))
                End.Interrupted -> BoardError.Cancelled
                is End.Down -> return recover(request, id, end.acked)
            }
            return Result.failure(error)
        }
        return Result.failure(BoardError.NotRun(NotRunReason.Busy))
    }

    /** The link went down after the last chunk was written: ask the board once with `result`, if the caller still
     * waits. */
    private suspend fun recover(request: Request, id: Int, acked: Boolean): Result<String> {
        val unknown = Result.failure<String>(BoardError.OutcomeUnknown(UnknownReason.Disconnected))
        when (wait(RECONNECT_WAIT, untilReady = true)) {
            Wake.Interrupted -> return Result.failure(BoardError.Cancelled)
            Wake.Timeout -> return unknown
            Wake.Ready -> {}
        }
        if (!request.waiting) return Result.failure(BoardError.Cancelled)
        val end = attempt("result $id", request.budget).second
        return when {
            end is End.Reply && end.text.startsWith("ok ") -> parseReply(end.text.substring(3))
            // Without the acknowledgement the line may never have reached the board.
            end is End.Reply && end.text == "err unknown id" ->
                if (acked) unknown else Result.failure(BoardError.NotRun(NotRunReason.LinkLost))
            end == End.Interrupted -> Result.failure(BoardError.Cancelled)
            else -> unknown
        }
    }

    // One line

    private sealed interface End {
        data class Reply(val text: String) : End
        data class Damaged(val reason: String) : End
        data object NoReply : End

        /** The link went down before the last chunk was written. */
        data object CutOff : End
        data class WriteFailed(val attCode: Int?) : End

        /** The link went down after the last chunk was written. */
        data class Down(val acked: Boolean) : End
        data object Interrupted : End
    }

    /** Writes one line with a fresh id and waits for its reply, deadline, or the link going down. */
    private suspend fun attempt(command: String, budget: Duration): Pair<Int, End> {
        val id = nextId
        nextId = if (id == MAX_ID) 0 else id + 1
        val length = (link as? LinkState.Ready)?.writeLength ?: return id to End.CutOff
        clearSignals()
        try {
            val bytes = (if (dirty) FLUSH else ByteArray(0)) + "$id $command\n".encodeToByteArray()
            val chunks = (bytes.indices step length).map { bytes.copyOfRange(it, minOf(it + length, bytes.size)) }
            var written = 1
            var acked = 0
            // A reply can arrive before the last acknowledgement.
            var answer: End? = null
            transport.write(chunks[0])
            while (true) {
                when (val signal = signals.receive()) {
                    Signal.Acked -> {
                        acked += 1
                        if (written < chunks.size) {
                            transport.write(chunks[written])
                            written += 1
                        } else {
                            dirty = false
                            answer?.let { return id to it }
                            if (current?.interrupted == true) return id to End.Interrupted
                            arm(budget + REPLY_MARGIN)
                        }
                    }
                    is Signal.WriteFailed -> {
                        dirty = true
                        return id to (answer ?: End.WriteFailed(signal.attCode))
                    }
                    is Signal.Reply -> if (signal.id == id) {
                        val reply = End.Reply(signal.text)
                        if (acked == chunks.size) return id to reply
                        answer = reply
                    }
                    is Signal.Damaged -> {
                        val damaged = End.Damaged(signal.reason)
                        if (acked == chunks.size) return id to damaged
                        answer = answer ?: damaged
                    }
                    is Signal.Link -> if (!signal.state.isReady) {
                        answer?.let { return id to it }
                        dirty = dirty || acked < chunks.size
                        return id to if (written < chunks.size) End.CutOff else End.Down(acked = acked == chunks.size)
                    }
                    Signal.Interrupt -> if (acked == chunks.size) return id to End.Interrupted
                    is Signal.Timeout -> if (signal.token == timerToken) return id to End.NoReply
                }
            }
        } finally {
            disarm()
        }
    }

    // Events and timers

    private sealed interface Signal {
        data object Acked : Signal
        data class WriteFailed(val attCode: Int?) : Signal
        data class Reply(val id: Int, val text: String) : Signal
        data class Damaged(val reason: String) : Signal
        data class Link(val state: LinkState) : Signal
        data class Timeout(val token: Int) : Signal
        data object Interrupt : Signal
    }

    private enum class Wake { Ready, Timeout, Interrupted }

    private fun handle(event: LinkEvent) {
        when (event) {
            is LinkEvent.State -> {
                link = event.state
                if (!event.state.isReady) {
                    splitter.reset()
                    statuses.value = null
                }
                states.value = event.state
                post(Signal.Link(event.state))
            }
            LinkEvent.WriteAcknowledged -> post(Signal.Acked)
            is LinkEvent.WriteFailed -> post(Signal.WriteFailed(event.attCode))
            is LinkEvent.Reply -> for (line in splitter.feed(event.bytes)) {
                when (val reply = ReplyLine.parse(line)) {
                    is ReplyLine.Reply -> post(Signal.Reply(reply.id, reply.text))
                    is ReplyLine.NoId -> if (!reply.reason.startsWith("line too long")) post(Signal.Damaged(reply.reason))
                    ReplyLine.Other -> {}
                }
            }
            is LinkEvent.Status -> BoardStatus.parse(event.bytes)?.let { statuses.value = it }
        }
    }

    /** Signals reach only a running request. */
    private fun post(signal: Signal) {
        if (current != null) signals.trySend(signal)
    }

    private fun clearSignals() {
        while (signals.tryReceive().isSuccess) continue
    }

    /** Waits for [limit], or with [untilReady] until the link is ready. */
    private suspend fun wait(limit: Duration, untilReady: Boolean): Wake {
        if (current?.interrupted == true) return Wake.Interrupted
        if (untilReady && link.isReady) return Wake.Ready
        clearSignals()
        arm(limit)
        try {
            while (true) {
                when (val signal = signals.receive()) {
                    is Signal.Timeout -> if (signal.token == timerToken) return Wake.Timeout
                    Signal.Interrupt -> return Wake.Interrupted
                    is Signal.Link -> if (untilReady && signal.state.isReady) return Wake.Ready
                    else -> {}
                }
            }
        } finally {
            disarm()
        }
    }

    private fun arm(duration: Duration) {
        disarm()
        val token = timerToken
        timer = scope.launch(confined) {
            sleep(duration)
            post(Signal.Timeout(token))
        }
    }

    private fun disarm() {
        timerToken += 1
        timer?.cancel()
        timer = null
    }

    companion object {
        /** The longest command: a line holds 255 bytes, and an id with its space takes up to 11. */
        const val MAX_COMMAND_BYTES = 244

        /** The largest command id. */
        const val MAX_ID = 2147483647

        internal val BUSY_RETRIES = listOf(100.milliseconds, 200.milliseconds, 400.milliseconds, 800.milliseconds)
        internal val REPLY_MARGIN = 2.seconds
        internal val RECONNECT_WAIT = 8.seconds

        /** Overflows the board's line buffer, so that the board drops a partial line that a failed write left. The
         * board answers `? err line too long (max 255)`, which the session ignores. */
        private val FLUSH = ByteArray(256) { SPACE } + LF

        private val BUSY = BoardError.Board(BoardReason.Busy, null)
        private const val LF = '\n'.code.toByte()
        private const val CR = '\r'.code.toByte()
        private const val SPACE = ' '.code.toByte()
    }
}
