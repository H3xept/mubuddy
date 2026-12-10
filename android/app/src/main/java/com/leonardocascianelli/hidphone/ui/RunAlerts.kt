package com.leonardocascianelli.hidphone.ui

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.NotificationsActive
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LifecycleResumeEffect

/** Whether the app has asked for the notification permission: Android tells only whether it holds it. */
object NotificationAsk {
    private const val KEY = "askedNotifications"

    /** True where the permission needs asking (Android 13 and later) and the app does not hold it. */
    fun needed(context: Context): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED

    fun asked(context: Context): Boolean = prefs(context).getBoolean(KEY, false)

    fun markAsked(context: Context) {
        prefs(context).edit().putBoolean(KEY, true).apply()
    }

    private fun prefs(context: Context) = context.getSharedPreferences("ui", Context.MODE_PRIVATE)
}

/**
 * Whether the user can learn about a run from outside the app: the run's ongoing notification, and the alerts for a
 * question and the end.
 */
@Composable
fun RunAlertsSection() {
    val context = LocalContext.current
    // Null until read. The user may change the switch in the Settings app and come back.
    var state by remember { mutableStateOf<String?>(null) }
    var good by remember { mutableStateOf(true) }
    LifecycleResumeEffect(Unit) {
        val enabled = NotificationManagerCompat.from(context).areNotificationsEnabled()
        state = when {
            enabled -> "On"
            NotificationAsk.needed(context) && !NotificationAsk.asked(context) -> "Asked at the first run"
            else -> "Off"
        }
        good = enabled || state != "Off"
        onPauseOrDispose {}
    }
    Section(
        header = "Run alerts",
        footer = "While the agent runs, a notification shows what it does. A question and the end of a run alert you " +
            "when HIDPhone is not in front.",
    ) {
        Item(
            "Notifications",
            trailing = {
                Text(state ?: "…", color = if (good) MaterialTheme.colorScheme.onSurfaceVariant else Tint.warn)
            },
        )
        Item("Open Notification Settings", icon = Icons.Filled.NotificationsActive) {
            context.startActivity(
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName),
            )
        }
    }
}
