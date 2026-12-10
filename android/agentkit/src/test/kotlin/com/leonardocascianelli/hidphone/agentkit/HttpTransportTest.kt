package com.leonardocascianelli.hidphone.agentkit

import java.io.BufferedInputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout

@OptIn(ExperimentalCoroutinesApi::class)
class HttpTransportTest {
    private val request = HttpRequest("https://api.example.com/v1/systemone", timeout = 60.seconds)
    private val noDelay = listOf(Duration.ZERO, Duration.ZERO)

    @Test
    fun retriesATransientStatus() = runTest {
        for (status in listOf(429, 502, 503, 529)) {
            val transport = FakeHttp(FakeHttp.Reply.Http(status, "busy"), FakeHttp.Reply.Http(200, "body"))
            assertEquals("body", transport.send(request, noDelay).decodeToString())
            assertEquals(2, transport.requests.size, "status $status")
        }
    }

    @Test
    fun retriesALostConnectionAndATimeout() = runTest {
        for (error in listOf(SocketException("Connection reset"), SocketTimeoutException("Read timed out"))) {
            val transport = FakeHttp(FakeHttp.Reply.Failure(error), FakeHttp.Reply.Http(200, "body"))
            transport.send(request, noDelay)
            assertEquals(2, transport.requests.size, "$error")
        }
    }

    /** At most two retries, after 1 s and 2 s. */
    @Test
    fun givesUpAfterTwoRetriesThatWaitOneAndTwoSeconds() = runTest {
        val transport = FakeHttp(503, "busy")
        val start = currentTime
        assertEquals(ModelClientError.Http(503, "busy"), assertFailsWith<ModelClientError> { transport.send(request) })
        assertEquals(3, transport.requests.size)
        assertEquals(3000, currentTime - start)
    }

    @Test
    fun doesNotRetryOtherFailures() = runTest {
        val failures = listOf(
            FakeHttp.Reply.Http(500, "broken"),
            FakeHttp.Reply.Http(401, "bad key"),
            FakeHttp.Reply.Failure(UnknownHostException("api.example.com")),
            FakeHttp.Reply.Failure(java.net.ConnectException("Connection refused")),
        )
        for (failure in failures) {
            val transport = FakeHttp(failure, FakeHttp.Reply.Http(200, "body"))
            assertFailsWith<ModelClientError> { transport.send(request, noDelay) }
            assertEquals(1, transport.requests.size, "$failure")
        }
    }

    @Test
    fun aNetworkFailureKeepsItsText() = runTest {
        val error = assertFailsWith<ModelClientError> {
            FakeHttp(java.net.ConnectException("Connection refused")).send(request, noDelay)
        }
        assertEquals(ModelClientError.Network("Connection refused"), error)
        assertEquals("Cannot reach the model server: Connection refused", error.message)
    }

    @Test
    fun doesNotRetryAfterCancellation() = runTest {
        val transport = FakeHttp(FakeHttp.Reply.Http(503, "busy"), FakeHttp.Reply.Http(200, "body"))
        val sending = async { transport.send(request, listOf(30.seconds, 30.seconds)) }
        runCurrent()
        assertEquals(1, transport.requests.size)
        sending.cancel()
        assertFailsWith<CancellationException> { sending.await() }
        assertEquals(1, transport.requests.size)
    }

    /** A socket timeout limits only the time between bytes; a request that never ends must still end. */
    @Test
    fun aRequestEndsAtItsTimeoutInTotal() = runTest {
        val transport = FakeHttp(FakeHttp.Reply.Stall)
        val start = currentTime
        val stalled = HttpRequest(request.url, timeout = 100.milliseconds)
        assertEquals(ModelClientError.Timeout(), assertFailsWith<ModelClientError> { transport.send(stalled, noDelay) })
        assertEquals(300, currentTime - start)
        assertEquals(3, transport.requests.size)
    }

    @Test
    fun mapsTheSocketTimeout() = runTest {
        val error = assertFailsWith<ModelClientError> { FakeHttp(SocketTimeoutException()).send(request, noDelay) }
        assertEquals(ModelClientError.Timeout(), error)
        assertEquals("The model server did not answer in time.", error.message)
    }

    @Test
    fun sendsAStalledRequestAgain() = runTest {
        val transport = FakeHttp(FakeHttp.Reply.Stall, FakeHttp.Reply.Http(200, "body"))
        val stalled = HttpRequest(request.url, timeout = 100.milliseconds)
        assertEquals("body", transport.send(stalled, noDelay).decodeToString())
    }

    /** A provider can echo the key that it refused; the error text reaches run.json and the screen (AGENTS.md rule
     * 16). The plain body puts the key across the cut at 300 characters. */
    @Test
    fun anErrorTextHidesTheKeysOfItsRequest() = runTest {
        val keyed = HttpRequest(
            request.url,
            headers = mapOf("Authorization" to "Bearer sk-sentinel-4711", "x-api-key" to "xk-sentinel-0815"),
        )
        val bodies = listOf(
            """{"error": {"message": "Invalid key sk-sentinel-4711, x-api-key xk-sentinel-0815"}}""",
            "x".repeat(290) + "sk-sentinel-4711 xk-sentinel-0815",
        )
        for (body in bodies) {
            val error = assertFailsWith<ModelClientError> { FakeHttp(401, body).send(keyed, noDelay) }
            for (text in listOf(error.message.orEmpty(), error.toString())) {
                assertTrue("<key>" in text, text)
                assertFalse("sk-sen" in text || "xk-sen" in text, text)
            }
        }
    }

