package com.leonardocascianelli.hidphone

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.CompositionLocalProvider
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import com.leonardocascianelli.hidphone.platform.Device
import com.leonardocascianelli.hidphone.ui.AppActions
import com.leonardocascianelli.hidphone.ui.HIDPhoneTheme
import com.leonardocascianelli.hidphone.ui.LocalAppActions
import com.leonardocascianelli.hidphone.ui.MainScreen
import com.leonardocascianelli.hidphone.ui.NotificationAsk
import kotlinx.coroutines.launch

/**
 * The app's one activity: the three tabs, and what only an activity can do for the models: the capture's consent
 * dialog, the runtime permissions, the screen that stays on during a run, and the frame server's status while the app
 * is in front.
 */
class MainActivity : ComponentActivity(), AppActions {
    /** The system's consent dialog of the screen capture; its answer starts the capture or nothing. */
    private val consent = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        graph.capture.onConsent(it.resultCode, it.data)
    }

    /** Asked before the first run; the run starts after the answer, whatever it is, so no dialog lies over its screen. */
    private val notifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        graph.run.start()
    }

    private val bluetooth = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) {
            graph.board.refresh()
        } else if (openSettingsOnRefusal && !shouldShowRequestPermissionRationale(Manifest.permission.BLUETOOTH_CONNECT)) {
            // Android no longer shows the dialog: only the app's settings can grant it.
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
        }
        openSettingsOnRefusal = false
    }

    /** True while the Bluetooth request came from the user's tap on Allow Bluetooth. */
    private var openSettingsOnRefusal = false

    /** The Status tab asks once per launch, so that a refusal does not bring the dialog back at each visit. */
    private var askedBluetooth = false

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        val graph = graph
        DebugIntents.handle(intent, graph)
        lifecycleScope.launch {
            // Reads /status only while the app is in front.
            repeatOnLifecycle(Lifecycle.State.RESUMED) { graph.capture.poll() }
        }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                graph.capture.consentRequests.collect { consent.launch(graph.capture.consentIntent()) }
            }
        }
        lifecycleScope.launch {
            // The phone does not lock during a run: a lock would end the capture that the agent sees through.
            graph.run.isActive.collect { active ->
                if (active) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
        }
        setContent {
            HIDPhoneTheme {
                CompositionLocalProvider(LocalAppActions provides this) { MainScreen() }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        DebugIntents.handle(intent, graph)
    }

    override fun startRun() {
        if (NotificationAsk.needed(this) && !NotificationAsk.asked(this)) {
            NotificationAsk.markAsked(this)
            notifications.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            graph.run.start()
        }
    }

    override fun askBluetooth() {
        if (askedBluetooth || Device.isEmulator || hasBluetooth()) return
        askedBluetooth = true
        bluetooth.launch(Manifest.permission.BLUETOOTH_CONNECT)
    }

    override fun allowBluetooth() {
        if (hasBluetooth()) {
            graph.board.refresh()
            return
        }
        openSettingsOnRefusal = true
        bluetooth.launch(Manifest.permission.BLUETOOTH_CONNECT)
    }

    private fun hasBluetooth(): Boolean =
        checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
}
