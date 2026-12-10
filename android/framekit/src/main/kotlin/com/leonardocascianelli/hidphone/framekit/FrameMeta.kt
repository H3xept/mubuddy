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
    val capturedAt: ComparableTimeMark,
    val jpeg: ByteArray,
)
