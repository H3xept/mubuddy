package com.leonardocascianelli.hidphone.framekit

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.selects.select
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import java.io.IOException
import java.net.Socket
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.coroutines.cancellation.CancellationException
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource

/** One client connection as a byte pipe. [SocketTransport] wraps a `Socket`; tests use an in-memory pipe. */
internal interface ByteTransport {
    /** The next bytes from the client, or `null` once the client has closed its side. */
    suspend fun receive(): ByteArray?

    /**
     * Writes [parts] in order and returns once the last one has been handed to the network stack.
     * The MJPEG loop relies on this to hold at most the frame being written.
     */
    suspend fun send(parts: List<ByteArray>)

    /** Closes the connection after pending writes. */
    fun close()
}

/** Serves one connection: read one request, reply, close. `/stream` keeps the connection until the client leaves. */
internal class ConnectionHandler(
    val service: FrameService,
    /** A client that has not sent a complete request by then is disconnected. */
    val requestTimeout: Duration = 10.seconds,
    /** The clock of the MJPEG rate limit. */
    private val timeSource: TimeSource.WithComparableMarks = TimeSource.Monotonic,
) {
    private sealed interface ReadOutcome {
        class Request(val request: HttpRequest) : ReadOutcome
        class Failure(val status: Int) : ReadOutcome
        data object Closed : ReadOutcome
    }

    suspend fun serve(transport: ByteTransport) {
        try {
            when (val outcome = readRequest(transport)) {
                is ReadOutcome.Request -> when (val reply = service.respond(outcome.request)) {
                    is Reply.Response -> sendIgnoringFailure(transport, reply.response.wireParts)
                    is Reply.Frame -> if (sendIgnoringFailure(transport, reply.response.wireParts)) {
                        service.store.noteFrameSent()
                    }
                    is Reply.Stream -> stream(reply.fps, transport)
                }
                is ReadOutcome.Failure -> sendIgnoringFailure(
                    transport,
                    HttpResponse.error(outcome.status, HttpResponse.reason(outcome.status).lowercase()).wireParts,
                )
                ReadOutcome.Closed -> {}
            }
        } finally {
            transport.close()
        }
    }

    private suspend fun readRequest(transport: ByteTransport): ReadOutcome =
        withTimeoutOrNull(requestTimeout) { readUntilComplete(transport) } ?: ReadOutcome.Closed

    private suspend fun readUntilComplete(transport: ByteTransport): ReadOutcome {
        val parser = HttpRequestParser()
        while (true) {
            val bytes = try {
                transport.receive()
            } catch (_: IOException) {
                null
            } ?: return ReadOutcome.Closed
            when (val outcome = parser.feed(bytes)) {
                HttpRequestParser.Outcome.NeedMore -> {}
                is HttpRequestParser.Outcome.Request -> return ReadOutcome.Request(outcome.request)
                is HttpRequestParser.Outcome.Failure -> return ReadOutcome.Failure(outcome.status)
            }
        }
    }

    /** Sends the multipart head, then pumps frames until the client closes, a write fails, or the coroutine is cancelled. */
    private suspend fun stream(fps: Int, transport: ByteTransport) {
        val store = service.store
        if (!sendIgnoringFailure(transport, listOf(HttpResponse.streamHead))) return
        store.clientBegan()
        try {
            coroutineScope {
                val pump = launch { pumpFrames(store, fps, transport) }
                val drain = launch {
                    // The client sends nothing more; a null or an error here means it went away.
                    try {
                        while (transport.receive() != null) continue
                    } catch (_: IOException) {
                    }
                }
                select {
                    pump.onJoin {}
                    drain.onJoin {}
                }
                coroutineContext.cancelChildren()
            }
        } finally {
            store.clientEnded()
        }
    }

    /**
     * Waits for a frame newer than the last one sent, waits out the fps interval, then sends whatever is latest at
     * that moment. A client that reads slowly makes `send` return late, so it skips every frame published in between
     * instead of queueing them.
     */
    private suspend fun pumpFrames(store: FrameStore, fps: Int, transport: ByteTransport) {
        val interval = 1.seconds / fps
        var lastSent = 0L
        var notBefore = timeSource.markNow()
        while (true) {
            store.waitForFrame(after = lastSent)
            val wait = notBefore - timeSource.markNow()
            if (wait.isPositive()) delay(wait)
            val frame = try {
                store.latestJpeg() ?: return
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                // Skip a frame that fails to encode and wait for the next one.
                lastSent = store.seq
                continue
            }
            notBefore = timeSource.markNow() + interval
            val partHead = "--frame\r\nContent-Type: image/jpeg\r\nContent-Length: ${frame.jpeg.size}\r\n" +
                "X-Frame-Seq: ${frame.seq}\r\n\r\n"
            if (!sendIgnoringFailure(transport, listOf(partHead.encodeToByteArray(), frame.jpeg, CRLF))) return
            store.noteFrameSent()
            lastSent = frame.seq
        }
    }

    /** False when the client is gone. */
    private suspend fun sendIgnoringFailure(transport: ByteTransport, parts: List<ByteArray>): Boolean = try {
        transport.send(parts)
        true
    } catch (_: IOException) {
        false
    }

    private companion object {
        val CRLF = "\r\n".encodeToByteArray()
    }
}

/** [ByteTransport] over a `Socket`. Cancelling a pending receive or send closes the socket, which ends the blocking call. */
internal class SocketTransport(private val socket: Socket) : ByteTransport {
    private val input = socket.getInputStream()
    private val output = socket.getOutputStream()
    private val buffer = ByteArray(MAX_RECEIVE)

    override suspend fun receive(): ByteArray? = blockingIo(socket::close) {
        val count = input.read(buffer)
        if (count < 0) null else buffer.copyOf(count)
    }

    override suspend fun send(parts: List<ByteArray>) = blockingIo(socket::close) {
        for (part in parts) output.write(part)
    }

    /** Sends FIN after the written bytes, then releases the socket. */
    override fun close() {
        try {
            socket.shutdownOutput()
        } catch (_: IOException) {
        }
        try {
            socket.close()
        } catch (_: IOException) {
        }
    }

    private companion object {
        const val MAX_RECEIVE = 16 * 1024
    }
}

/**
 * The threads of every blocking socket call in framekit, server and client. A call can wait on the peer for as long
 * as the connection lives (an open `/stream`, a long poll, a stalled reader), so it gets its own thread instead of
 * one of the bounded `Dispatchers.IO` threads: idle streams can then never starve `/status` or a frame write. An idle
 * thread ends after 60 s.
 */
private val socketExecutor: ExecutorService = Executors.newCachedThreadPool { task ->
    Thread(task, "framekit-socket").apply { isDaemon = true }
}

/**
 * Runs the blocking [block] on a socket thread. Cancellation calls [cancel], which must make the blocking call
 * return, for example by closing its socket: a blocked `java.net` read ignores a thread interrupt.
 */
internal suspend fun <T> blockingIo(cancel: () -> Unit, block: () -> T): T =
    suspendCancellableCoroutine { continuation ->
        continuation.invokeOnCancellation {
            try {
                cancel()
            } catch (_: Exception) {
            }
        }
        socketExecutor.execute { continuation.resumeWith(runCatching(block)) }
    }
