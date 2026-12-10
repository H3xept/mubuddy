package com.leonardocascianelli.hidphone.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bluetooth
import androidx.compose.material.icons.filled.FiberManualRecord
import androidx.compose.material.icons.filled.GpsFixed
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Memory
import androidx.compose.material.icons.filled.PhotoCamera
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.leonardocascianelli.hidphone.boardkit.LinkState
import com.leonardocascianelli.hidphone.graph
import com.leonardocascianelli.hidphone.model.CapturePhase
import com.leonardocascianelli.hidphone.model.StatusSummary

/**
 * The Status tab: the capture and the board, each with its state and its control, the live preview, and the two tools
 * that check them.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun StatusScreen() {
    val graph = LocalContext.current.graph
    val actions = LocalAppActions.current
    val phase by graph.capture.phase.collectAsStateWithLifecycle()
    val captureError by graph.capture.captureError.collectAsStateWithLifecycle()
    val link by graph.board.link.collectAsStateWithLifecycle()
    val status by graph.board.status.collectAsStateWithLifecycle()
    val firmware by graph.board.firmware.collectAsStateWithLifecycle()
    val running = phase is CapturePhase.Running
    var details by rememberSaveable { mutableStateOf(false) }
    var snapshot by rememberSaveable { mutableStateOf(false) }
    var aiming by rememberSaveable { mutableStateOf(false) }

    // The board link needs the Bluetooth permission; this tab is where its state shows.
    LaunchedEffect(Unit) { actions.askBluetooth() }

    Scaffold(topBar = { TopAppBar(title = { Text("Status") }) }) { padding ->
        Column(
            Modifier
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(vertical = 8.dp),
        ) {
            Section(
                footer = "The agent sees the phone through the screen capture. Locking the phone can end the capture.",
            ) {
                StatusRow("Screen", Icons.Filled.FiberManualRecord, StatusSummary.of(phase))
                // Why the last capture ended early, while none runs.
                captureError?.takeIf { phase == CapturePhase.Stopped }?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.bodySmall,
                        color = Tint.warn,
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }
                CaptureButton(Modifier.padding(16.dp))
            }
            Section(footer = "Stop cancels the board's commands and releases every button and key.") {
                StatusRow("Board", Icons.Filled.Memory, StatusSummary.of(link, status))
                if (link == LinkState.Unauthorized) {
                    OutlinedButton(
                        onClick = actions::allowBluetooth,
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp),
                    ) {
                        Icon(Icons.Filled.Bluetooth, contentDescription = null)
                        Text("Allow Bluetooth", Modifier.padding(start = 8.dp))
                    }
                }
                status?.let { board ->
                    Item(
                        "Details",
                        trailing = {
                            Icon(
                                if (details) Icons.Filled.KeyboardArrowUp else Icons.Filled.KeyboardArrowDown,
                                contentDescription = null,
                            )
                        },
                        onClick = { details = !details },
                    )
                    AnimatedVisibility(details) {
                        Column {
                            Value("Firmware", firmware ?: "Not read")
                            Value("Bonds", board.bonds.toString())
                            Value("Pairing window", if (board.pairingOpen) "Open" else "Closed")
                            Value("Button", if (board.buttonHeld) "Held" else "Not held")
                        }
                    }
                }
                StopButton(
                    Modifier
                        .fillMaxWidth()
                        .padding(16.dp),
                )
            }
            Section(
                header = "Preview",
                footer = "Protected content, such as DRM video and secure screens, shows black. That is expected.",
            ) {
                LivePreview(
                    Modifier
                        .padding(16.dp)
                        .heightIn(max = 340.dp)
                        .align(Alignment.CenterHorizontally),
                )
            }
            Section(
                header = "Tools",
                footer = if (running) {
                    "Snapshot shares one frame. Aim test: a tap on the preview makes the board tap the same point."
                } else {
                    "Both tools need the capture."
                },
            ) {
                Item("Snapshot", icon = Icons.Filled.PhotoCamera, enabled = running) { snapshot = true }
                Item("Aim test", icon = Icons.Filled.GpsFixed, enabled = running) { aiming = true }
            }
        }
    }

    if (snapshot) SnapshotScreen { snapshot = false }
    if (aiming) AimScreen { aiming = false }
}

/** A name and its value on one row. */
@Composable
private fun Value(name: String, value: String) {
    Item(
        name,
        trailing = { Text(value, color = MaterialTheme.colorScheme.onSurfaceVariant) },
    )
}
