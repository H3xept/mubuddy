package com.leonardocascianelli.hidphone.platform

import android.content.Context
import android.content.Intent
import com.leonardocascianelli.hidphone.agentkit.AppLauncher
import com.leonardocascianelli.hidphone.agentkit.AppNames
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Opens the apps that the launcher shows, by name, and the home screen (docs/protocol.md section 3, "On Android").
 * The start from the background works while a screen capture runs: Android then grants `SYSTEM_ALERT_WINDOW`.
 */
class InstalledApps(context: Context) : AppLauncher {
    private val context = context.applicationContext

    override suspend fun open(name: String): String? {
        val match = withContext(Dispatchers.IO) {
            val manager = context.packageManager
            val apps = manager.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0)
                .map { it.loadLabel(manager).toString() to it }
            // Every entry stays a candidate: two apps with one label make a name ambiguous, and it opens neither.
            val label = AppNames.match(name, apps.map { it.first }) ?: return@withContext null
            apps.filter { it.first == label }.singleOrNull()
        } ?: return null
        val (label, app) = match
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
            .setClassName(app.activityInfo.packageName, app.activityInfo.name)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
        withContext(Dispatchers.Main) { context.startActivity(intent) }
        return label
    }

    override suspend fun home() {
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        withContext(Dispatchers.Main) { context.startActivity(intent) }
    }
}
