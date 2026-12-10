package com.leonardocascianelli.hidphone.rig

/** One step of a `type` on the emulator: a run for `input text`, or one key that `input text` cannot send. */
sealed interface TypeStep {
    data class Text(val text: String) : TypeStep

    /** An Android key code for `input keyevent`. */
    data class Key(val keycode: Int) : TypeStep
}

/** The steps of a `type` and the board's error when a byte with no US key stopped it; the steps before it still run. */
data class Typing(val steps: List<TypeStep>, val failure: CommandFailure?)

/**
 * The steps that type [text] as the board does: every byte up to the first one with no US key. A tab and a line
 * break are key presses (`KEYCODE_TAB`, `KEYCODE_ENTER`), and a run ends after each `%`, because `input text` reads
 * `%s` as a space.
 */
fun typingSteps(text: String): Typing {
    val typeable = text.indexOfFirst { asciiKey(it) == null }.let { if (it < 0) text.length else it }
    val steps = mutableListOf<TypeStep>()
    val run = StringBuilder()
    fun flush() {
        if (run.isNotEmpty()) steps += TypeStep.Text(run.toString())
        run.clear()
    }
    for (c in text.substring(0, typeable)) {
        when (c) {
            '\t' -> { flush(); steps += TypeStep.Key(KEYCODE_TAB) }
            '\n' -> { flush(); steps += TypeStep.Key(KEYCODE_ENTER) }
            '%' -> { run.append(c); flush() }
            else -> run.append(c)
        }
    }
    flush()
    // Every typeable character is one byte, so the count of characters is the count of bytes.
    val total = text.toByteArray().size
    return Typing(steps, if (typeable < text.length) CommandFailure.typed(typeable, total) else null)
}

/**
 * The `input text` command line that types [run] in the device's shell: each space as `%s`, which `input text`
 * turns back into a space, and the whole argument in single quotes, so that no shell character keeps its meaning.
 */
fun inputTextCommand(run: String): String = "input text " + shellQuote(run.replace(" ", "%s"))

/** [text] as one word of the device's shell (mksh): in single quotes, each `'` as `'\''`. */
fun shellQuote(text: String): String = "'" + text.replace("'", "'\\''") + "'"

private const val KEYCODE_TAB = 61
private const val KEYCODE_ENTER = 66

/** [text] as one word of the device's shell: as it is when no character in it has a meaning there, else quoted. */
fun shellWord(text: String): String = if (PLAIN_WORD.matches(text)) text else shellQuote(text)

private val PLAIN_WORD = Regex("[A-Za-z0-9_./:=@%+,-]+")
