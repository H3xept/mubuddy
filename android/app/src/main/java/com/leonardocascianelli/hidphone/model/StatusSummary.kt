package com.leonardocascianelli.hidphone.model

import com.leonardocascianelli.hidphone.boardkit.BoardStatus
import com.leonardocascianelli.hidphone.boardkit.LinkState
import com.leonardocascianelli.hidphone.boardkit.UnavailableReason
import com.leonardocascianelli.hidphone.platform.Device
import java.util.Locale

/**
 * The state of the capture or of the board in words: a short title with its tone, and one line that gives the facts
 * of a good state or the remedy of a bad one.
 */
data class StatusSummary(val title: String, val tone: Tone, val detail: String) {
    /** The colour of the title: green, orange, red, grey. */
    enum class Tone { GOOD, WARN, BAD, NEUTRAL }

    companion object {
        /** Live, Paused, Stopped or No access, with the rate, the size and the age of the latest frame. */
        fun of(phase: CapturePhase): StatusSummary = when (phase) {
            CapturePhase.Stopped -> StatusSummary("Stopped", Tone.NEUTRAL, Hint.START_FRAMES)
            is CapturePhase.Failed -> StatusSummary("No access", Tone.BAD, phase.reason)
            is CapturePhase.Running -> {
                val status = phase.status
                if (status.seq == 0L) {
                    StatusSummary("Paused", Tone.WARN, "The capture runs and has no frame yet.")
                } else {
                    // `live` is false while the capture has no new frame to give. The last frame stays and ages.
                    val age = if (status.ageMs < 1000) "${status.ageMs} ms" else "${status.ageMs / 1000} s"
                    StatusSummary(
                        if (status.live) "Live" else "Paused",
                        if (status.live) Tone.GOOD else Tone.WARN,
                        "${rate(status.fpsIn)} fps · ${status.width}×${status.height} · $age old",
                    )
                }
            }
        }

        /** The link state, and on a ready link whether the phone takes the board's reports. */
        fun of(link: LinkState, status: BoardStatus?): StatusSummary {
            val pairAgain = "Forget the board in Settings › Connected devices, then pair it again in Settings › " +
                "Connected devices › Pair new device"
            return when (link) {
                is LinkState.Ready -> when {
                    status == null -> StatusSummary("Connected", Tone.NEUTRAL, "Waiting for the board's status.")
                    status.hidReady -> StatusSummary("Ready", Tone.GOOD, "The phone takes the board's taps and keys.")
                    else -> StatusSummary("Not ready", Tone.WARN, Hint.READY_BOARD)
                }
                LinkState.Searching -> StatusSummary(
                    "Searching",
                    Tone.NEUTRAL,
                    if (Device.isEmulator) "The app does not reach the rig's board. ${Hint.CONNECT_BOARD}"
                    else "The phone is not connected to the board. ${Hint.CONNECT_BOARD}",
                )
                LinkState.Connecting ->
                    StatusSummary("Connecting", Tone.NEUTRAL, "The app attaches to the board's command service.")
                LinkState.PoweredOff -> StatusSummary("Bluetooth off", Tone.BAD, "Turn on Bluetooth.")
                LinkState.Unauthorized -> StatusSummary(
                    "No Bluetooth access",
                    Tone.BAD,
                    "Allow Nearby devices for HIDPhone in Settings › Apps › HIDPhone › Permissions.",
                )
                LinkState.Unsupported -> StatusSummary("No Bluetooth", Tone.BAD, "This device has no Bluetooth LE.")
                LinkState.Resetting ->
                    StatusSummary("Bluetooth restarts", Tone.WARN, "The link comes back when Bluetooth is on again.")
                is LinkState.Unavailable -> when (link.reason) {
                    UnavailableReason.GattOutOfDate ->
                        StatusSummary("Pair again", Tone.BAD, "The board's services changed. $pairAgain.")
                    is UnavailableReason.SubscribeRefused ->
                        StatusSummary("Pair again", Tone.BAD, "The board refused a subscription. $pairAgain.")
                }
            }
        }

        /** A rate with at most one decimal: 5, 4.8. */
        private fun rate(fps: Double): String = String.format(Locale.ROOT, "%.1f", fps).removeSuffix(".0")
    }
}
