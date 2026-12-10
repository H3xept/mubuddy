package com.leonardocascianelli.hidphone.framekit

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlin.time.ComparableTimeMark

/**
 * Which way the top of the phone points while the frame was captured. Served frames are always upright; this only
 * reports what the capture saw.
 */
@Serializable
enum class FrameOrientation(val wire: String) {
    @SerialName("up") UP("up"),
    @SerialName("down") DOWN("down"),
    @SerialName("left") LEFT("left"),
    @SerialName("right") RIGHT("right");

    /**
     * Turns a point of the screen as shown into the same point in the phone's natural (portrait) frame. Both are
     * integer units of a `0..max` square, as the touch build's units: they follow the natural frame whatever the
     * rotation. `RIGHT` (the top of the phone points left) maps `(x, y)` to `(max - y, x)`.
     */
    fun toNatural(x: Int, y: Int, max: Int): Pair<Int, Int> = when (this) {
        UP -> x to y
        RIGHT -> (max - y) to x
        LEFT -> y to (max - x)
        DOWN -> (max - x) to (max - y)
    }

    /** The inverse of [toNatural]: a point of the natural frame as the screen shows it. */
    fun toShown(x: Int, y: Int, max: Int): Pair<Int, Int> = when (this) {
        UP -> x to y
        RIGHT -> y to (max - x)
        LEFT -> (max - y) to x
        DOWN -> (max - x) to (max - y)
    }

    companion object {
        /**
         * Maps `Display.getRotation()` (`Surface.ROTATION_0` to `ROTATION_270`, 0 to 3). `ROTATION_90` is `RIGHT`:
         * the top of the phone points left, as ReplayKit's `right` on the iPhone. An unknown value maps to `UP`.
         */
        fun fromDisplayRotation(rotation: Int): FrameOrientation = when (rotation) {
            1 -> RIGHT
            2 -> DOWN
            3 -> LEFT
            else -> UP
        }
    }
}

/** What the capture knows about a frame when it publishes it. The JPEG bytes come later, from the encoder. */
data class FrameMeta(
    /** Size of the upright image the encoder produces, in pixels. */
    val width: Int,
    val height: Int,
    val orientation: FrameOrientation = FrameOrientation.UP,
    /** Capture time on the store's clock. `null` means the store stamps the publish time. */
    val capturedAt: ComparableTimeMark? = null,
)

/** A JPEG encoded for one `seq`, cached by the store until the next frame is published. */
internal class EncodedFrame(
    val seq: Long,
    val width: Int,
    val height: Int,
    val orientation: FrameOrientation,
    val capturedAt: ComparableTimeMark,
    val jpeg: ByteArray,
)
