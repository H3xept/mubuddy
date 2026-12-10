@file:OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)

package com.leonardocascianelli.hidphone.framekit

import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import java.io.ByteArrayOutputStream
import java.util.concurrent.atomic.AtomicInteger
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

/**
 * An in-memory connection. The test feeds client bytes, reads what the server wrote, and can stall writes to play a
 * client that reads slowly.
 */
internal class MemoryTransport(request: String) : ByteTransport {
    private val incoming = Channel<ByteArray>(Channel.UNLIMITED).apply { trySend(request.encodeToByteArray()) }
    private val written = ByteArrayOutputStream()
    private val stalled = MutableStateFlow(false)

    @Volatile var isClosed = false
        private set

    @Volatile var isWriteStalled = false
        private set

    val output: ByteArray get() = synchronized(written) { written.toByteArray() }
    val text: String get() = output.decodeToString()

    /** The client closes its side. */
    fun closeInput() {
        incoming.close()
    }

    /** While stalled, a write waits until `stallWrites(false)`, like a socket whose buffer is full. */
    fun stallWrites(stall: Boolean) {
        stalled.value = stall
    }

    override suspend fun receive(): ByteArray? = incoming.receiveCatching().getOrNull()

    override suspend fun send(parts: List<ByteArray>) {
        if (stalled.value) {
            isWriteStalled = true
            try {
                stalled.first { !it }
            } finally {
                isWriteStalled = false
            }
        }
        synchronized(written) { parts.forEach(written::write) }
    }

    override fun close() {
        isClosed = true
    }
}

/** One multipart part as the client sees it. */
class Part(val headers: Map<String, String>, val body: ByteArray)

/** Splits MJPEG output into parts. Checks each part's framing and returns null if it is broken. */
fun mjpegParts(output: ByteArray): List<Part>? {
    val text = output.toString(Charsets.ISO_8859_1)
    val headEnd = text.indexOf("\r\n\r\n")
    if (headEnd < 0) return emptyList()
    return text.substring(headEnd + 4).split("--frame\r\n").drop(1).map { chunk ->
        val end = chunk.indexOf("\r\n\r\n")
        if (end < 0) return null
        val headers = chunk.substring(0, end).split("\r\n").associate { line ->
            val kv = line.split(":", limit = 2)
            if (kv.size != 2) return null
            kv[0] to kv[1].trim()
        }
        val rest = chunk.substring(end + 4)
        if (!rest.endsWith("\r\n")) return null
        Part(headers, rest.dropLast(2).toByteArray(Charsets.ISO_8859_1))
    }
}

fun partSeqs(output: ByteArray): List<Int> = mjpegParts(output).orEmpty().mapNotNull { it.headers["X-Frame-Seq"]?.toIntOrNull() }

class ConnectionTest {
    private fun TestScope.serve(store: FrameStore, transport: MemoryTransport, timeout: Duration = 10.seconds) =
        launch { ConnectionHandler(makeService(store), requestTimeout = timeout).serve(transport) }

    @Test
    fun aPlainRequestGetsOneResponseAndAClose() = runTest {
        val store = FrameStore()
        publish(store, 1)
        val transport = MemoryTransport("GET /frame.jpg HTTP/1.1\r\nAuthorization: Bearer $TEST_TOKEN\r\n\r\n")
        serve(store, transport).join()
        assertTrue(transport.text.startsWith("HTTP/1.1 200 OK\r\n"))
        assertTrue(transport.text.endsWith("\r\n\r\njpeg-1"))
        assertTrue(transport.isClosed)
        assertEquals(0.5, store.status().fpsOut)
    }

    @Test
    fun anOversizedHeadGets431() = runTest {
        val transport = MemoryTransport("GET / HTTP/1.1\r\n" + "X-A: b\r\n".repeat(1100))
        serve(FrameStore(), transport).join()
        assertTrue(transport.text.startsWith("HTTP/1.1 431 Request Header Fields Too Large\r\n"))
        assertTrue(transport.isClosed)
    }

    @Test
    fun anIdleClientIsDisconnected() = runTest {
        val transport = MemoryTransport("GET /sta")
        serve(FrameStore(), transport, timeout = 50.milliseconds).join()
        assertEquals(50, testScheduler.currentTime)
        assertTrue(transport.output.isEmpty())
        assertTrue(transport.isClosed)
    }
}

class MjpegTest {
    private fun TestScope.startStream(store: FrameStore, fps: Int = 30): Pair<MemoryTransport, Job> {
        val transport = MemoryTransport("GET /stream?fps=$fps&t=$TEST_TOKEN HTTP/1.1\r\n\r\n")
        val handler = ConnectionHandler(makeService(store), timeSource = testScheduler.timeSource)
        return transport to launch { handler.serve(transport) }
    }

    @Test
    fun sendsOnePartPerNewFrame() = runTest {
        val store = FrameStore()
        publish(store, 1)
        val (transport, job) = startStream(store)
        assertTrue(eventually { partSeqs(transport.output) == listOf(1) })
        assertEquals(1, store.status().clients)
        publish(store, 2)
        assertTrue(eventually { partSeqs(transport.output) == listOf(1, 2) })

        assertTrue(transport.text.startsWith("HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=frame\r\n"))
        val parts = mjpegParts(transport.output)!!
        parts.forEachIndexed { index, part ->
            assertEquals("image/jpeg", part.headers["Content-Type"])
            assertEquals("${part.body.size}", part.headers["Content-Length"])
            assertContentEquals(fakeJpeg(index + 1), part.body)
        }

        transport.closeInput()
        job.join()
        assertTrue(transport.isClosed)
        assertEquals(0, store.status().clients)
    }

    @Test
    fun aSlowClientSkipsToTheLatestFrame() = runTest {
        val store = FrameStore()
        val counters = List(5) { AtomicInteger() }
        publish(store, 1, counter = counters[0])
        val (transport, job) = startStream(store)
        assertTrue(eventually { partSeqs(transport.output) == listOf(1) })

        // Frame 2 goes out but the client stops reading, so its write stalls.
        transport.stallWrites(true)
        publish(store, 2, counter = counters[1])
        assertTrue(eventually { transport.isWriteStalled })
        for (n in 3..5) publish(store, n, counter = counters[n - 1])
        transport.stallWrites(false)

        assertTrue(eventually { partSeqs(transport.output) == listOf(1, 2, 5) })
        delay(100.milliseconds)
        assertEquals(listOf(1, 2, 5), partSeqs(transport.output))
        assertEquals(listOf(1, 1, 0, 0, 1), counters.map { it.get() })
        job.cancel()
        job.join()
    }

    @Test
    fun partsAreRateLimitedToFps() = runTest {
        val store = FrameStore()
        publish(store, 1)
        val (transport, job) = startStream(store, fps = 2)
        assertTrue(eventually { partSeqs(transport.output) == listOf(1) })
        val firstPart = testScheduler.currentTime
        publish(store, 2)
        delay(250.milliseconds)
        assertEquals(listOf(1), partSeqs(transport.output), "fps=2 allows the next part 500 ms after the first")
        assertTrue(eventually { partSeqs(transport.output) == listOf(1, 2) })
        assertTrue(testScheduler.currentTime - firstPart >= 450)
        job.cancel()
        job.join()
    }

    @Test
    fun cancellingTheConnectionEndsAWaitingStream() = runTest {
        val store = FrameStore()
        val (transport, job) = startStream(store)
        assertTrue(eventually { store.status().clients == 1 })
        job.cancel()
        job.join()
        assertEquals(0, store.status().clients)
        assertTrue(transport.isClosed)
    }
}
