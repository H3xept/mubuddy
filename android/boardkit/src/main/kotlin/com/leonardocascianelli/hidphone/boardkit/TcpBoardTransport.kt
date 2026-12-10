package com.leonardocascianelli.hidphone.boardkit

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import kotlin.time.Duration.Companion.seconds

/**
 * The transport to an emulated board over TCP: an emulator has no Bluetooth, so the app on an emulator reaches the
 * rig this way. The byte stream is the command protocol of docs/protocol.md section 1. It reports the events of the
 * Bluetooth transport, so the session runs unchanged. It lives as long as [scope].
 */
class TcpBoardTransport(private val host: String, private val port: Int, private val scope: CoroutineScope) :
    BoardTransport {
    private val sink = Channel<LinkEvent>(Channel.UNLIMITED)
    override val events: Flow<LinkEvent> = sink.receiveAsFlow()

    /** Writes run one at a time, in order, off the caller's thread. */
    private val writer = Dispatchers.IO.limitedParallelism(1)

    /** The connection while the link is ready. */
    @Volatile
    private var socket: Socket? = null

    /** The socket that connects or reads now; closed when [scope] is cancelled. */
    @Volatile
    private var open: Socket? = null

    init {
        sink.trySend(LinkEvent.State(LinkState.Connecting))
        scope.launch(Dispatchers.IO) {
            // A blocking connect or read does not see the cancellation, and the rig serves one client at a time:
            // close the socket as soon as the cancellation starts.
            launch {
                try {
                    awaitCancellation()
                } finally {
                    open?.close()
                }
            }
            while (true) {
                val socket = Socket().also { open = it }
                // Checked after `open` is set: a cancellation before it finds no socket to close.
                if (!isActive) return@launch socket.close()
                if (connect(socket)) serve(socket)
                delay(RETRY)
            }
        }
    }

    /** A write while the link is down is dropped; the state event already failed it. */
    override fun write(chunk: ByteArray) {
        val socket = socket ?: return
        scope.launch(writer) {
            val event = try {
                socket.getOutputStream().write(chunk)
                LinkEvent.WriteAcknowledged
            } catch (_: IOException) {
                LinkEvent.WriteFailed(null)
            }
            if (socket === this@TcpBoardTransport.socket) sink.trySend(event)
        }
    }

    private fun connect(socket: Socket): Boolean = try {
        // The session writes the next chunk only after the previous one: no reason to hold a small one back.
        socket.tcpNoDelay = true
        socket.connect(InetSocketAddress(host, port))
        true
    } catch (_: IOException) {
        socket.close()
        false
    }

    /** Reports the link ready, forwards every byte, and reports the link down when the peer closes it. */
    private fun serve(socket: Socket) {
        this.socket = socket
        sink.trySend(LinkEvent.State(LinkState.Ready(WRITE_LENGTH)))
        sink.trySend(LinkEvent.Status(STATUS))
        val buffer = ByteArray(4096)
        try {
            val input = socket.getInputStream()
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                if (count > 0) sink.trySend(LinkEvent.Reply(buffer.copyOf(count)))
            }
        } catch (_: IOException) {
        } finally {
            this.socket = null
            socket.close()
            sink.trySend(LinkEvent.State(LinkState.Connecting))
        }
    }

    companion object {
        /** The chunk size of the Bluetooth link at an ATT MTU of 65, so that the session writes the same chunks. */
        const val WRITE_LENGTH = 62
        private val RETRY = 1.seconds

        /** A TCP peer has no `status` characteristic: version 1, HID ready and a pointer that aims (the touch build),
         * one bond (the phone's), no last id. */
        private val STATUS = byteArrayOf(1, 0b1001, 0, 1, 0, 0, 0, 0, -1, -1, -1, -1)
    }
}
