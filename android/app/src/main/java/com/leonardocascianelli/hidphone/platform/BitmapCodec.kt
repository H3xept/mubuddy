package com.leonardocascianelli.hidphone.platform

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import com.leonardocascianelli.hidphone.agentkit.ImageCodec
import com.leonardocascianelli.hidphone.agentkit.Screenshot
import java.io.ByteArrayOutputStream
import kotlin.math.roundToInt

/** The [ImageCodec] of the app, over `BitmapFactory` and `Bitmap.compress`. */
object BitmapCodec : ImageCodec {
    /** Each pixel is the mean luma (BT.601) of the frame's pixels that its cell covers: a box filter, so a change
     * stays in its cell, as in the agentkit tests' codec. */
    override fun grey(jpeg: ByteArray, side: Int): IntArray? {
        val image = decode(jpeg) ?: return null
        val width = image.width
        val height = image.height
        val pixels = IntArray(width * height)
        image.getPixels(pixels, 0, width, 0, 0, width, height)
        image.recycle()
        val grey = IntArray(side * side)
        for (row in 0 until side) {
            val top = row * height / side
            val bottom = maxOf(top + 1, (row + 1) * height / side)
            for (column in 0 until side) {
                val left = column * width / side
                val right = maxOf(left + 1, (column + 1) * width / side)
                var sum = 0.0
                for (y in top until bottom) for (x in left until right) sum += luma(pixels[y * width + x])
                grey[row * side + column] = (sum / ((bottom - top) * (right - left))).roundToInt()
            }
        }
        return grey
    }

    override fun scaled(jpeg: ByteArray, maxSide: Int, quality: Double): Screenshot? {
        val image = decode(jpeg) ?: return null
        val scale = maxSide.toDouble() / maxOf(image.width, image.height)
        val width = maxOf(1, (image.width * scale).roundToInt())
        val height = maxOf(1, (image.height * scale).roundToInt())
        val small = Bitmap.createScaledBitmap(image, width, height, true)
        if (small !== image) image.recycle()
        val out = ByteArrayOutputStream()
        small.compress(Bitmap.CompressFormat.JPEG, (quality * 100).roundToInt().coerceIn(0, 100), out)
        small.recycle()
        return Screenshot(out.toByteArray(), width, height)
    }

    private fun decode(jpeg: ByteArray): Bitmap? = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)

    private fun luma(color: Int): Double =
        0.299 * Color.red(color) + 0.587 * Color.green(color) + 0.114 * Color.blue(color)
}
