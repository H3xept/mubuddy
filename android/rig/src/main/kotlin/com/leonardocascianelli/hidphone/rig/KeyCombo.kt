package com.leonardocascianelli.hidphone.rig

/**
 * A key combo of `key COMBO`, parsed as `keys_parse_combo()` in `firmware/src/keys.c`: modifiers and one key of the
 * HID keyboard page ([usage]), or a media key of the consumer page ([consumer]) with no modifier.
 */
data class KeyCombo(val modifiers: Int, val usage: Int, val consumer: Int = 0) {
    /**
     * The Android key codes of the combo for `input keycombination`: the left-hand modifiers in the order they go
     * down, then the key. Android's own key character map gives a combo its meaning: Alt+Escape is HOME and
     * Meta+Escape is BACK (checked on the API 35 emulator).
     */
    val keycodes: List<Int>
        get() {
            val key = if (consumer != 0) CONSUMER_KEYCODES.getValue(consumer) else KEYCODES.getValue(usage)
            return MODIFIER_KEYCODES.filter { modifiers and it.first != 0 }.map { it.second } + key
        }

    companion object {
        // The bits of the HID modifier byte.
        const val CTRL = 0x01
        const val SHIFT = 0x02
        const val ALT = 0x04
        const val CMD = 0x08

        private val MODIFIER_NAMES = mapOf("cmd" to CMD, "gui" to CMD, "ctrl" to CTRL, "alt" to ALT, "opt" to ALT, "shift" to SHIFT)

        private val NAMED_KEYS = mapOf(
            "return" to 0x28, "enter" to 0x28, "escape" to 0x29, "esc" to 0x29,
            "backspace" to 0x2A, "delete" to 0x2A, "tab" to 0x2B, "space" to 0x2C,
            "right" to 0x4F, "left" to 0x50, "down" to 0x51, "up" to 0x52,
            "home" to 0x4A, "end" to 0x4D, "pageup" to 0x4B, "pagedown" to 0x4E,
            "forwarddelete" to 0x4C,
        )

        private val CONSUMER_KEYS = mapOf(
            "volup" to 0xE9, "voldown" to 0xEA, "mute" to 0xE2, "playpause" to 0xCD,
            "next" to 0xB5, "prev" to 0xB6, "eject" to 0xB8,
        )

        /** `KeyEvent.KEYCODE_CTRL_LEFT`, `SHIFT_LEFT`, `ALT_LEFT` and `META_LEFT`, in the order they go down. */
        private val MODIFIER_KEYCODES = listOf(CTRL to 113, SHIFT to 59, ALT to 57, CMD to 117)

        /** `KeyEvent.KEYCODE_*` of each keyboard usage that [parse] can give. */
        private val KEYCODES: Map<Int, Int> = buildMap {
            for (i in 0 until 26) put(0x04 + i, 29 + i) // a..z: KEYCODE_A..KEYCODE_Z
            for (i in 0 until 9) put(0x1E + i, 8 + i) // 1..9: KEYCODE_1..KEYCODE_9
            put(0x27, 7) // 0
            put(0x28, 66) // ENTER
            put(0x29, 111) // ESCAPE
            put(0x2A, 67) // DEL (backspace)
            put(0x2B, 61) // TAB
            put(0x2C, 62) // SPACE
            put(0x2D, 69) // MINUS
            put(0x2E, 70) // EQUALS
            put(0x2F, 71) // LEFT_BRACKET
            put(0x30, 72) // RIGHT_BRACKET
            put(0x31, 73) // BACKSLASH
            put(0x33, 74) // SEMICOLON
            put(0x34, 75) // APOSTROPHE
            put(0x35, 68) // GRAVE
            put(0x36, 55) // COMMA
            put(0x37, 56) // PERIOD
            put(0x38, 76) // SLASH
            put(0x4A, 122) // MOVE_HOME
            put(0x4B, 92) // PAGE_UP
            put(0x4C, 112) // FORWARD_DEL
            put(0x4D, 123) // MOVE_END
            put(0x4E, 93) // PAGE_DOWN
            put(0x4F, 22) // DPAD_RIGHT
            put(0x50, 21) // DPAD_LEFT
            put(0x51, 20) // DPAD_DOWN
            put(0x52, 19) // DPAD_UP
        }

        /** `KeyEvent.KEYCODE_*` of each media key. */
        private val CONSUMER_KEYCODES = mapOf(
            0xE9 to 24, // VOLUME_UP
            0xEA to 25, // VOLUME_DOWN
            0xE2 to 164, // VOLUME_MUTE
            0xCD to 85, // MEDIA_PLAY_PAUSE
            0xB5 to 87, // MEDIA_NEXT
            0xB6 to 88, // MEDIA_PREVIOUS
            0xB8 to 129, // MEDIA_EJECT
        )

        /** Null for a combo the firmware rejects (`bad argument`). */
        fun parse(combo: String): KeyCombo? {
            var modifiers = 0
            var rest = combo
            while (true) {
                if (rest.isEmpty()) return null
                // A "+" that starts a word is the plus key, e.g. "cmd++".
                val plus = rest.indexOf('+', 1).takeIf { it >= 0 }
                val word = rest.substring(0, plus ?: rest.length).lowercase()
                val modifier = MODIFIER_NAMES[word]
                if (modifier != null) {
                    modifiers = modifiers or modifier
                } else if (plus != null) {
                    return null
                } else {
                    NAMED_KEYS[word]?.let { return KeyCombo(modifiers, it) }
                    // A media key takes no modifier.
                    CONSUMER_KEYS[word]?.let { return if (modifiers == 0) KeyCombo(0, 0, it) else null }
                    if (word.length == 1) {
                        // "cmd+A" is the a key: shift comes only from an explicit modifier, or from a shifted character.
                        val key = asciiKey(word[0]) ?: return null
                        return KeyCombo(if (key.shift) modifiers or SHIFT else modifiers, key.usage)
                    }
                    return null
                }
                // Modifiers alone are not a combo.
                if (plus == null) return null
                rest = rest.substring(plus + 1)
            }
        }
    }
}

