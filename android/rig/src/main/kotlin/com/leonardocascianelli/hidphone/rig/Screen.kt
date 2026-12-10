package com.leonardocascianelli.hidphone.rig

import com.leonardocascianelli.hidphone.boardkit.BoardPoint
import com.leonardocascianelli.hidphone.framekit.FrameOrientation
import kotlin.math.roundToInt

/** A pixel of the emulator's screen as it shows now: what `input tap` and `input motionevent` take. */
data class Pixel(val x: Int, val y: Int)

/**
 * The emulator's screen as it shows now, in pixels: the size of `wm size` turned by the display's rotation, which
 * [orientation] names. `input` takes the coordinates of the rotated screen (checked on the API 35 emulator:
 * `input tap 2000 200` in landscape landed at (2000, 200) of the 2400 x 1080 screenshot).
 */
data class Screen(val width: Int, val height: Int, val orientation: FrameOrientation = FrameOrientation.UP) {
    /**
     * A point of the touch build's units to the pixel where it lands. The units 0..32767 follow the phone's natural
     * (portrait) frame whatever the rotation, so the point turns into the screen as shown first, and then scales to
     * the pixels 0..width-1 and 0..height-1, corner to corner.
     */
    fun pixel(p: BoardPoint): Pixel {
        val (x, y) = orientation.toShown(p.x, p.y, BoardPoint.MAX_UNIT)
        return Pixel(scale(x, width), scale(y, height))
    }

    private fun scale(unit: Int, size: Int): Int = (unit.toDouble() * (size - 1) / BoardPoint.MAX_UNIT).roundToInt()

    companion object {
        /**
         * The screen of a display of [physicalWidth] x [physicalHeight] in its natural orientation, turned by
         * [rotation] (0 to 3, `Surface.ROTATION_*`).
         */
        fun shown(physicalWidth: Int, physicalHeight: Int, rotation: Int): Screen {
            val orientation = FrameOrientation.fromDisplayRotation(rotation)
            return if (rotation % 2 == 1) {
                Screen(physicalHeight, physicalWidth, orientation)
            } else {
                Screen(physicalWidth, physicalHeight, orientation)
            }
        }

        /** The shell command whose output [parse] reads. */
        const val QUERY = "wm size; dumpsys window displays | grep -E 'mDisplayId=|mRotation=[0-9]'"

        /**
         * The screen from the output of [QUERY]: `Override size` wins over `Physical size`, as the display uses it.
         * The rotation is the first `mRotation=N` after `mDisplayId=0`: the default display's. The dump can list
         * another display first, such as the capture's virtual display. Null when a part is missing.
         */
        fun parse(output: String): Screen? {
            fun size(label: String) = Regex("$label size: (\\d+)x(\\d+)").find(output)?.destructured
            val (w, h) = size("Override") ?: size("Physical") ?: return null
            val displayId = Regex("mDisplayId=(\\d+)")
            val rotationOf = Regex("mRotation=([0-3])\\b")
            var display: String? = null
            var rotation: Int? = null
            for (line in output.lines()) {
                displayId.find(line)?.let { display = it.groupValues[1] }
                if (display != "0") continue
                rotation = rotationOf.find(line)?.groupValues?.get(1)?.toInt() ?: continue
                break
            }
            return shown(w.toInt(), h.toInt(), rotation ?: return null)
        }
    }
}
