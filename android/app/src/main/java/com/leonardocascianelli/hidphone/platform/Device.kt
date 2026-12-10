package com.leonardocascianelli.hidphone.platform

import android.os.Build

/** Facts about the device the app runs on. */
object Device {
    /**
     * True on the Android emulator. It has no Bluetooth, so the board is the rig's emulation on TCP
     * (`make android-serve`), as the iOS simulator's is.
     */
    val isEmulator: Boolean = Build.HARDWARE == "ranchu" || Build.HARDWARE == "goldfish"
}
