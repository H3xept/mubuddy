package com.leonardocascianelli.hidphone.model

import com.leonardocascianelli.hidphone.boardkit.BoardStatus
import com.leonardocascianelli.hidphone.boardkit.LinkState
import com.leonardocascianelli.hidphone.boardkit.UnavailableReason
import com.leonardocascianelli.hidphone.framekit.FrameOrientation
import com.leonardocascianelli.hidphone.framekit.FrameStatus
import com.leonardocascianelli.hidphone.model.StatusSummary.Tone
import org.junit.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class StatusSummaryTest {
    private fun frames(seq: Long, live: Boolean = true, ageMs: Int = 120, fpsIn: Double = 4.8) =
        CapturePhase.Running(FrameStatus(live, seq, ageMs, 590, 1280, FrameOrientation.UP, fpsIn, 4.0, 1, false))

    private fun board(hidReady: Boolean) = BoardStatus(hidReady, false, false, true, 0, 1, 60, null)

    @Test
    fun captureStates() {
        assertEquals(StatusSummary("Stopped", Tone.NEUTRAL, Hint.START_FRAMES), StatusSummary.of(CapturePhase.Stopped))
        assertEquals(
            StatusSummary("No access", Tone.BAD, "The frame server answered 401: bad token"),
            StatusSummary.of(CapturePhase.Failed("The frame server answered 401: bad token")),
        )
        assertEquals(
            StatusSummary("Paused", Tone.WARN, "The capture runs and has no frame yet."),
            StatusSummary.of(frames(seq = 0)),
        )
        assertEquals(
            StatusSummary("Live", Tone.GOOD, "4.8 fps · 590×1280 · 120 ms old"),
            StatusSummary.of(frames(seq = 7)),
        )
        assertEquals(
            StatusSummary("Paused", Tone.WARN, "5 fps · 590×1280 · 3 s old"),
            StatusSummary.of(frames(seq = 7, live = false, ageMs = 3400, fpsIn = 5.0)),
        )
    }

    @Test
    fun readyLinkDependsOnTheBoardStatus() {
        val ready = LinkState.Ready(62)
        assertEquals(StatusSummary("Connected", Tone.NEUTRAL, "Waiting for the board's status."), StatusSummary.of(ready, null))
        assertEquals(
            StatusSummary("Ready", Tone.GOOD, "The phone takes the board's taps and keys."),
            StatusSummary.of(ready, board(hidReady = true)),
        )
        assertEquals(StatusSummary("Not ready", Tone.WARN, Hint.READY_BOARD), StatusSummary.of(ready, board(hidReady = false)))
    }

    @Test
    fun linkStatesWithoutABoard() {
        val searching = StatusSummary.of(LinkState.Searching, null)
        assertEquals("Searching", searching.title)
        assertTrue(searching.detail.endsWith(Hint.CONNECT_BOARD))
        assertEquals(Tone.BAD, StatusSummary.of(LinkState.PoweredOff, null).tone)
        assertEquals(
            "Allow Nearby devices for HIDPhone in Settings › Apps › HIDPhone › Permissions.",
            StatusSummary.of(LinkState.Unauthorized, null).detail,
        )
        assertEquals("No Bluetooth", StatusSummary.of(LinkState.Unsupported, null).title)
        assertEquals(Tone.WARN, StatusSummary.of(LinkState.Resetting, null).tone)
        assertEquals("Connecting", StatusSummary.of(LinkState.Connecting, null).title)
        val pairAgain = "Forget the board in Settings › Connected devices, then pair it again in Settings › " +
            "Connected devices › Pair new device."
        assertEquals(
            StatusSummary("Pair again", Tone.BAD, "The board's services changed. $pairAgain"),
            StatusSummary.of(LinkState.Unavailable(UnavailableReason.GattOutOfDate), null),
        )
        assertEquals(
            StatusSummary("Pair again", Tone.BAD, "The board refused a subscription. $pairAgain"),
            StatusSummary.of(LinkState.Unavailable(UnavailableReason.SubscribeRefused(3)), null),
        )
    }
}
