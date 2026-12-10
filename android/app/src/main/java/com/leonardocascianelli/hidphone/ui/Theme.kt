package com.leonardocascianelli.hidphone.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import com.leonardocascianelli.hidphone.model.StatusSummary

/** Material 3 with the wallpaper's colours: every supported Android (12 and later) has dynamic colour. */
@Composable
fun HIDPhoneTheme(content: @Composable () -> Unit) {
    val context = LocalContext.current
    val scheme = if (isSystemInDarkTheme()) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
    MaterialTheme(colorScheme = scheme, content = content)
}

/** The colours of a state, which the dynamic scheme does not have: green for good, orange for a warning. */
object Tint {
    val good: Color
        @Composable @ReadOnlyComposable
        get() = if (isSystemInDarkTheme()) Color(0xFF6DD58C) else Color(0xFF1E8E3E)

    val warn: Color
        @Composable @ReadOnlyComposable
        get() = if (isSystemInDarkTheme()) Color(0xFFFFB866) else Color(0xFFD56E00)

    val info: Color
        @Composable @ReadOnlyComposable
        get() = if (isSystemInDarkTheme()) Color(0xFF8AB4F8) else Color(0xFF1A73E8)

    val bad: Color
        @Composable @ReadOnlyComposable
        get() = MaterialTheme.colorScheme.error

    val neutral: Color
        @Composable @ReadOnlyComposable
        get() = MaterialTheme.colorScheme.onSurfaceVariant
}

val StatusSummary.Tone.color: Color
    @Composable @ReadOnlyComposable
    get() = when (this) {
        StatusSummary.Tone.GOOD -> Tint.good
        StatusSummary.Tone.WARN -> Tint.warn
        StatusSummary.Tone.BAD -> Tint.bad
        StatusSummary.Tone.NEUTRAL -> Tint.neutral
    }
