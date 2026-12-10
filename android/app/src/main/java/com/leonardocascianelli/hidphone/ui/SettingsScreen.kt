package com.leonardocascianelli.hidphone.ui

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.PersistableBundle
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.leonardocascianelli.hidphone.agentkit.ControlMethod
import com.leonardocascianelli.hidphone.agentkit.ModelRole
import com.leonardocascianelli.hidphone.framekit.FrameServer
import com.leonardocascianelli.hidphone.framekit.LanAddress
import com.leonardocascianelli.hidphone.graph
import kotlin.math.roundToInt
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** The Settings tab: the control method and its models, the run alerts, the capture, and the LAN address. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen() {
    val context = LocalContext.current
    val graph = context.graph
    val agent = graph.settings
    val capture = graph.capture
    val method by agent.method.collectAsStateWithLifecycle()
    val models by agent.models.collectAsStateWithLifecycle()
    val config by capture.config.collectAsStateWithLifecycle()
    val configError by capture.configError.collectAsStateWithLifecycle()
    val phase by capture.phase.collectAsStateWithLifecycle()
    var editing by rememberSaveable { mutableStateOf<ModelRole?>(null) }
    // True for 2 s after Copy, as the button's confirmation.
    var copied by remember { mutableStateOf(false) }
    LaunchedEffect(copied) {
        if (!copied) return@LaunchedEffect
        delay(2.seconds)
        copied = false
    }
    // The address changes with the network; it is read again when the capture or the switch changes.
    val lanUrl by produceState<String?>(null, config.lan, phase::class) {
        value = withContext(Dispatchers.IO) {
            val address = LanAddress.ipv4() ?: return@withContext null
            val token = capture.client.token ?: return@withContext null
            "http://$address:${FrameServer.DEFAULT_PORT}/stream?t=$token"
        }
    }

    Scaffold(topBar = { TopAppBar(title = { Text("Settings") }) }) { padding ->
        Column(
            Modifier
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(vertical = 8.dp),
        ) {
            Section(header = "Agent") {
                ControlMethod.entries.forEach { entry ->
                    Item(
                        entry.title,
                        supporting = entry.summary,
                        leading = { RadioButton(selected = entry == method, onClick = null) },
                        modifier = Modifier.selectable(
                            selected = entry == method,
                            role = Role.RadioButton,
                            onClick = { agent.setMethod(entry) },
                        ),
                    )
                }
            }
            Section(header = "Models", footer = "Keys stay on this phone, encrypted with a key of the Android Keystore.") {
                val missing = models.missing(method.needs)
                method.needs.forEach { role ->
                    val ready = role !in missing
                    Item(
                        role.title,
                        trailing = {
                            Text(
                                if (ready) models[role].model else "Not set up",
                                color = if (ready) MaterialTheme.colorScheme.onSurfaceVariant else Tint.warn,
                            )
                        },
                    ) { editing = role }
                }
            }
            RunAlertsSection()
            Section(
                header = "Capture",
                footer = "A change applies from the next frame. The settings stay for later captures.",
            ) {
                ChoiceItem("Frame rate cap", config.fpsCap, listOf(1.0, 2.0, 5.0, 10.0, 15.0, 30.0), { "${numberText(it)} fps" }) {
                    capture.setConfig(config.copy(fpsCap = it))
                }
                ChoiceItem("Long side", config.maxEdge, listOf(640, 960, 1280, 1920, 2560), { "$it px" }) {
                    capture.setConfig(config.copy(maxEdge = it))
                }
                ChoiceItem("JPEG quality", config.quality, listOf(0.3, 0.5, 0.7, 0.9), { "${(it * 100).roundToInt()}%" }) {
                    capture.setConfig(config.copy(quality = it))
                }
            }
            Section(
                header = "Network",
                footer = "The address holds the access token. Anyone on the network who has it can watch the screen.",
            ) {
                Item(
                    "Serve on LAN",
                    trailing = { Switch(checked = config.lan, onCheckedChange = null) },
                    modifier = Modifier.selectable(
                        selected = config.lan,
                        role = Role.Switch,
                        onClick = { capture.setConfig(config.copy(lan = !config.lan)) },
                    ),
                )
                configError?.let { Item(it, icon = Icons.Filled.Warning, iconTint = Tint.bad) }
                val url = lanUrl
                if (config.lan && url != null) {
                    SelectionContainer {
                        Text(
                            url,
                            style = MaterialTheme.typography.bodySmall,
                            fontFamily = FontFamily.Monospace,
                            modifier = Modifier.padding(horizontal = 16.dp),
                        )
                    }
                    OutlinedButton(
                        onClick = {
                            copy(context, url)
                            copied = true
                        },
                        modifier = Modifier.padding(16.dp),
                    ) {
                        Icon(
                            if (copied) Icons.Filled.Check else Icons.Filled.ContentCopy,
                            contentDescription = null,
                            modifier = Modifier.size(ButtonDefaults.IconSize),
                        )
                        Spacer(Modifier.width(ButtonDefaults.IconSpacing))
                        Text(if (copied) "Copied" else "Copy Address")
                    }
                }
            }
        }
    }

    editing?.let { EndpointEditor(it) { editing = null } }
}

/** Copies the address; it holds the token, so Android 13 and later hide it from the clipboard's preview. */
private fun copy(context: Context, text: String) {
    val clip = ClipData.newPlainText("Frame address", text)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        clip.description.extras = PersistableBundle().apply { putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true) }
    }
    context.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
}
