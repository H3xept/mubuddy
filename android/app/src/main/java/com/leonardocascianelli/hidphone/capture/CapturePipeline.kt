package com.leonardocascianelli.hidphone.capture

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.media.Image
import android.media.ImageReader
import android.os.Handler
import com.leonardocascianelli.hidphone.framekit.CaptureSize
import com.leonardocascianelli.hidphone.framekit.CaptureThrottle
import com.leonardocascianelli.hidphone.framekit.FrameConfig
import com.leonardocascianelli.hidphone.framekit.FrameMeta
import com.leonardocascianelli.hidphone.framekit.FrameOrientation
import com.leonardocascianelli.hidphone.framekit.FrameStore
import com.leonardocascianelli.hidphone.framekit.PlaneChecksum
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import kotlin.math.roundToInt
import kotlin.time.TimeSource

/**
 * Turns the virtual display's images into published frames: throttles them to `fpsCap`, skips an image whose pixels
 * equal the last published one, copies the kept image into one reused bitmap, and publishes it to [store] with a
 * lazy encoder that scales to `maxEdge` and compresses at `quality`.
 *
 * The virtual display sends an image only when the screen changes, so an image that comes too early for the throttle
 * is held, not dropped, and taken when its slot opens: otherwise the last image of an animation could be lost and the
 * served frame would stay stale on a still screen. A newer image replaces the held one.
 *
 * [onImage], [republish] and [release] run on [handler]'s thread. The encoders run on the server's threads, one at a
 * time (the store's rule); [lock] keeps them from reading the bitmap while the capture writes it.
 */
internal class CapturePipeline(
    private val store: FrameStore,
    private val handler: Handler,
    config: FrameConfig,
) {
    /** Set from the server's thread on `POST /config`; applies to the next image. */
    @Volatile var config: FrameConfig = config

    /** Set from the display listener; describes the images that follow. */
    @Volatile var orientation: FrameOrientation = FrameOrientation.UP

    private val throttle = CaptureThrottle()
    private var pending: Image? = null
    private val flush = Runnable { flushPending() }

    /** The checksum and size of the last published image, to skip a repeated screen. */
    private var lastChecksum: Long? = null
    private var lastSize: CaptureSize? = null

    private val lock = Any()

    /**
     * The last kept image, `rowStride / pixelStride` pixels wide so that the plane copies in one call; only its left
     * [contentSize] part is the screen. Replaced, never resized, when the size changes: an encoder of the frame before
     * keeps the old one.
     */
    private var source: Bitmap? = null
    private var contentSize: CaptureSize? = null

    /** Only for a plane buffer shorter than the bitmap (the last row without its padding). */
    private var scratch: ByteBuffer? = null

    /** The scaled image the encoder compresses. Only encoders touch it, and the store runs one at a time. */
    private var scaled: Bitmap? = null
    private val paint = Paint(Paint.FILTER_BITMAP_FLAG)

    fun onImage(reader: ImageReader) {
        dropPending()
        // Throws when both buffers are held, which cannot happen after dropPending, or after the reader closed.
        val image = try {
            reader.acquireLatestImage()
        } catch (_: IllegalStateException) {
            null
        } ?: return
        offer(image)
    }

    /** Publishes the last kept image again, so that a new `maxEdge` or `quality` applies on a still screen too. */
    fun republish() {
        synchronized(lock) {
            val bitmap = source ?: return
            publish(bitmap, contentSize!!, config)
        }
    }

    /** Forgets the held image and the change detection, for a new reader after a rotation or before the end. */
    fun reset() {
        dropPending()
        lastChecksum = null
        lastSize = null
    }

    private fun offer(image: Image) {
        val now = TimeSource.Monotonic.markNow()
        val fpsCap = config.fpsCap
        if (throttle.keep(now, fpsCap)) {
            take(image)
            return
        }
        pending = image
        // Rounded up: a callback a fraction early would find the slot still closed.
        handler.postDelayed(flush, throttle.delay(now, fpsCap).inWholeMicroseconds.plus(999) / 1000)
    }

    private fun flushPending() {
        val image = pending ?: return
        pending = null
        offer(image)
    }

    private fun dropPending() {
        handler.removeCallbacks(flush)
        pending?.close()
        pending = null
    }

    private fun take(image: Image) {
        try {
            val plane = image.planes[0]
            val size = CaptureSize(image.width, image.height)
            val buffer = plane.buffer
            val checksum = PlaneChecksum.of(buffer, size.width, size.height, plane.rowStride, plane.pixelStride)
            if (checksum == lastChecksum && size == lastSize) return
            synchronized(lock) {
                val bitmap = copy(buffer, size, plane.rowStride / plane.pixelStride)
                publish(bitmap, size, config)
            }
            lastChecksum = checksum
            lastSize = size
        } finally {
            image.close()
        }
    }

    /** Copies the RGBA plane into [source], with its row padding. Holds [lock]. */
    private fun copy(buffer: ByteBuffer, size: CaptureSize, paddedWidth: Int): Bitmap {
        val bitmap = source?.takeIf { it.width == paddedWidth && it.height == size.height }
            ?: Bitmap.createBitmap(paddedWidth, size.height, Bitmap.Config.ARGB_8888).also { source = it }
        contentSize = size
        buffer.rewind()
        if (buffer.remaining() >= bitmap.byteCount) {
            bitmap.copyPixelsFromBuffer(buffer)
        } else {
            val padded = scratch?.takeIf { it.capacity() == bitmap.byteCount }
                ?: ByteBuffer.allocateDirect(bitmap.byteCount).also { scratch = it }
            padded.clear()
            padded.put(buffer)
            padded.rewind()
            bitmap.copyPixelsFromBuffer(padded)
        }
        return bitmap
    }

    /** Holds [lock]. */
    private fun publish(bitmap: Bitmap, size: CaptureSize, config: FrameConfig) {
        val target = size.scaled(config.maxEdge)
        val quality = (config.quality * 100).roundToInt()
        store.publish(FrameMeta(target.width, target.height, orientation)) { encode(bitmap, size, target, quality) }
    }

    /**
     * Runs on a server thread, when a client asks for the frame. If the capture copied a newer image of the same size
     * into [bitmap] in between, the client gets that newer screen, which is no older than what it asked for.
     */
    private fun encode(bitmap: Bitmap, size: CaptureSize, target: CaptureSize, quality: Int): ByteArray {
        val out = scaled?.takeIf { it.width == target.width && it.height == target.height }
            ?: Bitmap.createBitmap(target.width, target.height, Bitmap.Config.ARGB_8888).also { scaled = it }
        synchronized(lock) {
            Canvas(out).drawBitmap(
                bitmap,
                Rect(0, 0, size.width, size.height),
                Rect(0, 0, target.width, target.height),
                paint,
            )
        }
        val jpeg = ByteArrayOutputStream(256 * 1024)
        check(out.compress(Bitmap.CompressFormat.JPEG, quality, jpeg)) { "JPEG compression failed" }
        return jpeg.toByteArray()
    }

    /** Closes the held image and drops the bitmaps; the store's last encoder keeps its own bitmap until replaced. */
    fun release() {
        dropPending()
        synchronized(lock) {
            source = null
            contentSize = null
            scratch = null
        }
    }
}
