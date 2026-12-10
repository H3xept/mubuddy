package com.leonardocascianelli.hidphone.agentkit

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class AppNamesTest {
    private val labels = listOf("Settings", "Chrome", "Google", "Google Play Store", "Clock", "YouTube Music", "Réglages")

    private fun match(name: String) = AppNames.match(name, labels)

    @Test
    fun theSameNameWithoutCaseOrDiacriticsWins() {
        assertEquals("Settings", match("settings"))
        assertEquals("Clock", match(" CLOCK "))
        assertEquals("Réglages", match("reglages"))
        assertEquals("Google", match("Google"))
    }

    @Test
    fun theSameLettersAndDigitsMatch() {
        assertEquals("YouTube Music", match("Youtube-Music"))
        assertEquals("YouTube Music", match("youtubemusic"))
    }

    @Test
    fun aLabelThatHoldsTheNameMatchesWhenItIsTheOnlyOne() {
        assertEquals("Google Play Store", match("Play Store"))
        assertEquals("Google Play Store", match("play st"))
        assertEquals("Settings", match("Sett"))
    }

    @Test
    fun aNameWithAWordTooManyMatchesItsLabel() {
        assertEquals("Settings", match("Settings app"))
        assertEquals("Chrome", match("Google Chrome"))
        assertEquals("Clock", match("Clock app"))
    }

    /** A one-letter label is a whole word too: the app X. */
    @Test
    fun aShortLabelMatchesAsAWholeWord() {
        assertEquals("X", AppNames.match("X app", listOf("X", "Clock")))
        assertEquals(null, AppNames.match("Xylophone", listOf("X")))
    }

    /** Full case folding, as Swift's case-insensitive folding: "STRASSE" is "Straße". The `find` rule folds alike. */
    @Test
    fun foldingIgnoresCaseFullyAndDiacritics() {
        assertEquals("Straße", AppNames.match("STRASSE", listOf("Straße", "Clock")))
        assertEquals("Réglages", AppNames.match("RÉGLAGES", listOf("Réglages")))
        assertTrue(ChatDecider.line("Straße 5", "STRASSE"))
        assertTrue(ChatDecider.line("Not available", "AVAILABLÉ"))
    }

    /** An ambiguous or unknown name opens nothing: the model learns that no such app is installed. */
    @Test
    fun anAmbiguousOrUnknownNameMatchesNothing() {
        assertEquals(null, match("Goog"))
        assertEquals(null, match("Camera"))
        assertEquals(null, match("C"))
        assertEquals(null, match("-"))
        assertEquals(null, AppNames.match("Settings", emptyList()))
    }

    @Test
    fun knownAppsKeepEachNameOnceAndForgetAnAppThatIsGone() {
        val saved = mutableListOf<List<String>>()
        val apps = KnownApps(listOf("Maps", "x".repeat(41)), save = { saved += it })

        apps.found("maps")
        apps.absent("Spotify")
        apps.found("Spotify")
        apps.absent("MAPS")

        assertEquals(AppList(installed = listOf("Spotify"), missing = listOf("MAPS")), apps.list)
        assertEquals(listOf(listOf("Maps", "Spotify"), listOf("Spotify")), saved)
    }
}
