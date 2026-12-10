package com.leonardocascianelli.hidphone.framekit

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URI
import kotlin.concurrent.thread
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource

/** A plain TCP client that records every byte it receives and whether the server closed the connection. */
class RawClient(port: Int, host: String = "127.0.0.1") {
    private val socket = Socket(host, port)
    private val bytes = ByteArrayOutputStream()

    @Volatile var peerClosed = false
        private set

    init {
        thread(isDaemon = true) {
            val buffer = ByteArray(64 * 1024)
            try {
                while (true) {
                    val count = socket.getInputStream().read(buffer)
                    if (count < 0) break
                    synchronized(bytes) { bytes.write(buffer, 0, count) }
                }
            } catch (_: IOException) {
            }
            peerClosed = true
        }
    }

    val received: ByteArray get() = synchronized(bytes) { bytes.toByteArray() }

    fun send(text: String) {
        socket.getOutputStream().write(text.encodeToByteArray())
    }

    fun close() = socket.close()
}

/** A plain HTTP exchange, so the server is tested apart from [FrameClient]. */
class Exchange(val status: Int, val headers: Map<String, String>, val body: ByteArray)

fun http(url: String, token: String? = TEST_TOKEN, method: String = "GET", body: String? = null): Exchange {
    val connection = URI(url).toURL().openConnection() as HttpURLConnection
    connection.requestMethod = method
    connection.connectTimeout = 5000
    connection.readTimeout = 35000
    token?.let { connection.setRequestProperty("Authorization", "Bearer $it") }
    if (body != null) {
        connection.doOutput = true
        connection.outputStream.use { it.write(body.encodeToByteArray()) }
    }
    try {
        val status = connection.responseCode
        val stream = if (status >= 400) connection.errorStream else connection.inputStream
        val headers = connection.headerFields.filterKeys { it != null }.mapKeys { it.key.lowercase() }.mapValues { it.value.last() }
        return Exchange(status, headers, stream?.use { it.readBytes() } ?: ByteArray(0))
    } finally {
        connection.disconnect()
    }
}

class EndToEndTest {
    private suspend fun startServer(store: FrameStore, lanAddress: String? = null): Pair<FrameServer, String> {
        val server = FrameServer(store, FrameServer.Options(port = 0, auth = FrameAuth.Token(TEST_TOKEN), lanAddress = { lanAddress }))
        server.start()
        val port = assertNotNull(server.port)
        assertTrue(port != 0)
        return server to "http://127.0.0.1:$port"
    }

    @Test
    fun servesStatusAndFrames() = runBlocking<Unit> {
        val store = FrameStore()
        val (server, base) = startServer(store)
        try {
            val status = http("$base/status")
            assertEquals(200, status.status)
            assertEquals("application/json", status.headers["content-type"])
            val json = jsonObject(status.body)!!
            assertEquals("0", json.literal("seq"))
            assertEquals("false", json.literal("live"))

            assertEquals(503, http("$base/frame.jpg").status)
            assertEquals(401, http("$base/frame.jpg", token = null).status)

            publish(store, 1, width = 590, height = 1280, orientation = FrameOrientation.DOWN)
            val frame = http("$base/frame.jpg")
            assertEquals(200, frame.status)
            assertContentEquals(fakeJpeg(1), frame.body)
            assertEquals("image/jpeg", frame.headers["content-type"])
            assertEquals("1", frame.headers["x-frame-seq"])
            assertEquals("590", frame.headers["x-frame-width"])
            assertEquals("1280", frame.headers["x-frame-height"])
            assertEquals("down", frame.headers["x-frame-orientation"])
            assertNotNull(frame.headers["x-frame-age-ms"])

            val polled = async(kotlinx.coroutines.Dispatchers.IO) { http("$base/frame.jpg?after=1&wait=5000") }
            assertTrue(eventually { store.status().clients == 1 })
            publish(store, 2)
            assertEquals("2", polled.await().headers["x-frame-seq"])
            assertContentEquals(fakeJpeg(2), polled.await().body)
        } finally {
            server.stop()
        }
    }

