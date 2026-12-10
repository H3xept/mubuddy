package com.leonardocascianelli.hidphone.rig

import com.leonardocascianelli.hidphone.boardkit.BoardPoint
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

    /** Board units follow the screen as it shows: X runs along the long edge in landscape. */
    @Test
    fun turnsWithTheRotation() {
        val output = { rotation: Int -> "Physical size: 1080x2400\n    mRotation=$rotation mDeferredRotationPauseCount=0" }
        assertEquals(Screen(1080, 2400), Screen.parse(output(0)))
        assertEquals(Screen(2400, 1080), Screen.parse(output(1)))
        assertEquals(Screen(1080, 2400), Screen.parse(output(2)))
        assertEquals(Screen(2400, 1080), Screen.parse(output(3)))
        assertEquals(Pixel(2399, 0), Screen.parse(output(1))!!.pixel(BoardPoint(32767, 0)))
        assertEquals(Pixel(0, 1079), Screen.parse(output(3))!!.pixel(BoardPoint(0, 32767)))
    }

    @Test
    fun anOverrideSizeWins() {
        val output = "Physical size: 1080x2400\nOverride size: 720x1600\n    mRotation=0 x"
        assertEquals(Screen(720, 1600), Screen.parse(output))
        assertEquals(null, Screen.parse("Physical size: 1080x2400"))
    }
}
