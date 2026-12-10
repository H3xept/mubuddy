package com.leonardocascianelli.hidphone.rig

import com.leonardocascianelli.hidphone.framekit.EmulatorRig
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.atomic.AtomicReference
import kotlin.time.TimeSource
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runInterruptible

/**
 * The emulated board on TCP `127.0.0.1:8766`: docs/protocol.md section 1 over a byte stream, for the app on the
 * emulator, which reaches it through `adb reverse`. One client at a time, as the board takes one phone: a second
 * connection is closed at once, and the app's transport tries again every second. Every line goes through one queue
 * and runs alone, in arrival order, as on the board. A reply goes back on the connection that sent the line; when
 * that connection has closed, the reply is lost and `result` recovers it.
 */
class BoardServer(private val board: EmulatorBoard, private val scope: CoroutineScope) {
    private val lines = Channel<Pair<LineReader.Event, Socket>>(Channel.UNLIMITED)
    private val client = AtomicReference<Socket?>(null)
    private var listener: ServerSocket? = null

    /** Opens the listener on 127.0.0.1 and returns once it accepts connections. Throws when the port is taken. */
    fun start(port: Int = EmulatorRig.BOARD_PORT) {
        val socket = ServerSocket()
        socket.reuseAddress = true
        socket.bind(InetSocketAddress(InetAddress.getLoopbackAddress(), port))
        listener = socket
        scope.launch(Dispatchers.IO) { acceptLoop(socket) }
        scope.launch { serve() }
    }

    fun stop() {
        listener?.close()
        client.getAndSet(null)?.close()
        lines.close()
    }

    private suspend fun acceptLoop(listener: ServerSocket) {
        while (true) {
            val connection = try {
                runInterruptible { listener.accept() }
            } catch (_: IOException) {
                return
            }
            if (!client.compareAndSet(null, connection)) {
                connection.close()
                log("board: refused a second client")
                continue
            }
            log("board: client connected")
            scope.launch(Dispatchers.IO) { receive(connection) }
        }
    }

    private suspend fun receive(connection: Socket) {
        val reader = LineReader()
        val buffer = ByteArray(65536)
        try {
            val input = connection.getInputStream()
            while (true) {
                val count = runInterruptible { input.read(buffer) }
                if (count < 0) break
                for (event in reader.feed(buffer, count)) lines.send(event to connection)
            }
        } catch (_: IOException) {
            // The client went away; the end is the same as a close.
        } finally {
            connection.close()
            client.compareAndSet(connection, null)
            log("board: client disconnected")
        }
    }

    /** Runs the lines one at a time. The [Board] state lives here alone. */
    private suspend fun serve() {
        val state = Board()
        val started = TimeSource.Monotonic.markNow()
        for ((event, connection) in lines) {
            val begun = TimeSource.Monotonic.markNow()
            val line: String
            val reply: String
            when (event) {
                LineReader.Event.TooLong -> {
                    line = "(a line over 255 bytes)"
                    reply = Board.LINE_TOO_LONG
                }
                is LineReader.Event.Line -> {
                    line = event.text
                    reply = when (val step = state.receive(event.text, started.elapsedNow(), board.buttons)) {
                        is Board.Step.Reply -> step.text
                        is Board.Step.Run -> {
                            val failure = try {
                                board.run(step.command, step.deadline)
                                null
                            } catch (failure: CommandFailure) {
                                failure
                            }
                            val elapsed = begun.elapsedNow()
                            if (elapsed > step.deadline) {
                                log("board: SLOW: $line took $elapsed, longer than the app waits for its reply (${step.deadline})")
                            }
                            state.finish(step.id, failure)
                        }
                    }
                }
            }
            log("board: $line -> $reply [${begun.elapsedNow().inWholeMilliseconds} ms]")
            try {
                runInterruptible(Dispatchers.IO) {
                    connection.getOutputStream().apply {
                        write((reply + "\n").toByteArray())
                        flush()
                    }
                }
            } catch (_: IOException) {
                // The connection closed: the reply is lost, and `result` recovers it.
            }
        }
    }
}

/** One line on standard error, so that it does not mix with the step lines of `rig run` on standard output. */
fun log(message: String) {
    System.err.println("rig: $message")
}
