package com.leonardocascianelli.hidphone.agentkit

import java.io.ByteArrayInputStream
import javax.imageio.ImageIO
import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

class SameScreenTest {
    private val codec = AwtImageCodec

    /** A band over 3 % of a light screen differs by 0.024, the most that HIDPhone in front gave on the phone. */
    @Test
    fun aScreenThatRedrewASmallPartIsTheSameScreen() {
        assertTrue(SameScreen.holds(makeScreen(0.8), makeScreen(0.8, band = 0.03), codec))
    }

    /** A band over 15 % differs by 0.12; the smallest change of app on the phone gave 0.11. */
    @Test
    fun aScreenThatChangedOverASeventhIsAnotherScreen() {
        assertFalse(SameScreen.holds(makeScreen(0.8), makeScreen(0.8, band = 0.15), codec))
    }

    @Test
    fun theDifferenceIsTheMeanDistanceOfThePixels() {
        val difference = assertNotNull(SameScreen.difference(makeScreen(1.0), makeScreen(1.0, band = 0.5), codec))
        assertTrue(abs(difference - 0.5) < 0.02, "$difference")
    }

    @Test
    fun dataThatIsNoImageIsNotTheSameScreen() {
        val noImage = "jpeg-1".toByteArray()
        assertFalse(SameScreen.holds(makeScreen(0.8), noImage, codec))
        assertFalse(SameScreen.holds(noImage, noImage, codec))
    }

    /** A dot that moves its cell by 11 levels, as a text cursor blink on the phone (6 to 12), counts. */
    @Test
    fun aChangeOfOneCellCounts() {
        val field = thumbnail(makeCellScreen())
        val changed = thumbnail(makeCellScreen(cells = listOf(12 to 20), ink = 0.4))
        assertEquals(1, SameScreen.changedCells(field, changed))
    }

    /** The cells around the mouse pointer do not count: every tap moves it. */
    @Test
    fun aChangeInASpotDoesNotCount() {
        val field = thumbnail(makeCellScreen())
        val changed = thumbnail(makeCellScreen(cells = listOf(12 to 20, 13 to 21), ink = 0.4))
        // The point (400, 640) lies in cell (12, 20); its spot holds (11...13, 19...21).
        assertEquals(0, SameScreen.changedCells(field, changed, listOf(SameScreen.Spot(400, 640))))
        assertEquals(2, SameScreen.changedCells(field, changed, listOf(SameScreen.Spot(500, 640))))
    }

    /** The capture encodes the same screen again; that must not count as a change. */
    @Test
    fun aScreenEncodedAgainHasNoChangedCell() {
        val screen = makeCellScreen(cells = listOf(3 to 4, 20 to 9, 7 to 25, 28 to 30), quality = 0.8)
        val again = AwtImageCodec.encode(ImageIO.read(ByteArrayInputStream(screen)), 0.5).jpeg
        assertEquals(0, SameScreen.changedCells(thumbnail(screen), thumbnail(again)))
    }

    /** The status bar changes by itself, by 6 to 9 levels on the phone: the clock's minute, the signal bars. */
    @Test
    fun aChangeInTheTopTwoRowsDoesNotCount() {
        val field = thumbnail(makeCellScreen())
        val statusBar = thumbnail(makeCellScreen(cells = (0 until 32).flatMap { listOf(it to 0, it to 1) }, ink = 0.45))
        assertEquals(0, SameScreen.changedCells(field, statusBar))
    }

    private fun thumbnail(jpeg: ByteArray) = assertNotNull(SameScreen.Thumbnail.of(jpeg, codec))
}
