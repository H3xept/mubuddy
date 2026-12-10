package com.leonardocascianelli.hidphone.framekit

import java.nio.ByteBuffer
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.nanoseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource

class CaptureThrottleTest {
    private val start = TimeSource.Monotonic.markNow()

    /** Feeds frames that arrive every [interval] for [duration] and returns how many the throttle keeps. */
    private fun kept(interval: Duration, duration: Duration, fpsCap: Double): Int {
        val throttle = CaptureThrottle()
        var count = 0
        var offset = Duration.ZERO
        while (offset < duration) {
            if (throttle.keep(start + offset, fpsCap)) count += 1
            offset += interval
        }
        return count
    }

    @Test
    fun a60HzScreenIsCutToTheCap() {
        val frame = 16_666_667.nanoseconds
        assertEquals(10, kept(frame, 2.seconds, 5.0))
        assertEquals(60, kept(frame, 2.seconds, 30.0))
        assertEquals(2, kept(frame, 2.seconds, 1.0))
    }

    @Test
    fun framesSlowerThanTheCapAreAllKept() {
        assertEquals(6, kept(500.milliseconds, 3.seconds, 5.0))
    }

    /**
     * Found on the iPhone: its 30 frames per second arrive a little early or late, and a throttle that measures from
     * the last kept frame then drops every early frame.
     */
    @Test
    fun aSourceAtTheCapLosesAtMostOneFrameWhenItsFramesArriveEarlyOrLate() {
        val throttle = CaptureThrottle()
        val kept = (0 until 60).count { frame ->
            val jitter = if (frame % 2 == 0) 1.milliseconds else (-1).milliseconds
            throttle.keep(start + 33_333_334.nanoseconds * frame + jitter, 30.0)
        }
        assert(kept >= 59) { "kept $kept" }
    }

    @Test
    fun aCapThatIsNoFractionOfTheSourceRateIsReachedOnAverage() {
        // 30 frames per second for 3 s at a cap of 20: gaps of two frames and one frame alternate.
        assertEquals(60, kept(33_333_334.nanoseconds, 3.seconds, 20.0))
    }

    @Test
    fun aPauseSavesUpNoMoreThanOneFrame() {
        val throttle = CaptureThrottle()
        throttle.keep(start, 5.0)
        // The screen is still for 10 s, then delivers 30 frames per second for 1 s.
        val kept = (0 until 30).count { throttle.keep(start + 10.seconds + 33_333_334.nanoseconds * it, 5.0) }
        assertEquals(6, kept)
    }

    @Test
    fun aFrameJustInsideTheIntervalIsDroppedAndOneAtTheIntervalIsKept() {
        val throttle = CaptureThrottle()
        assertEquals(listOf(true, false, true), listOf(0, 199, 200).map { throttle.keep(start + it.milliseconds, 5.0) })
    }

    @Test
    fun aNewCapAppliesToTheNextFrame() {
        val throttle = CaptureThrottle()
        val kept = listOf(0 to 5.0, 50 to 30.0, 150 to 5.0).map { (ms, cap) -> throttle.keep(start + ms.milliseconds, cap) }
        assertEquals(listOf(true, true, false), kept)
    }

    /** The capture holds a dropped frame back for this long, so the last frame of a change is never lost. */
    @Test
    fun theDelayIsTheTimeUntilTheThrottleKeepsAFrame() {
        val throttle = CaptureThrottle()
        assertEquals(Duration.ZERO, throttle.delay(start, 5.0))
        throttle.keep(start, 5.0)
        assertEquals(150.milliseconds, throttle.delay(start + 50.milliseconds, 5.0))
        assertEquals(false, throttle.keep(start + 199.milliseconds, 5.0))
        assertEquals(Duration.ZERO, throttle.delay(start + 200.milliseconds, 5.0))
        assertEquals(true, throttle.keep(start + 200.milliseconds, 5.0))
        assertEquals(Duration.ZERO, throttle.delay(start + 10.seconds, 5.0))
    }
}

class CaptureSizeTest {
    @Test
    fun theLongSideIsScaledToMaxEdge() {
        // iPhone 16: 1179×2556.
        assertEquals(CaptureSize(590, 1280), CaptureSize(1179, 2556).scaled(1280))
        assertEquals(CaptureSize(1280, 590), CaptureSize(2556, 1179).scaled(1280))
        assertEquals(CaptureSize(148, 320), CaptureSize(1179, 2556).scaled(320))
        // The API 35 emulator: 1080×2400.
        assertEquals(CaptureSize(576, 1280), CaptureSize(1080, 2400).scaled(1280))
    }

