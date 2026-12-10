package com.leonardocascianelli.hidphone.board

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothStatusCodes
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.ParcelUuid
import androidx.core.content.ContextCompat
import com.leonardocascianelli.hidphone.boardkit.BoardTransport
import com.leonardocascianelli.hidphone.boardkit.LinkEvent
import com.leonardocascianelli.hidphone.boardkit.LinkState
import com.leonardocascianelli.hidphone.boardkit.UnavailableReason
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.receiveAsFlow
import java.util.UUID

/**
 * The Bluetooth LE transport: the GATT client of the board's command service on the bonded board (docs/protocol.md
 * section 1). Every GATT object stays on a private handler thread, which also receives the GATT callbacks and the
 * adapter's state broadcasts, so the events leave in the order they happened. It lives as long as [scope].
 *
 * Needs BLUETOOTH_CONNECT; without it the link reports [LinkState.Unauthorized] until [refresh].
 *
 * @param storedAddress the board's address from an earlier attach, if the host kept one.
 * @param onAttach called on the link's thread with the address to store.
 */
@SuppressLint("MissingPermission") // update() checks BLUETOOTH_CONNECT before any call that needs it.
class BleBoardLink(
    context: Context,
    scope: CoroutineScope,
    private var storedAddress: String?,
    private val onAttach: (address: String) -> Unit,
) : BoardTransport {
    private val context = context.applicationContext
    private val sink = Channel<LinkEvent>(Channel.UNLIMITED)
    override val events: Flow<LinkEvent> = sink.receiveAsFlow()

    private val thread = HandlerThread("BleBoardLink").apply { start() }
    private val handler = Handler(thread.looper)
    private val adapter: BluetoothAdapter? = context.getSystemService(BluetoothManager::class.java)?.adapter
    private val attachLater = Runnable { attach() }

    // Only on `handler`'s thread.
    private var gatt: BluetoothGatt? = null
    private var cmd: BluetoothGattCharacteristic? = null
    private var writeLength = DEFAULT_MTU - 3
    private val notifying = mutableSetOf<UUID>()
    private var rediscovered = false
    private var pendingWrites = 0
    private var ready = false

    private val power = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = update()
    }

    /** Re-checks the adapter and the permission, and attaches again: the app calls it after a grant. */
    fun refresh() {
        handler.post { update() }
    }

    /** Writes with response: a long write would use a prepared write, which the board refuses. A write while the
     * link is down is dropped; the state event already failed it. */
    override fun write(chunk: ByteArray) {
        handler.post {
            val gatt = gatt ?: return@post
            val cmd = cmd ?: return@post
            if (!ready) return@post
            pendingWrites += 1
            val started = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                gatt.writeCharacteristic(cmd, chunk, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT) ==
                    BluetoothStatusCodes.SUCCESS
            } else {
                @Suppress("DEPRECATION")
                cmd.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
                @Suppress("DEPRECATION")
                cmd.value = chunk
                @Suppress("DEPRECATION")
                gatt.writeCharacteristic(cmd)
            }
            // A write that never started gets no callback; the session waits for one of the two.
            if (!started) {
                pendingWrites -= 1
                sink.trySend(LinkEvent.WriteFailed(null))
            }
        }
    }

    // Attach

    /** Maps the adapter and the permission to a state, and attaches when both allow it. */
    private fun update() {
        val adapter = adapter
        val state = when {
            adapter == null -> LinkState.Unsupported
            ContextCompat.checkSelfPermission(context, Manifest.permission.BLUETOOTH_CONNECT) !=
                PackageManager.PERMISSION_GRANTED -> LinkState.Unauthorized
            else -> when (adapter.state) {
                BluetoothAdapter.STATE_ON -> null
                BluetoothAdapter.STATE_OFF, BluetoothAdapter.STATE_TURNING_OFF -> LinkState.PoweredOff
                else -> LinkState.Connecting
            }
        }
        if (state == null) {
            if (gatt == null) attach()
            return
        }
        // The connection's objects are invalid now; the next attach finds the board again.
        detach()
        emit(state)
    }

    /** Finds the bonded board and starts a pending connect to it. */
    private fun attach() {
        handler.removeCallbacks(attachLater)
        val adapter = adapter ?: return
        if (gatt != null || adapter.state != BluetoothAdapter.STATE_ON ||
            ContextCompat.checkSelfPermission(context, Manifest.permission.BLUETOOTH_CONNECT) !=
            PackageManager.PERMISSION_GRANTED
        ) return
        val bonded = adapter.bondedDevices.orEmpty()
        val board = bonded.firstOrNull { it.address == storedAddress }
            ?: bonded.firstOrNull { device -> device.uuids.orEmpty().any { it == SERVICE } }
            ?: bonded.firstOrNull { it.name == BOARD_NAME }
        if (board == null) {
            emit(LinkState.Searching)
            // Nothing completes later: ask again.
            handler.postDelayed(attachLater, SEARCH_RETRY_MS)
            return
        }
        storedAddress = board.address
        onAttach(board.address)
        emit(LinkState.Connecting)
        writeLength = DEFAULT_MTU - 3
        // The callbacks run on `handler`'s thread. The overload that replaces this one (an Executor) needs API 37.
        @Suppress("DEPRECATION")
        gatt = board.connectGatt(
            context, true, callback, BluetoothDevice.TRANSPORT_LE, BluetoothDevice.PHY_LE_1M_MASK, handler,
        )
    }

    private fun detach() {
        handler.removeCallbacks(attachLater)
        gatt?.close()
        gatt = null
    }

    /** Every state but ready: forget the connection's objects and fail the pending writes. */
    private fun emit(state: LinkState) {
        if (!state.isReady) {
            cmd = null
            notifying.clear()
            pendingWrites = 0
            ready = false
        }
        sink.trySend(LinkEvent.State(state))
    }

    private fun discover(gatt: BluetoothGatt) {
        emit(LinkState.Connecting)
        if (!gatt.discoverServices()) missing(gatt)
    }

    /** A missing service or characteristic: discover once more, then give up. */
    private fun missing(gatt: BluetoothGatt) {
        if (rediscovered) {
            emit(LinkState.Unavailable(UnavailableReason.GattOutOfDate))
        } else {
            rediscovered = true
            discover(gatt)
        }
    }

    /** Enables the notifications of [characteristic] by writing its CCC descriptor. */
    private fun subscribe(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic) {
        val ccc = characteristic.getDescriptor(CCC) ?: return missing(gatt)
        val value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
        val started = gatt.setCharacteristicNotification(characteristic, true) &&
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                gatt.writeDescriptor(ccc, value) == BluetoothStatusCodes.SUCCESS
            } else {
                @Suppress("DEPRECATION")
                ccc.value = value
                @Suppress("DEPRECATION")
                gatt.writeDescriptor(ccc)
            }
        if (!started) emit(LinkState.Unavailable(UnavailableReason.SubscribeRefused(null)))
    }

    private fun received(characteristic: BluetoothGattCharacteristic, value: ByteArray) {
        when (characteristic.uuid) {
            REPLY -> sink.trySend(LinkEvent.Reply(value))
            STATUS -> sink.trySend(LinkEvent.Status(value))
        }
    }

    // Callbacks, all on `handler`'s thread. A callback from a closed connection is ignored.

    private val callback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
            if (gatt !== this@BleBoardLink.gatt) return
            when (newState) {
                BluetoothProfile.STATE_CONNECTED -> {
                    rediscovered = false
                    emit(LinkState.Connecting)
                    // The board's reply chunks and the session's writes are at most ATT MTU - 3 bytes.
                    if (!gatt.requestMtu(REQUESTED_MTU)) discover(gatt)
                }
                BluetoothProfile.STATE_DISCONNECTED -> {
                    detach()
                    emit(LinkState.Connecting)
                    // A failed connect could fail again at once: wait before the next one.
                    if (status == BluetoothGatt.GATT_SUCCESS) attach() else handler.postDelayed(attachLater, SEARCH_RETRY_MS)
                }
            }
        }

        override fun onMtuChanged(gatt: BluetoothGatt, mtu: Int, status: Int) {
            if (gatt !== this@BleBoardLink.gatt) return
            if (status == BluetoothGatt.GATT_SUCCESS) writeLength = mtu - 3
            discover(gatt)
        }

        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
            if (gatt !== this@BleBoardLink.gatt) return
            val service = gatt.getService(SERVICE.uuid) ?: return missing(gatt)
            val cmd = service.getCharacteristic(CMD)
            val reply = service.getCharacteristic(REPLY)
            if (cmd == null || reply == null || service.getCharacteristic(STATUS) == null) return missing(gatt)
            this@BleBoardLink.cmd = cmd
            // One GATT operation at a time: `status` follows when `reply` is confirmed.
            subscribe(gatt, reply)
        }

        override fun onServiceChanged(gatt: BluetoothGatt) {
            if (gatt !== this@BleBoardLink.gatt) return
            rediscovered = true
            discover(gatt)
        }

        override fun onDescriptorWrite(gatt: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) {
            if (gatt !== this@BleBoardLink.gatt || cmd == null) return
            if (status != BluetoothGatt.GATT_SUCCESS) {
                return emit(LinkState.Unavailable(UnavailableReason.SubscribeRefused(attCode(status))))
            }
            val characteristic = descriptor.characteristic
            notifying += characteristic.uuid
            when {
                STATUS !in notifying -> subscribe(gatt, characteristic.service.getCharacteristic(STATUS))
                !ready && REPLY in notifying -> {
                    ready = true
                    sink.trySend(LinkEvent.State(LinkState.Ready(writeLength)))
                }
            }
        }

        override fun onCharacteristicWrite(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, status: Int) {
            // A result from a connection that went down: its state event failed it already.
            if (gatt !== this@BleBoardLink.gatt || pendingWrites == 0) return
            pendingWrites -= 1
            sink.trySend(
                if (status == BluetoothGatt.GATT_SUCCESS) LinkEvent.WriteAcknowledged
                else LinkEvent.WriteFailed(attCode(status)),
            )
        }

        override fun onCharacteristicChanged(
            gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray,
        ) {
            if (gatt === this@BleBoardLink.gatt) received(characteristic, value)
        }

        /** Before API 33. The value is copied: the stack reuses the characteristic for the next notification. */
        @Deprecated("Deprecated in API 33")
        override fun onCharacteristicChanged(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic) {
            @Suppress("DEPRECATION")
            val value = characteristic.value ?: return
            if (gatt === this@BleBoardLink.gatt) received(characteristic, value.copyOf())
        }
    }

    // After every property: the handler thread runs `update()` at once, and `attach()` passes `callback`.
    init {
        ContextCompat.registerReceiver(
            this.context, power, IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED), null, handler,
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        handler.post { update() }
        scope.coroutineContext[Job]?.invokeOnCompletion {
            handler.post {
                this.context.unregisterReceiver(power)
                detach()
                sink.close()
                thread.quitSafely()
            }
        }
    }

    private companion object {
        const val BOARD_NAME = "HIDPhone Board"
        const val SEARCH_RETRY_MS = 2_000L
        const val DEFAULT_MTU = 23
        const val REQUESTED_MTU = 247

        val SERVICE: ParcelUuid = ParcelUuid.fromString("B91C0001-1CA7-49CB-B10F-76D99E92D7D7")
        val CMD: UUID = UUID.fromString("B91C0002-1CA7-49CB-B10F-76D99E92D7D7")
        val REPLY: UUID = UUID.fromString("B91C0003-1CA7-49CB-B10F-76D99E92D7D7")
        val STATUS: UUID = UUID.fromString("B91C0004-1CA7-49CB-B10F-76D99E92D7D7")

        /** The Client Characteristic Configuration descriptor. */
        val CCC: UUID = UUID.fromString("00002902-0000-1000-8000-00805F9B34FB")

        /** An ATT error code; null for Android's own GATT_ERROR (133) and GATT_FAILURE (257). */
        fun attCode(status: Int): Int? = status.takeIf { it in 1..0xFF && it != 133 }
    }
}
