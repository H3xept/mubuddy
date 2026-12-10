package com.leonardocascianelli.hidphone.agentkit

/** One frame of the phone's screen, as a model sees it. [width] and [height] are pixels. */
class Screenshot(val jpeg: ByteArray, val width: Int, val height: Int) {
    /**
     * A copy whose long side is at most [maxSide] px, re-encoded as JPEG at [quality] (0..1). Never enlarges.
     * A screenshot that already fits comes back as it is: re-encoding it would only lose detail.
     * Throws [PhoneError] when [jpeg] is not an image.
     */
    fun fitted(maxSide: Int, quality: Double, codec: ImageCodec): Screenshot {
        if (maxOf(width, height) <= maxSide) return this
        return codec.scaled(jpeg, maxSide, quality) ?: throw PhoneError("the screenshot is not an image")
    }

    override fun equals(other: Any?): Boolean =
        other is Screenshot && width == other.width && height == other.height && jpeg.contentEquals(other.jpeg)

    override fun hashCode(): Int = 31 * (31 * jpeg.contentHashCode() + width) + height

    override fun toString(): String = "Screenshot(${width}x$height, ${jpeg.size} bytes)"
}

/**
 * Decodes and encodes JPEG on the platform: `Bitmap` on Android, ImageIO in the JVM tests. AgentKit itself does no
 * pixel work, so it builds for both.
 */
interface ImageCodec {
    /** [jpeg] drawn into [side] x [side] grey pixels (0..255, row 0 at the top), the whole frame squeezed into the
     * square; null when [jpeg] is not an image. */
    fun grey(jpeg: ByteArray, side: Int): IntArray?

    /** [jpeg] shrunk so that its long side is [maxSide] px, re-encoded as JPEG at [quality] (0..1); null when
     * [jpeg] is not an image. */
    fun scaled(jpeg: ByteArray, maxSide: Int, quality: Double): Screenshot?
}

/** How one action ended on the phone. */
sealed interface ActionResult {
    /** Every command ran. */
    data object Ok : ActionResult

    /** Every command ran, and the screen stayed as it was. */
    data object Unchanged : ActionResult

    /** The phone refused a command or did not run it. */
    data class Failed(val reason: String) : ActionResult

    /** A command may have run. The next screenshot shows what happened. */
    data class Unknown(val reason: String) : ActionResult

    /** The result as the history shows it to the model. */
    val text: String
        get() = when (this) {
            Ok -> "ok"
            Unchanged -> "ok, but the screen did not change"
            is Failed -> "failed: $reason"
            is Unknown -> "unknown: $reason"
        }
}

/** Why a `Phone` cannot go on: no frames (the capture ended, the phone locked), or no board to send commands through. */
class PhoneError(message: String) : Exception(message) {
    override fun equals(other: Any?): Boolean = other is PhoneError && other.message == message
    override fun hashCode(): Int = message.hashCode()
}
