package com.leonardocascianelli.hidphone.agentkit

/**
 * One line of text that a [ScreenReader] found on a screenshot. [box] is left, top, right, bottom, 0..1000 on the
 * screenshot, top-left origin; [confidence] how sure the reader is of the text, 0..1.
 */
data class TextLine(val text: String, val box: List<Int>, val confidence: Double = 1.0)

/** Reads the text of a screenshot on the device, without a model request. The app's ML Kit reader is the real one;
 * tests script their own. */
interface ScreenReader {
    /** The lines of text, top to bottom. Throws [PhoneError] when the screenshot is not an image or cannot be read. */
    suspend fun lines(screen: Screenshot): List<TextLine>
}
