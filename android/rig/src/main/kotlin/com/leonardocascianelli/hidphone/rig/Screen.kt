package com.leonardocascianelli.hidphone.rig

import com.leonardocascianelli.hidphone.boardkit.BoardPoint
import kotlin.math.roundToInt

/** A pixel of the emulator's screen as it shows now: what `input tap` and `input motionevent` take. */
data class Pixel(val x: Int, val y: Int)

/**
 * The emulator's screen as it shows now, in pixels: the size of `wm size` turned by the display's rotation
 * (0 to 3, `Surface.ROTATION_*`). `input` takes the coordinates of the rotated screen (checked on the API 35
 * emulator: `input tap 2000 200` in landscape landed at (2000, 200) of the 2400 x 1080 screenshot).
 */
data class Screen(val width: Int, val height: Int) {
    /** Board units 0..32767 to the pixels 0..width-1 and 0..height-1, corner to corner. */
    fun pixel(p: BoardPoint): Pixel = Pixel(scale(p.x, width), scale(p.y, height))

    private fun scale(unit: Int, size: Int): Int = (unit.toDouble() * (size - 1) / BoardPoint.MAX_UNIT).roundToInt()

    companion object {
        /** The screen of a display of [physicalWidth] x [physicalHeight] in its natural orientation, turned by [rotation]. */
        fun shown(physicalWidth: Int, physicalHeight: Int, rotation: Int): Screen =
            if (rotation % 2 == 1) Screen(physicalHeight, physicalWidth) else Screen(physicalWidth, physicalHeight)

        /** The shell command whose output [parse] reads. */
        const val QUERY = "wm size; dumpsys window displays | grep -E 'mRotation=[0-9]'"

        /**
         * The screen from the output of [QUERY]: `Override size` wins over `Physical size`, as the display uses it;
         * the rotation is the first `mRotation=N`, that of the default display. Null when a part is missing.
         */
        fun parse(output: String): Screen? {
            fun size(label: String) = Regex("$label size: (\\d+)x(\\d+)").find(output)?.destructured
            val (w, h) = size("Override") ?: size("Physical") ?: return null
            val rotation = Regex("mRotation=([0-3])\\b").find(output)?.groupValues?.get(1)?.toInt() ?: return null
            return shown(w.toInt(), h.toInt(), rotation)
        }
    }
}
