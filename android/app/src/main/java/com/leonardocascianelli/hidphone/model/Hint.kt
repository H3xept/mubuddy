package com.leonardocascianelli.hidphone.model

import com.leonardocascianelli.hidphone.platform.Device

/**
 * What the agent needs from outside the app, and how the user brings it back. On the emulator the board is the rig's
 * emulation (`make android-serve`); the capture is the app's own there too.
 */
object Hint {
    val NO_FRAMES = "Capture not running"
    val START_FRAMES = if (Device.isEmulator) {
        "Tap Start Capture, then Start in the dialog that opens. make android-run does both."
    } else {
        "Tap Start Capture, then Start in the dialog that opens."
    }
    val NO_BOARD = if (Device.isEmulator) "Rig's board not connected" else "Board not connected"
    val CONNECT_BOARD = if (Device.isEmulator) {
        "Start the rig on the Mac: make android-serve. It connects within a second of the rig's start."
    } else {
        "Pair it in Settings › Connected devices › Pair new device."
    }

    /** The board is connected to the app, but the phone does not take its reports. The rig's board is always ready. */
    val BOARD_NOT_READY = "Board not ready"
    val READY_BOARD = "The phone does not take the board's reports. Forget the board in Settings › Connected devices, " +
        "then pair it again in Settings › Connected devices › Pair new device."
}
