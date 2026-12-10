package com.leonardocascianelli.hidphone.rig

import com.leonardocascianelli.hidphone.boardkit.BoardPoint
import com.leonardocascianelli.hidphone.framekit.FrameOrientation
import kotlin.test.Test
import kotlin.test.assertEquals

class KeyComboTest {
    @Test
    fun parsesTheFirmwareNames() {
        val cases = listOf(
            "cmd+space" to KeyCombo(KeyCombo.CMD, 0x2C),
            "CMD+A" to KeyCombo(KeyCombo.CMD, 0x04),
            "cmd++" to KeyCombo(KeyCombo.CMD or KeyCombo.SHIFT, 0x2E),
            "shift+tab" to KeyCombo(KeyCombo.SHIFT, 0x2B),
            "return" to KeyCombo(0, 0x28),
            "ctrl+opt+delete" to KeyCombo(KeyCombo.CTRL or KeyCombo.ALT, 0x2A),
            "gui+v" to KeyCombo(KeyCombo.CMD, 0x19),
            "?" to KeyCombo(KeyCombo.SHIFT, 0x38),
            "1" to KeyCombo(0, 0x1E),
            ")" to KeyCombo(KeyCombo.SHIFT, 0x27),
            "volup" to KeyCombo(0, 0, 0xE9),
        )
        for ((combo, expected) in cases) assertEquals(expected, KeyCombo.parse(combo), combo)
    }

    /** The Android adaptations: `home` is Alt+Escape, `back` is Meta+Escape, paste is Ctrl+V. */
    @Test
    fun mapsCombosToAndroidKeyCodes() {
        val cases = listOf(
            "alt+escape" to "input keycombination 57 111",
            "cmd+escape" to "input keycombination 117 111",
            "ctrl+v" to "input keycombination 113 50",
            "cmd+shift+z" to "input keycombination 59 117 54",
            "?" to "input keycombination 59 76",
            "return" to "input keyevent 66",
            "backspace" to "input keyevent 67",
            "0" to "input keyevent 7",
            "9" to "input keyevent 16",
            "`" to "input keyevent 68",
            "up" to "input keyevent 19",
            "forwarddelete" to "input keyevent 112",
            "volup" to "input keyevent 24",
            "eject" to "input keyevent 129",
        )
        for ((combo, expected) in cases) assertEquals(expected, EmulatorBoard.keyCommand(KeyCombo.parse(combo)!!), combo)
    }

    @Test
    fun everyTypeableCharacterHasAnAndroidKey() {
        for (c in ' '..'~') {
            val key = asciiKey(c)!!
            KeyCombo(if (key.shift) KeyCombo.SHIFT else 0, key.usage).keycodes
        }
    }
}

class TypingTest {
    @Test
    fun typesTabsAndLineBreaksAsKeys() {
        assertEquals(Typing(listOf(TypeStep.Text("a"), TypeStep.Key(61), TypeStep.Text("b  ")), null), typingSteps("a\tb  "))
        assertEquals(
            listOf(TypeStep.Key(61), TypeStep.Key(61), TypeStep.Text("x"), TypeStep.Key(66)),
            typingSteps("\t\tx\n").steps,
        )
        assertEquals(listOf(TypeStep.Text("Hello, world! ~`\"'\\")), typingSteps("Hello, world! ~`\"'\\").steps)
    }

    /** `input text` reads `%s` as a space, so a `%` ends its run: `100%sure` must not lose its `s`. */
    @Test
    fun aPercentEndsTheRun() {
        assertEquals(listOf(TypeStep.Text("100%"), TypeStep.Text("sure")), typingSteps("100%sure").steps)
    }

    @Test
    fun quotesTheTextForTheDeviceShell() {
        assertEquals("input text 'hello%sworld'", inputTextCommand("hello world"))
        assertEquals("input text 'it'\\''s%s\$HOME;%s`ls`%s\"&|<>*'", inputTextCommand("it's \$HOME; `ls` \"&|<>*"))
        assertEquals("input text '-x'", inputTextCommand("-x"))
    }
}

class ScreenTest {
    @Test
    fun mapsUnitsToPixelsCornerToCorner() {
        val screen = Screen(1080, 2400)
        assertEquals(Pixel(0, 0), screen.pixel(BoardPoint(0, 0)))
        assertEquals(Pixel(1079, 2399), screen.pixel(BoardPoint(32767, 32767)))
        assertEquals(Pixel(540, 1200), screen.pixel(BoardPoint(16384, 16384)))
    }

    /** The size turns with the rotation: X runs along the long edge in landscape. */
    @Test
    fun turnsWithTheRotation() {
        assertEquals(Screen(1080, 2400, FrameOrientation.UP), Screen.parse(query(0)))
        assertEquals(Screen(2400, 1080, FrameOrientation.RIGHT), Screen.parse(query(1)))
        assertEquals(Screen(1080, 2400, FrameOrientation.DOWN), Screen.parse(query(2)))
        assertEquals(Screen(2400, 1080, FrameOrientation.LEFT), Screen.parse(query(3)))
    }

    /**
     * The touch build's units follow the phone's natural frame. Measured on the API 35 emulator through uhid and
     * hid-multitouch: natural units (8192, 24575) landed at these pixels of the screen as shown.
     */
    @Test
    fun naturalUnitsLandWhereTheEmulatorPutThem() {
        val point = BoardPoint(8192, 24575)
        assertEquals(Pixel(1799, 809), Screen.parse(query(1))!!.pixel(point))
        assertEquals(Pixel(600, 270), Screen.parse(query(3))!!.pixel(point))
        assertEquals(Pixel(809, 600), Screen.parse(query(2))!!.pixel(point))
    }

    /** The capture's virtual display can come first in the dump; its rotation is not the screen's. */
    @Test
    fun theRotationIsTheDefaultDisplays() {
        val output = "Physical size: 1080x2400\n" +
            "  Display: mDisplayId=20 rootTasks=0\n    mRotation=0 mDeferredRotationPauseCount=0\n" +
            "  Display: mDisplayId=0 (organized) rootTasks=4\n    mRotation=1 mDeferredRotationPauseCount=0\n"
        assertEquals(Screen(2400, 1080, FrameOrientation.RIGHT), Screen.parse(output))
        assertEquals(null, Screen.parse("Physical size: 1080x2400\n  Display: mDisplayId=20\n    mRotation=1 x"))
    }

    @Test
    fun anOverrideSizeWins() {
        val output = "Physical size: 1080x2400\nOverride size: 720x1600\n  Display: mDisplayId=0\n    mRotation=0 x"
        assertEquals(Screen(720, 1600), Screen.parse(output))
        assertEquals(null, Screen.parse("Physical size: 1080x2400"))
    }

    private fun query(rotation: Int) =
        "Physical size: 1080x2400\n  Display: mDisplayId=0 rootTasks=4\n    mRotation=$rotation mDeferredRotationPauseCount=0"
}
