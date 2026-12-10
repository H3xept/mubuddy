package com.leonardocascianelli.hidphone.boardkit

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import kotlin.concurrent.thread
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

class TcpTransportTest {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val board = EchoBoard()

    @AfterTest
    fun stop() {
        scope.cancel()
        board.stop()
    }

    private fun session() = BoardSession(TcpBoardTransport("127.0.0.1", board.port, scope), scope)

    /** Waits up to 5 s for a link state that matches. */
    private suspend fun BoardSession.until(matches: (LinkState) -> Boolean) {
        withTimeout(5.seconds) { state.first(matches) }
    }

    @Test
    fun cancellingTheScopeClosesAnIdleConnection() = runBlocking<Unit> {
        val own = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val session = BoardSession(TcpBoardTransport("127.0.0.1", board.port, own), own)
        session.until { it.isReady }
        own.cancel()
        // The rig serves one client at a time: the next one needs this connection closed.
        withTimeout(5.seconds) { while (board.ended == 0) delay(10.milliseconds) }
    }

    @Test
    fun commandGetsItsReply() = runBlocking<Unit> {
        val session = session()
        session.until { it.isReady }
        // Longer than one chunk of 62 bytes.
        val command = "type " + "a".repeat(150)
        assertEquals(command, session.send(command))
    }

    @Test
    fun readyReportsAnAbsolutePointerWithHidReady() = runBlocking<Unit> {
        val session = session()
        val status = withTimeout(5.seconds) { session.status.first { it != null } }!!
        assertTrue(status.hidReady)
        assertTrue(status.absolutePointer)
    }

    @Test
    fun serverCloseTakesTheLinkDownUntilTheServerComesBack() = runBlocking<Unit> {
        val session = session()
        session.until { it.isReady }
        // The link is ready at the handshake, before the server holds the connection; a reply proves it does.
        assertEquals("ping", session.send("ping"))
        board.stop()
        session.until { it == LinkState.Connecting }
        assertFailsWith<BoardError.NotConnected> { session.send("ping") }
        board.start()
        session.until { it.isReady }
        assertEquals("info", session.send("info"))
    }

    @Test
    fun noServerFailsTheCommandUnsent() = runBlocking<Unit> {
        board.stop()
        val session = session()
        // Long enough for the refused connect.
        delay(300.milliseconds)
        assertFailsWith<BoardError.NotConnected> { session.send("ping") }
    }
}

/** A board on a loopback port: it answers every line `<id> <command>` with `<id> ok <command>`. */
private class EchoBoard {
    var port = 0
        private set
    private var server: ServerSocket? = null
    private val connections = mutableListOf<Socket>()

    /** Connections whose client closed them. */
    @Volatile
    var ended = 0
        private set

    init {
        start()
    }

    /** Listens on a free port, and after [stop] on the same port again. */
    fun start() {
        val server = ServerSocket()
        server.reuseAddress = true
        server.bind(InetSocketAddress(InetAddress.getLoopbackAddress(), port))
        port = server.localPort
        this.server = server
        thread(isDaemon = true) {
            try {
                while (true) {
                    val socket = server.accept()
                    synchronized(connections) { connections += socket }
                    thread(isDaemon = true) { serve(socket) }
                }
            } catch (_: IOException) {
            }
        }
    }

    /** Closes the listener and every connection. */
    fun stop() {
        server?.close()
        server = null
        synchronized(connections) {
            connections.forEach { it.close() }
            connections.clear()
        }
    }

    private fun serve(socket: Socket) {
        try {
            val output = socket.getOutputStream()
            socket.getInputStream().bufferedReader().lineSequence().forEach { line ->
                val words = line.split(' ', limit = 2)
                if (words.size == 2 && words[0].toIntOrNull() != null) {
                    output.write("${words[0]} ok ${words[1]}\n".encodeToByteArray())
                }
            }
        } catch (_: IOException) {
        } finally {
            ended += 1
        }
    }
}
