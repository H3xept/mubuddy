package com.leonardocascianelli.hidphone.model

import android.content.Context
import com.leonardocascianelli.hidphone.board.BleBoardLink
import com.leonardocascianelli.hidphone.boardkit.BoardError
import com.leonardocascianelli.hidphone.boardkit.BoardSession
import com.leonardocascianelli.hidphone.boardkit.BoardStatus
import com.leonardocascianelli.hidphone.boardkit.LinkState
import com.leonardocascianelli.hidphone.boardkit.TcpBoardTransport
import com.leonardocascianelli.hidphone.framekit.EmulatorRig
import com.leonardocascianelli.hidphone.platform.Device
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch

/** What the app knows about the board. It owns the only [BoardSession] of the app (BoardKit README, "Use"). */
class BoardModel(context: Context, scope: CoroutineScope) {
    /** Null on the emulator, which has no Bluetooth: there the board is the rig's emulation on TCP. */
    private val ble: BleBoardLink?

    val session: BoardSession

    init {
        val context = context.applicationContext
        if (Device.isEmulator) {
            ble = null
            session = BoardSession(TcpBoardTransport("127.0.0.1", EmulatorRig.BOARD_PORT, scope), scope)
        } else {
            val prefs = context.getSharedPreferences("board", Context.MODE_PRIVATE)
            ble = BleBoardLink(context, scope, prefs.getString(ADDRESS_KEY, null)) { address ->
                prefs.edit().putString(ADDRESS_KEY, address).apply()
            }
            session = BoardSession(ble, scope)
        }
    }

    val link: StateFlow<LinkState> get() = session.state

    /** Null while the link is not ready. */
    val status: StateFlow<BoardStatus?> get() = session.status

    private val firmwares = MutableStateFlow<String?>(null)

    /** The `fw=` field that `info` reported on this connection. Null until the reply arrives. */
    val firmware: StateFlow<String?> = firmwares.asStateFlow()

    init {
        scope.launch {
            session.state.collectLatest { state ->
                firmwares.value = null
                if (state.isReady) firmwares.value = readFirmware()
            }
        }
    }

    /** Checks the adapter and the permission again, and attaches: the app calls it after a BLUETOOTH_CONNECT grant. */
    fun refresh() {
        ble?.refresh()
    }

    private suspend fun readFirmware(): String? {
        val reply = try {
            session.send("info")
        } catch (_: BoardError) {
            return null
        }
        return reply.split(" ").firstOrNull { it.startsWith("fw=") }?.removePrefix("fw=")
    }

    companion object {
        private const val ADDRESS_KEY = "boardAddress"

        /**
         * True when the board can carry out an action: the link is ready, and the phone takes the board's reports. A
         * status that has not arrived yet does not hold a run back, as on iOS. The Agent screen and the debug intent's
         * run both use it.
         */
        fun canAct(link: LinkState, status: BoardStatus?): Boolean = link.isReady && status?.hidReady != false
    }
}
