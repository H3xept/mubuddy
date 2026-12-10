package com.leonardocascianelli.hidphone.framekit

import java.nio.Buffer
import java.nio.ByteBuffer
import java.util.zip.CRC32

/** A frame size in pixels. */
data class CaptureSize(val width: Int, val height: Int) {
    /**
     * The size after scaling so that the long side is at most [maxEdge]. Keeps the aspect ratio and never enlarges.
     * Both sides come out even, so that 4:2:0 video, with one chroma sample per 2×2 pixels, takes the frame as it is.
     */
    fun scaled(maxEdge: Int): CaptureSize {
        val long = maxOf(width, height)
        val short = minOf(width, height)
        val newLong = minOf(long, maxEdge) and 1.inv()
        val newShort = maxOf(2, ((short * newLong + long / 2) / long) and 1.inv())
        return if (width >= height) CaptureSize(newLong, newShort) else CaptureSize(newShort, newLong)
    }
}

/**
 * A checksum of the pixels of one image plane, to tell a changed screen from a repeated one without keeping the
 * previous frame. Only the first `width * pixelStride` bytes of each row count: the padding up to `rowStride` holds
 * whatever the buffer held before, and the two buffers of an `ImageReader` differ there.
 */
object PlaneChecksum {
    fun of(plane: ByteBuffer, width: Int, height: Int, rowStride: Int, pixelStride: Int): Long {
        val crc = CRC32()
        val row = plane.duplicate()
        // Through `Buffer`: older Android releases lack the covariant `ByteBuffer.limit(int)` that javac picks.
        val window: Buffer = row
        val rowBytes = width * pixelStride
        for (y in 0 until height) {
            val start = y * rowStride
            window.limit(start + rowBytes)
            window.position(start)
            crc.update(row)
        }
        return crc.value
    }
}
