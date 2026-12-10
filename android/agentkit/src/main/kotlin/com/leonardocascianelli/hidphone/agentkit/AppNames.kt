package com.leonardocascianelli.hidphone.agentkit

import java.text.Normalizer
import java.util.Locale

/** Opens apps by name, and the home screen, without a board command (docs/protocol.md section 3, "On Android"). */
interface AppLauncher {
    /** Starts the app that [name] names among the launcher's apps; the label of the app it started, null when none
     * matches ([AppNames.match]). */
    suspend fun open(name: String): String?

    /** Starts the home screen without the board. Android can refuse the start, silently or with an exception; the
     * check after `home` then sends the board's key. */
    suspend fun home()
}

/**
 * Which launcher label an app name of the model means. The model writes the name it knows ("settings", "Play
 * Store", "Google Chrome"); the launcher shows its own label ("Settings", "Google Play Store", "Chrome").
 */
object AppNames {
    /** The fewest letters and digits of a name that may stand for a longer label, as in Spotlight's `sameApp`: a
     * shorter cut fits too many labels. */
    private const val MIN_PREFIX = 3

    /**
     * The label of [labels] that [name] names, or null. The first rule that gives an answer holds:
     * 1. The same text without regard to case and diacritics: "reglages" is "Réglages".
     * 2. The same letters and digits: "Wi-Fi" is "WiFi", "Youtube music" is "YouTube Music".
     * 3. One label holds the name's words in order, the last one perhaps cut: "Play Store" and "Play St" name
     *    "Google Play Store", "Sett" names "Settings".
     * 4. The name holds one label's words in order, with a word too many: "Settings app" names "Settings". When
     *    several labels fit, the one at the end of the name wins, because the specific word of a name comes last:
     *    "Google Chrome" names "Chrome", not "Google".
     * Rules 3 and 4 hold only when one label fits: an ambiguous name opens nothing, and the model learns that the
     * name is not installed.
     */
    fun match(name: String, labels: Collection<String>): String? {
        val spaced = spaced(name)
        labels.firstOrNull { spaced(it) == spaced }?.let { return it }
        val words = words(name)
        val letters = words.joinToString("")
        if (letters.isEmpty()) return null
        labels.firstOrNull { words(it).joinToString("") == letters }?.let { return it }
        val parted = labels.map { it to words(it) }
        if (letters.length >= MIN_PREFIX) {
            parted.filter { (_, label) -> holds(label, words, lastCut = true) }.singleOrNull()?.let { return it.first }
        }
        val inside = parted.filter { (_, label) -> holds(words, label) }
        return (inside.singleOrNull() ?: inside.filter { (_, label) -> words.takeLast(label.size) == label }
            .singleOrNull())?.first
    }

    /** [fold]ed, with each run of whitespace as one space. */
    private fun spaced(text: String): String = fold(text).trim().replace(whitespace, " ")

    /** The words of [text]: runs of letters and digits after [fold]. "Wi-Fi Calling" is "wi", "fi", "calling". */
    internal fun words(text: String): List<String> = fold(text).split(separators).filter { it.isNotEmpty() }

    /** True when [outer] holds [inner] as consecutive words; with [lastCut] the last of them may be a prefix. */
    private fun holds(outer: List<String>, inner: List<String>, lastCut: Boolean = false): Boolean {
        if (inner.isEmpty() || inner.size > outer.size) return false
        return (0..outer.size - inner.size).any { start ->
            inner.indices.all { i ->
                val word = outer[start + i]
                if (lastCut && i == inner.lastIndex) word.startsWith(inner[i]) else word == inner[i]
            }
        }
    }

    private val whitespace = Regex("\\s+")
    private val separators = Regex("[^\\p{L}\\p{N}]+")
}

/**
 * [text] without regard to case and diacritics, as Swift's `folding([.caseInsensitive, .diacriticInsensitive])`:
 * "Réglages" is "reglages", and full case folding makes "Straße" "strasse", as "STRASSE" is.
 */
internal fun fold(text: String): String =
    Normalizer.normalize(text, Normalizer.Form.NFD).replace(diacritics, "").uppercase(Locale.ROOT).lowercase(Locale.ROOT)

private val diacritics = Regex("\\p{Mn}+")