/** The US-layout key of a character: its HID usage and whether it needs shift. */
data class AsciiKey(val shift: Boolean, val usage: Int)

/** The US-layout key of an ASCII character, as `keys_from_ascii()` in `firmware/src/keys.c`. Null: no key. */
fun asciiKey(c: Char): AsciiKey? {
    when (c) {
        in 'a'..'z' -> return AsciiKey(false, 0x04 + (c - 'a'))
        in 'A'..'Z' -> return AsciiKey(true, 0x04 + (c - 'A'))
        in '1'..'9' -> return AsciiKey(false, 0x1E + (c - '1'))
        '0' -> return AsciiKey(false, 0x27)
        ' ' -> return AsciiKey(false, 0x2C)
        '\n' -> return AsciiKey(false, 0x28)
        '\t' -> return AsciiKey(false, 0x2B)
    }
    UNSHIFTED_PUNCTUATION.indexOf(c).takeIf { it >= 0 }?.let { return AsciiKey(false, PUNCTUATION_USAGE[it]) }
    SHIFTED_PUNCTUATION.indexOf(c).takeIf { it >= 0 }?.let { return AsciiKey(true, PUNCTUATION_USAGE[it]) }
    SHIFTED_DIGITS.indexOf(c).takeIf { it >= 0 }?.let { return AsciiKey(true, if (it == 0) 0x27 else 0x1E + it - 1) }
    return null
}

private const val UNSHIFTED_PUNCTUATION = "-=[]\\;'`,./"
private const val SHIFTED_PUNCTUATION = "_+{}|:\"~<>?"
private val PUNCTUATION_USAGE = intArrayOf(0x2D, 0x2E, 0x2F, 0x30, 0x31, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38)
private const val SHIFTED_DIGITS = ")!@#$%^&*("
