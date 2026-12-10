package com.leonardocascianelli.hidphone.agentkit

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertSame

class ScreenshotTest {
    @Test
    fun fittedShrinksTheLongSide() {
        for ((size, fittedSize) in listOf((590 to 1280) to (472 to 1024), (2000 to 1000) to (1024 to 512))) {
            val fitted = makeScreenshot(size.first, size.second).fitted(1024, 0.6, AwtImageCodec)
            assertEquals(fittedSize, fitted.width to fitted.height)
            assertEquals(fittedSize, AwtImageCodec.size(fitted.jpeg))
        }
    }

    @Test
    fun fittedKeepsAScreenshotThatFits() {
        val screen = makeScreenshot(1024, 500)
        assertSame(screen, screen.fitted(1024, 0.6, AwtImageCodec))
    }

    @Test
    fun fittedRejectsBytesThatAreNoImage() {
        val error = assertFailsWith<PhoneError> {
            Screenshot("not an image".toByteArray(), 2000, 1000).fitted(1024, 0.6, AwtImageCodec)
        }
        assertEquals("the screenshot is not an image", error.message)
    }
}
