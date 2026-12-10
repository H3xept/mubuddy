package com.leonardocascianelli.hidphone.capture

import android.content.Context
import android.content.Intent
import android.media.projection.MediaProjectionConfig
import android.media.projection.MediaProjectionManager
import android.os.Build
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Starts and stops the screen capture. The capture runs in [CaptureService], which serves the frames on
 * `127.0.0.1:8765` (and the LAN address with `lan: true`); the app reads them through `FrameClient`.
 */
object Capture {
    private val runningState = MutableStateFlow(false)
    private val errorState = MutableStateFlow<String?>(null)

    /** True from [start] until the service stopped. */
    val running: StateFlow<Boolean> = runningState.asStateFlow()

    /** Why the last capture ended early, or null. */
    val error: StateFlow<String?> = errorState.asStateFlow()

    /**
     * The system's consent dialog. Pass its result to [start]. On Android 14 and later the dialog offers the entire
     * screen only: the agent needs every app, not one.
     */
    fun consentIntent(context: Context): Intent {
        val manager = context.getSystemService(MediaProjectionManager::class.java)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            manager.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay())
        } else {
            manager.createScreenCaptureIntent()
        }
    }

    /** Starts [CaptureService] in the foreground with the consent dialog's result. Replaces a capture that runs. */
    fun start(context: Context, resultCode: Int, data: Intent) {
        errorState.value = null
        runningState.value = true
        context.startForegroundService(CaptureService.startIntent(context, resultCode, data))
    }

    fun stop(context: Context) {
        if (!context.stopService(Intent(context, CaptureService::class.java))) runningState.value = false
    }

    /** Called by [CaptureService] when it ends, with the reason when it ended early. */
    internal fun ended(error: String?) {
        if (error != null) errorState.value = error
        runningState.value = false
    }
}
