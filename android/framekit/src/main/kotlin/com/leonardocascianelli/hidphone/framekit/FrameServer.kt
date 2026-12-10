package com.leonardocascianelli.hidphone.framekit

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import kotlin.coroutines.AbstractCoroutineContextElement
import kotlin.coroutines.CoroutineContext
import kotlin.coroutines.cancellation.CancellationException
import kotlin.time.ComparableTimeMark
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource

sealed class FrameServerError(message: String) : Exception(message) {
    class AlreadyStarted : FrameServerError("the server is already running")
    class NotStarted : FrameServerError("the server is not running")
    class NoLanAddress : FrameServerError("no Wi-Fi or hotspot address")
    class Stopped : FrameServerError("the server was stopped")
}

/**
 * The frame HTTP server (`docs/protocol.md` section 2). Listens on 127.0.0.1 and, while `lan` is on, also on the LAN
 * address ([LanAddress]), on the same port.
 *
 * @param onConfigChange called after a `POST /config` changes any value, with the full new config. It runs on a
 *   background thread.
 */
class FrameServer(
    val store: FrameStore,
    private val options: Options,
    onConfigChange: (FrameConfig) -> Unit = {},
) {
    data class Options(
        /** Port for both listeners. 0 picks a free port; read it from [port] after [start]. */
        val port: Int = DEFAULT_PORT,
        val auth: FrameAuth,
        /** How long after [start] a claim is accepted, with [FrameAuth.Claim]. */
        val claimWindow: Duration = 10.seconds,
        /** Config before the first `POST /config`. With `lan: true`, [start] also opens the LAN listener. */
        val config: FrameConfig = FrameConfig(),
        /** The address the LAN listener binds to. */
        val lanAddress: () -> String? = { LanAddress.ipv4() },
        /** The clock for the claim window. */
        val now: () -> ComparableTimeMark = { TimeSource.Monotonic.markNow() },
    )

    private class Connection(val job: Job, val socket: Socket, val viaLan: Boolean)

    private class State {
        var service: FrameService? = null
        var scope: CoroutineScope? = null
        var loopback: ServerSocket? = null
        var lan: ServerSocket? = null
        var port: Int? = null
        val connections = mutableMapOf<Long, Connection>()
    }

    private val configController = ConfigController(options.config, onConfigChange)
    private val lock = Any()
    private var state = State()

    /** Never reset, so a connection of an earlier run that ends late cannot remove one of this run. */
    private var nextConnectionId = 0L

    /** The bound port once [start] has returned; `null` while stopped. */
    val port: Int?
        get() = synchronized(lock) { state.port }

    val config: FrameConfig
        get() = configController.current

    /**
     * Opens the loopback listener and returns once it accepts connections. Starts the claim window.
     * If the config has `lan: true` but the LAN listener cannot open, the server runs with `lan` set to false.
     */
    suspend fun start() {
        val auth = TokenAuthority(options.auth, options.claimWindow, options.now)
        val service = FrameService(store, auth, configController) { on -> setLan(on) }
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        synchronized(lock) {
            if (state.service != null) throw FrameServerError.AlreadyStarted()
            state.service = service
            state.scope = scope
        }
        val started = try {
            listen(LOOPBACK, options.port) { listener ->
                val kept = synchronized(lock) {
                    if (state.scope !== scope) return@synchronized false
                    state.loopback = listener
                    state.port = listener.localPort
                    true
                }
                if (kept) acceptAll(listener, scope, viaLan = false)
                kept
            }
        } catch (error: Exception) {
            // Also on cancellation: the listener, if registered, is closed here.
            stop(only = scope)
            throw error
        }
        if (!started) throw FrameServerError.Stopped()
        if (configController.current.lan) {
            try {
                setLan(true)
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                configController.update { it.copy(lan = false) }
            }
        }
    }

    /** Closes both listeners and cancels every connection. Long polls and streams end at once. */
    fun stop() = stop(only = null)

    /** Stops the run of [only], or whatever runs when it is null; a later run started meanwhile is left alone. */
    private fun stop(only: CoroutineScope?) {
        val old = synchronized(lock) {
            if (only != null && state.scope !== only) return
            val old = state
            state = State()
            old
        }
        for (listener in listOfNotNull(old.loopback, old.lan)) closeQuietly(listener)
        for (connection in old.connections.values) {
            connection.job.cancel()
            closeQuietly(connection.socket)
        }
        old.scope?.cancel()
    }

    /**
     * Opens or closes the LAN listener. Closing it also drops the connections that came in through it, except the
     * one asking (it still gets its `POST /config` response).
     */
    internal suspend fun setLan(on: Boolean) {
        if (!on) {
            val asking = currentCoroutineContext()[ConnectionId]?.id
            val (listener, connections) = synchronized(lock) {
                val listener = state.lan
                state.lan = null
                listener to state.connections.filter { it.value.viaLan && it.key != asking }.values.toList()
            }
            listener?.let(::closeQuietly)
            for (connection in connections) {
                connection.job.cancel()
                closeQuietly(connection.socket)
            }
            return
        }
        val (port, scope) = synchronized(lock) {
            val port = state.port ?: throw FrameServerError.NotStarted()
            if (state.lan != null) return
            port to state.scope!!
        }
        val address = options.lanAddress() ?: throw FrameServerError.NoLanAddress()
        listen(address, port) { listener ->
            val kept = synchronized(lock) {
                if (state.scope !== scope || state.lan != null) return@synchronized false
                state.lan = listener
                true
            }
            if (kept) acceptAll(listener, scope, viaLan = true)
            kept
        }
    }

    /**
     * Binds a listener and passes it to [register] before returning, all without a suspension point after the bind:
     * a caller cancelled meanwhile cannot lose an open socket, because a registered listener is closed by [stop].
     * Closes the listener when [register] returns false. Returns what [register] returned.
     */
    private suspend fun listen(host: String, port: Int, register: (ServerSocket) -> Boolean): Boolean =
        withContext(Dispatchers.IO) {
            val listener = ServerSocket()
            try {
                listener.reuseAddress = true
                listener.bind(InetSocketAddress(InetAddress.getByName(host), port))
            } catch (error: IOException) {
                listener.close()
                throw error
            }
            register(listener).also { kept -> if (!kept) listener.close() }
        }

    /** Accepts until the listener closes. */
    private fun acceptAll(listener: ServerSocket, scope: CoroutineScope, viaLan: Boolean) {
        scope.launch {
            while (true) {
                val socket = try {
                    blockingIo(listener::close) { listener.accept() }
                } catch (_: IOException) {
                    return@launch
                }
                accept(socket, viaLan)
            }
        }
    }

    private fun accept(socket: Socket, viaLan: Boolean) {
        val job = synchronized(lock) {
            val service = state.service
            val scope = state.scope
            if (service == null || scope == null || (viaLan && state.lan == null)) return@synchronized null
            val id = ++nextConnectionId
            // Started after the insert, so the job's own removal cannot run before it.
            val job = scope.launch(ConnectionId(id), start = CoroutineStart.LAZY) {
                try {
                    socket.tcpNoDelay = true
                    ConnectionHandler(service).serve(SocketTransport(socket))
                } finally {
                    connectionEnded(id)
                }
            }
            state.connections[id] = Connection(job, socket, viaLan)
            job
        }
        if (job == null) closeQuietly(socket) else job.start()
    }

    private fun connectionEnded(id: Long) {
        synchronized(lock) { state.connections.remove(id) }
    }

    companion object {
        /** The port in `docs/protocol.md` section 2. */
        const val DEFAULT_PORT = 8765
        private const val LOOPBACK = "127.0.0.1"

        private fun closeQuietly(closeable: AutoCloseable) {
            try {
                closeable.close()
            } catch (_: Exception) {
            }
        }
    }
}

/** The id of the connection the current coroutine serves, so `setLan(false)` can spare the connection that asked for it. */
internal class ConnectionId(val id: Long) : AbstractCoroutineContextElement(ConnectionId) {
    companion object Key : CoroutineContext.Key<ConnectionId>
}
