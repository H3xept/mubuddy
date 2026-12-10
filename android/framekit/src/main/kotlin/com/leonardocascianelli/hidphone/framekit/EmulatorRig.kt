package com.leonardocascianelli.hidphone.framekit

/**
 * The values that the emulator build of the app and the rig (`:rig`) share. An emulator has no Bluetooth, so the app
 * reaches the rig's emulated board on TCP; the rig runs `adb reverse tcp:8766 tcp:8766`. The frame API keeps its own
 * port, [FrameServer.DEFAULT_PORT], and the app's real token.
 */
object EmulatorRig {
    /** The TCP port of the rig's emulated board on 127.0.0.1. */
    const val BOARD_PORT = 8766
}
