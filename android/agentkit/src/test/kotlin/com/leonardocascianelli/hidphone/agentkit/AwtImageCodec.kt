package com.leonardocascianelli.hidphone.agentkit

import java.awt.Color
import java.awt.RenderingHints
import java.awt.image.BufferedImage
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import javax.imageio.IIOImage
import javax.imageio.ImageIO
import javax.imageio.ImageWriteParam
import kotlin.math.roundToInt

/** The [ImageCodec] of the JVM tests, over `javax.imageio`. The app has its own over `Bitmap`. */
object AwtImageCodec : ImageCodec {
    /** Each pixel is the mean luma (BT.601) of the frame's pixels that its cell covers: a box filter, so a change
     * stays in its cell. */
    override fun grey(jpeg: ByteArray, side: Int): IntArray? {
        val image = decode(jpeg) ?: return null
        val pixels = IntArray(side * side)
        for (row in 0 until side) {
            val top = row * image.height / side
            val bottom = maxOf(top + 1, (row + 1) * image.height / side)
            for (column in 0 until side) {
                val left = column * image.width / side
                val right = maxOf(left + 1, (column + 1) * image.width / side)
                var sum = 0.0
                for (y in top until bottom) for (x in left until right) sum += luma(image.getRGB(x, y))
                pixels[row * side + column] = (sum / ((bottom - top) * (right - left))).roundToInt()
            }
        }
        return pixels
    }

    override fun scaled(jpeg: ByteArray, maxSide: Int, quality: Double): Screenshot? {
        val image = decode(jpeg) ?: return null
        val scale = maxSide.toDouble() / maxOf(image.width, image.height)
        val width = maxOf(1, (image.width * scale).roundToInt())
        val height = maxOf(1, (image.height * scale).roundToInt())
        val small = BufferedImage(width, height, BufferedImage.TYPE_INT_RGB)
        small.createGraphics().apply {
            setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR)
            setRenderingHint(RenderingHints.KEY_RENDERING, RenderingHints.VALUE_RENDER_QUALITY)
            drawImage(image, 0, 0, width, height, null)
            dispose()
        }
        return encode(small, quality)
    }

    /** [image] as a JPEG at [quality] (0..1). */
    fun encode(image: BufferedImage, quality: Double): Screenshot {
        val writer = ImageIO.getImageWritersByFormatName("jpeg").next()
        val parameters = writer.defaultWriteParam.apply {
            compressionMode = ImageWriteParam.MODE_EXPLICIT
            compressionQuality = quality.toFloat()
        }
        val out = ByteArrayOutputStream()
        ImageIO.createImageOutputStream(out).use { stream ->
            writer.output = stream
            writer.write(null, IIOImage(image, null, null), parameters)
        }
        writer.dispose()
        return Screenshot(out.toByteArray(), image.width, image.height)
    }

    /** The pixel size of [jpeg], or null when it is not an image. */
    fun size(jpeg: ByteArray): Pair<Int, Int>? = decode(jpeg)?.let { it.width to it.height }

    private fun decode(jpeg: ByteArray): BufferedImage? = runCatching { ImageIO.read(ByteArrayInputStream(jpeg)) }.getOrNull()

    private fun luma(rgb: Int): Double =
        0.299 * (rgb shr 16 and 0xFF) + 0.587 * (rgb shr 8 and 0xFF) + 0.114 * (rgb and 0xFF)
}

/** An RGB image of [width] x [height] px, drawn by [draw]. */
private fun image(width: Int, height: Int, draw: java.awt.Graphics2D.() -> Unit): BufferedImage =
    BufferedImage(width, height, BufferedImage.TYPE_INT_RGB).also { image ->
        image.createGraphics().apply { draw(); dispose() }
    }

/** A grey of [level] (0 black, 1 white). */
private fun grey(level: Double): Color = (level * 255).roundToInt().let { Color(it, it, it) }

/** A JPEG of [width] x [height] px with a gradient, so it is not trivially small. */
fun makeScreenshot(width: Int, height: Int): Screenshot = AwtImageCodec.encode(
    image(width, height) {
        for (x in 0 until width step 10) {
            color = Color((x * 255 / width), 77, 153)
            fillRect(x, 0, 10, height)
        }
    },
    0.9,
)

/** A JPEG of a 590 x 1280 px screen in one [grey] (0 black, 1 white), with a black band over the top [band] (0..1)
 * of its height. */
fun makeScreen(grey: Double, band: Double = 0.0): ByteArray = AwtImageCodec.encode(
    image(590, 1280) {
        color = grey(grey)
        fillRect(0, 0, 590, 1280)
        color = Color.BLACK
        fillRect(0, 0, 590, (1280 * band).roundToInt())
    },
    0.8,
).jpeg

/**
 * A JPEG of a 256 x 512 px screen in one [grey], with a dot in the grey [ink] in each cell of [cells]. A cell is
 * (column, row) of the 32 x 32 thumbnail, row 0 at the top, and covers 8 x 16 px. Its dot is the middle 4 x 8 px,
 * so the change stays inside the cell.
 */
fun makeCellScreen(
    grey: Double = 0.6,
    cells: List<Pair<Int, Int>> = emptyList(),
    ink: Double = 0.0,
    quality: Double = 0.8,
): ByteArray {
    val width = 256
    val height = 512
    val cellWidth = width / SameScreen.side
    val cellHeight = height / SameScreen.side
    return AwtImageCodec.encode(
        image(width, height) {
            color = grey(grey)
            fillRect(0, 0, width, height)
            color = grey(ink)
            for ((column, row) in cells) {
                fillRect(column * cellWidth + cellWidth / 4, row * cellHeight + cellHeight / 4, cellWidth / 2, cellHeight / 2)
            }
        },
        quality,
    ).jpeg
}