    @Test
    fun aSmallFrameIsNotEnlarged() {
        assertEquals(CaptureSize(640, 1136), CaptureSize(640, 1136).scaled(1280))
    }

    @Test
    fun oddSidesBecomeEvenWithoutGrowing() {
        assertEquals(CaptureSize(1178, 2556), CaptureSize(1179, 2556).scaled(2560))
        assertEquals(CaptureSize(590, 1280), CaptureSize(887, 1921).scaled(1281))
    }
}

class FrameOrientationTest {
    /** `docs/protocol.md`: `right` when the top of the phone points left, as ReplayKit reports it on the iPhone. */
    @Test
    fun displayRotationsMapToTheFourOrientations() {
        assertEquals(
            listOf(FrameOrientation.UP, FrameOrientation.RIGHT, FrameOrientation.DOWN, FrameOrientation.LEFT),
            (0..3).map(FrameOrientation::fromDisplayRotation),
        )
        assertEquals(FrameOrientation.UP, FrameOrientation.fromDisplayRotation(7))
    }

    private val max = 32767

    @Test
    fun upKeepsThePoint() {
        assertEquals(1000 to 2000, FrameOrientation.UP.toNatural(1000, 2000, max))
        assertEquals(1000 to 2000, FrameOrientation.UP.toShown(1000, 2000, max))
    }

    /** The top of the phone points left, so its right edge is at the top of the screen as shown. */
    @Test
    fun rightPutsTheShownTopLeftAtTheNaturalTopRight() {
        assertEquals(max to 0, FrameOrientation.RIGHT.toNatural(0, 0, max))
        assertEquals((max - 2000) to 1000, FrameOrientation.RIGHT.toNatural(1000, 2000, max))
    }

    /** The top of the phone points right, so its left edge is at the top of the screen as shown. */
    @Test
    fun leftPutsTheShownTopLeftAtTheNaturalBottomLeft() {
        assertEquals(0 to max, FrameOrientation.LEFT.toNatural(0, 0, max))
        assertEquals(2000 to (max - 1000), FrameOrientation.LEFT.toNatural(1000, 2000, max))
    }

    @Test
    fun downPutsTheShownTopLeftAtTheNaturalBottomRight() {
        assertEquals(max to max, FrameOrientation.DOWN.toNatural(0, 0, max))
        assertEquals((max - 1000) to (max - 2000), FrameOrientation.DOWN.toNatural(1000, 2000, max))
    }

    /** The emulator's measured case: where natural units (8192, 24575) landed in each orientation. */
    @Test
    fun toShownGivesWhereANaturalPointAppears() {
        assertEquals(24575 to 24575, FrameOrientation.RIGHT.toShown(8192, 24575, max))
        assertEquals(8192 to 8192, FrameOrientation.LEFT.toShown(8192, 24575, max))
        assertEquals(24575 to 8192, FrameOrientation.DOWN.toShown(8192, 24575, max))
    }

    @Test
    fun toShownUndoesToNaturalInEveryOrientation() {
        for (orientation in FrameOrientation.entries) {
            val (x, y) = orientation.toNatural(1000, 2000, max)
            assertEquals(1000 to 2000, orientation.toShown(x, y, max), "$orientation")
        }
    }
}

class PlaneChecksumTest {
    private val width = 3
    private val height = 2
    private val rowStride = 16

    private fun plane(fill: (Int) -> Byte) = ByteBuffer.allocateDirect(rowStride * height).apply {
        for (i in 0 until capacity()) put(i, fill(i))
    }

    private fun checksum(plane: ByteBuffer) = PlaneChecksum.of(plane, width, height, rowStride, pixelStride = 4)

    @Test
    fun theRowPaddingDoesNotCount() {
        val first = plane { if (it % rowStride < width * 4) 7 else 0 }
        val second = plane { if (it % rowStride < width * 4) 7 else 99.toByte() }
        assertEquals(checksum(first), checksum(second))
    }

    @Test
    fun onePixelOfTheLastRowCounts() {
        val first = plane { 7 }
        val second = plane { if (it == rowStride + width * 4 - 1) 8 else 7 }
        assertNotEquals(checksum(first), checksum(second))
    }
}