    @Test
    fun theRequestTextShowsNoHeaderAndNoQuery() {
        val keyed = HttpRequest(
            "https://api.example.com/v1/models?key=q-secret",
            headers = mapOf("Authorization" to "Bearer sk-secret"),
        )
        assertFalse("secret" in keyed.toString(), keyed.toString())
    }

    /** A real [UrlConnectionTransport] against a server on loopback: the request goes out whole, the answer comes
     * back with its status, and the trace event holds neither the key nor the query. */
    @Test
    fun aTracedRequestGoesOutAndAddsOneHttpEventWithoutItsKeyOrItsQuery() = runBlocking {
        val received = CompletableFuture<String>()
        Loopback { socket ->
            received.complete(readRequest(socket))
            socket.getOutputStream().write(
                "HTTP/1.1 401 Unauthorized\r\nContent-Type: application/json\r\nContent-Length: 4\r\n\r\nnope".toByteArray(),
            )
        }.use { server ->
            val trace = StepTrace()
            val response = UrlConnectionTransport(trace).data(
                HttpRequest(
                    "http://127.0.0.1:${server.port}/v1/chat?note=q-secret",
                    "POST",
                    mapOf("Authorization" to "Bearer sk-secret", "Content-Type" to "application/json"),
                    """{"a":1}""".toByteArray(),
                    5.seconds,
                ),
            )
            assertEquals(401, response.status)
            assertEquals("nope", response.body.decodeToString())
            assertEquals("application/json", response.headers["content-type"])
            val head = received.get(5, TimeUnit.SECONDS)
            assertTrue(head.startsWith("POST /v1/chat?note=q-secret HTTP/1.1"), head)
            assertTrue("Authorization: Bearer sk-secret" in head, head)
            assertTrue(head.endsWith("""{"a":1}"""), head)

            val event = trace.drain().single()
            assertEquals("http", event.name)
            assertEquals(mapOf("host" to "127.0.0.1", "path" to "/v1/chat", "status" to "401"), event.labels)
            assertEquals(7.0, event.numbers["sent_bytes"])
            assertEquals(4.0, event.numbers["received_bytes"])
            assertFalse("secret" in event.text, event.text)
        }
    }

    /** Stop must end a request that waits for the server at once, and close its connection. */
    @Test
    fun cancellingARequestDisconnectsIt() = runBlocking {
        val accepted = CountDownLatch(1)
        val closed = CompletableFuture<Int>()
        Loopback { socket ->
            readRequest(socket)
            accepted.countDown()
            closed.complete(runCatching { socket.getInputStream().read() }.getOrDefault(-1))
        }.use { server ->
            val start = TimeSource.Monotonic.markNow()
            val sending = async(Dispatchers.Default) {
                UrlConnectionTransport().data(HttpRequest("http://127.0.0.1:${server.port}/slow", timeout = 60.seconds))
            }
            assertTrue(accepted.await(5, TimeUnit.SECONDS))
            sending.cancel()
            assertFailsWith<CancellationException> { sending.await() }
            assertEquals(-1, closed.get(5, TimeUnit.SECONDS))
            assertTrue(start.elapsedNow() < 5.seconds)
        }
    }

    /** A server that answers nothing ends as a timeout of the attempt, not as a wait without end. */
    @Test
    fun aSilentServerTimesOut() = runBlocking {
        Loopback { socket ->
            readRequest(socket)
            runCatching { socket.getInputStream().read() }
        }.use { server ->
            val start = TimeSource.Monotonic.markNow()
            val error = withTimeout(10.seconds) {
                assertFailsWith<ModelClientError> {
                    UrlConnectionTransport().send(
                        HttpRequest("http://127.0.0.1:${server.port}/slow", timeout = 300.milliseconds),
                        emptyList(),
                    )
                }
            }
            assertEquals(ModelClientError.Timeout(), error)
            assertTrue(start.elapsedNow() < 5.seconds)
        }
    }
}

/** A server on loopback that hands each connection to [handle] on its own thread. */
private class Loopback(private val handle: (Socket) -> Unit) : AutoCloseable {
    private val server = ServerSocket(0, 10, InetAddress.getLoopbackAddress())
    val port: Int = server.localPort

    init {
        thread(isDaemon = true) {
            while (!server.isClosed) {
                val socket = runCatching { server.accept() }.getOrNull() ?: break
                thread(isDaemon = true) { socket.use { runCatching { handle(it) } } }
            }
        }
    }

    override fun close() = server.close()
}

/** The request head and its body (by `Content-Length`), as text. */
private fun readRequest(socket: Socket): String {
    val input = BufferedInputStream(socket.getInputStream())
    val head = StringBuilder()
    while (!head.endsWith("\r\n\r\n")) {
        val byte = input.read()
        if (byte < 0) break
        head.append(byte.toChar())
    }
    val length = Regex("Content-Length: (\\d+)", RegexOption.IGNORE_CASE).find(head)?.groupValues?.get(1)?.toInt() ?: 0
    return head.toString() + String(input.readNBytes(length))
}