    @Test
    fun streamsOverTheSocketAndNoticesTheClientLeaving() = runBlocking<Unit> {
        val store = FrameStore()
        val (server, _) = startServer(store)
        try {
            publish(store, 1)
            val client = RawClient(server.port!!)
            client.send("GET /stream?fps=30 HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer $TEST_TOKEN\r\n\r\n")
            assertTrue(eventually { partSeqs(client.received) == listOf(1) })
            publish(store, 2)
            assertTrue(eventually { partSeqs(client.received) == listOf(1, 2) })
            assertTrue(
                client.received.decodeToString()
                    .startsWith("HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=frame\r\n"),
            )
            assertEquals(listOf("jpeg-1", "jpeg-2"), mjpegParts(client.received)!!.map { it.body.decodeToString() })
            assertEquals(1, store.status().clients)

            client.close()
            assertTrue(eventually { store.status().clients == 0 })
        } finally {
            server.stop()
        }
    }

    @Test
    fun theServerClosesTheConnectionAfterAResponse() = runBlocking<Unit> {
        val (server, _) = startServer(FrameStore())
        try {
            val client = RawClient(server.port!!)
            client.send("GET /status HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer $TEST_TOKEN\r\n\r\n")
            assertTrue(eventually { client.peerClosed })
            val text = client.received.decodeToString()
            assertTrue(text.startsWith("HTTP/1.1 200 OK\r\n"))
            assertTrue("\r\nConnection: close\r\n" in text)
            client.close()
        } finally {
            server.stop()
        }
    }

    @Test
    fun stopClosesTheListenerAndEndsLongPolls() = runBlocking<Unit> {
        val store = FrameStore()
        val (server, base) = startServer(store)
        publish(store, 1)
        val start = TimeSource.Monotonic.markNow()
        val poll = async(kotlinx.coroutines.Dispatchers.IO) { runCatching { http("$base/frame.jpg?after=1&wait=30000") } }
        assertTrue(eventually { store.status().clients == 1 })
        server.stop()
        poll.await()
        assertTrue(start.elapsedNow() < 5.seconds)
        assertTrue(eventually { store.status().clients == 0 })
        assertNull(server.port)
        assertFailsWith<IOException> { http("$base/status") }
    }

    @Test
    fun aLanConfigOpensAndClosesTheSecondListener() = runBlocking<Unit> {
        // IPv6 loopback stands in for the LAN address: a second address on the same port.
        val (server, base) = startServer(FrameStore(), lanAddress = "::1")
        try {
            val lanBase = "http://[::1]:${server.port}"
            assertFailsWith<IOException> { http("$lanBase/status") }
            val on = http("$base/config", method = "POST", body = """{"lan": true}""")
            assertEquals(200, on.status)
            assertEquals("true", jsonObject(on.body)!!.literal("lan"))
            assertTrue(server.config.lan)
            assertEquals(200, http("$lanBase/status").status)

            assertEquals(200, http("$lanBase/config", method = "POST", body = """{"lan": false}""").status)
            assertFailsWith<IOException> { http("$lanBase/status") }
            assertEquals(200, http("$base/status").status)
        } finally {
            server.stop()
        }
    }

    @Test
    fun lanWithoutAnAddressGets400() = runBlocking<Unit> {
        val (server, base) = startServer(FrameStore(), lanAddress = null)
        try {
            val reply = http("$base/config", method = "POST", body = """{"lan": true}""")
            assertEquals(400, reply.status)
            assertEquals("lan: no Wi-Fi or hotspot address", jsonObject(reply.body)!!.string("error"))
            assertFalse(server.config.lan)
        } finally {
            server.stop()
        }
    }

    @Test
    fun aBusyPortFailsStart() = runBlocking<Unit> {
        val (first, _) = startServer(FrameStore())
        try {
            val second = FrameServer(FrameStore(), FrameServer.Options(port = first.port!!, auth = FrameAuth.Token(TEST_TOKEN)))
            assertFailsWith<IOException> { second.start() }
            assertNull(second.port)
        } finally {
            first.stop()
        }
    }

    /** A capture that stops while its server is still starting must leave the port free for the next start. */
    @Test
    fun aStartCancelledAndStoppedAtAnyMomentLeavesThePortFree() = runBlocking<Unit> {
        val port = ServerSocket(0).use { it.localPort }
        repeat(40) { round ->
            val server = FrameServer(FrameStore(), FrameServer.Options(port = port, auth = FrameAuth.Token(TEST_TOKEN), lanAddress = { null }))
            val starting = launch(Dispatchers.IO) { runCatching { server.start() } }
            if (round % 2 == 1) yield()
            starting.cancel()
            server.stop()
            starting.join()
            ServerSocket().use {
                it.reuseAddress = true
                it.bind(InetSocketAddress(InetAddress.getByName("127.0.0.1"), port))
            }
        }
    }
}
