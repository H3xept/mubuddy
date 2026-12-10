package com.leonardocascianelli.hidphone.boardkit

import kotlin.math.roundToInt

/**
 * A point in board units: 0 to 32767 across the screen as it shows now, in portrait or in landscape, from its
 * top-left corner (docs/protocol.md section 1, "Coordinates").
 */
data class BoardPoint(val x: Int, val y: Int) {
    companion object {
        const val MAX_UNIT = 32767

        /**
         * The point at fractions [fractionX] and [fractionY] of an upright picture of the screen, such as a frame
         * from the frame API, from the picture's top-left corner. A fraction outside 0..1 is clamped.
         */
        fun fromFractions(fractionX: Double, fractionY: Double): BoardPoint {
            fun units(fraction: Double) = (fraction.coerceIn(0.0, 1.0) * MAX_UNIT).roundToInt()
            return BoardPoint(units(fractionX), units(fractionY))
        }
    }
}
