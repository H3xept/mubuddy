package com.leonardocascianelli.hidphone.ui

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.FiberManualRecord
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.filled.StopCircle
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.leonardocascianelli.hidphone.graph
import com.leonardocascianelli.hidphone.model.CapturePhase
import com.leonardocascianelli.hidphone.model.StatusSummary
import java.io.File
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** What only the activity can do: ask for a permission before it starts something. */
interface AppActions {
    /** Starts the run of the goal; the first run asks for the notifications that bring its question and its end. */
    fun startRun()

    /** Asks for the Bluetooth permission that the board link needs, once per launch, where the device has Bluetooth. */
    fun askBluetooth()

    /** Asks for the Bluetooth permission again; when Android no longer asks, opens the app's settings. */
    fun allowBluetooth()
}

val LocalAppActions = staticCompositionLocalOf<AppActions> { error("MainActivity provides the actions") }

/**
 * A screen over the tabs, with a back arrow: what a sheet or a pushed view is on iOS. The system back closes it.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FullScreen(
    title: String,
    onClose: () -> Unit,
    actions: @Composable RowScope.() -> Unit = {},
    content: @Composable (PaddingValues) -> Unit,
) {
    Dialog(
        onDismissRequest = onClose,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        // A dialog window keeps light status bar icons on a light screen unless told otherwise.
        val view = LocalView.current
        val dark = isSystemInDarkTheme()
        SideEffect {
            val window = (view.parent as? DialogWindowProvider)?.window ?: return@SideEffect
            WindowCompat.getInsetsController(window, view).apply {
                isAppearanceLightStatusBars = !dark
                isAppearanceLightNavigationBars = !dark
            }
        }
        Scaffold(
            topBar = {
                TopAppBar(
                    title = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                    navigationIcon = {
                        IconButton(onClick = onClose) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                        }
                    },
                    actions = actions,
                )
            },
            content = content,
        )
    }
}

/** A group of rows on a tinted card, with a title above and a note below, as a grouped list section on iOS. */
@Composable
fun Section(
    modifier: Modifier = Modifier,
    header: String? = null,
    footer: String? = null,
    footerColor: Color = Color.Unspecified,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
        if (header != null) {
            Text(
                header,
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(start = 16.dp, bottom = 8.dp),
            )
        }
        Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer) {
            Column(Modifier.fillMaxWidth(), content = content)
        }
        if (footer != null) {
            Text(
                footer,
                style = MaterialTheme.typography.bodySmall,
                color = if (footerColor == Color.Unspecified) MaterialTheme.colorScheme.onSurfaceVariant else footerColor,
                modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 6.dp),
            )
        }
    }
}

/** One row of a [Section]: a title, an optional line below it, an icon, and what stands at its end. */
@Composable
fun Item(
    headline: String,
    modifier: Modifier = Modifier,
    supporting: String? = null,
    icon: ImageVector? = null,
    iconTint: Color = Color.Unspecified,
    leading: (@Composable () -> Unit)? = null,
    enabled: Boolean = true,
    trailing: (@Composable () -> Unit)? = null,
    onClick: (() -> Unit)? = null,
) {
    val supportingContent: (@Composable () -> Unit)? = supporting?.let { { Text(it) } }
    val leadingContent: (@Composable () -> Unit)? = leading ?: icon?.let {
        {
            val tint = if (iconTint == Color.Unspecified) MaterialTheme.colorScheme.primary else iconTint
            // A row without an action fades as a whole below; a disabled action dims only its icon here.
            Icon(it, contentDescription = null, tint = if (enabled || onClick == null) tint else tint.copy(alpha = 0.38f))
        }
    }
    val colors = ListItemDefaults.colors(containerColor = Color.Transparent, disabledContainerColor = Color.Transparent)
    if (onClick != null) {
        ListItem(
            onClick = onClick,
            modifier = modifier,
            enabled = enabled,
            leadingContent = leadingContent,
            trailingContent = trailing,
            supportingContent = supportingContent,
            colors = colors,
        ) { Text(headline) }
    } else {
        ListItem(
            modifier = modifier.alpha(if (enabled) 1f else 0.4f),
            leadingContent = leadingContent,
            trailingContent = trailing,
            supportingContent = supportingContent,
            colors = colors,
        ) { Text(headline) }
    }
}

/** A row that shows its current [value] at the end and offers the [options] in a menu, as a menu picker on iOS. */
@Composable
fun <T> ChoiceItem(title: String, value: T, options: List<T>, label: (T) -> String, onSelect: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        Item(
            title,
            trailing = {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(label(value), color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Icon(Icons.Filled.ArrowDropDown, contentDescription = null)
                }
            },
            onClick = { open = true },
        )
        Box(Modifier.align(Alignment.BottomEnd)) {
            DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                options.forEach { option ->
                    DropdownMenuItem(
                        text = { Text(label(option)) },
                        onClick = {
                            open = false
                            onSelect(option)
                        },
                        trailingIcon = if (option == value) {
                            { Icon(Icons.Filled.Check, contentDescription = "Selected") }
                        } else {
                            null
                        },
                    )
                }
            }
        }
    }
}

/** The title of a status in its colour, as a capsule. */
@Composable
fun StatusBadge(status: StatusSummary) {
    val color = status.tone.color
    Text(
        status.title,
        style = MaterialTheme.typography.labelLarge,
        fontWeight = FontWeight.SemiBold,
        color = color,
        modifier = Modifier
            .background(color.copy(alpha = 0.15f), CircleShape)
            .padding(horizontal = 10.dp, vertical = 4.dp),
    )
}

/** What a status is about, its badge, and its detail below them. */
@Composable
fun StatusRow(name: String, icon: ImageVector, status: StatusSummary, modifier: Modifier = Modifier) {
    Column(
        modifier
            .semantics(mergeDescendants = true) {}
            .padding(horizontal = 16.dp, vertical = 12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(12.dp))
            Text(name, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            StatusBadge(status)
        }
        Spacer(Modifier.padding(top = 6.dp))
        Text(
            status.detail,
            style = MaterialTheme.typography.bodySmall.copy(fontFeatureSettings = "tnum"),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

/**
 * Ends the agent run, so that no further action reaches the phone. Then fails every queued board command and the one
 * in flight with `cancelled`, and makes the board release every button and key once its current gesture ends.
 */
@Composable
fun StopButton(modifier: Modifier = Modifier, enabled: Boolean = true, onPress: () -> Unit = {}) {
    val run = LocalContext.current.graph.run
    Button(
        onClick = {
            onPress()
            run.stop()
        },
        enabled = enabled,
        modifier = modifier,
        colors = ButtonDefaults.buttonColors(
            containerColor = MaterialTheme.colorScheme.error,
            contentColor = MaterialTheme.colorScheme.onError,
        ),
    ) {
        Icon(Icons.Filled.Stop, contentDescription = null, modifier = Modifier.size(ButtonDefaults.IconSize))
        Spacer(Modifier.width(ButtonDefaults.IconSpacing))
        Text("Stop")
    }
}

/**
 * Starts or stops the screen capture. The start goes through the system's consent dialog, which the activity shows
 * when the capture model asks for it.
 */
@Composable
fun CaptureButton(modifier: Modifier = Modifier) {
    val capture = LocalContext.current.graph.capture
    val phase by capture.phase.collectAsStateWithLifecycle()
    // A capture whose server refuses the app still runs: the remedy is to stop it.
    val runs = phase != CapturePhase.Stopped
    Button(
        onClick = { if (runs) capture.stop() else capture.requestConsent() },
        modifier = modifier.fillMaxWidth(),
        colors = if (runs) {
            ButtonDefaults.buttonColors(
                containerColor = MaterialTheme.colorScheme.error.copy(alpha = 0.12f),
                contentColor = MaterialTheme.colorScheme.error,
            )
        } else {
            ButtonDefaults.buttonColors()
        },
    ) {
        Icon(
            if (runs) Icons.Filled.StopCircle else Icons.Filled.FiberManualRecord,
            contentDescription = null,
            modifier = Modifier.size(ButtonDefaults.IconSize),
        )
        Spacer(Modifier.width(ButtonDefaults.IconSpacing))
        Text(if (runs) "Stop Capture" else "Start Capture")
    }
}

/** The centred message of an empty screen: an icon, a title, a line, and the actions below them. */
@Composable
fun EmptyState(
    icon: ImageVector,
    title: String,
    description: String,
    modifier: Modifier = Modifier,
    actions: @Composable ColumnScope.() -> Unit = {},
) {
    Column(
        modifier.fillMaxSize().padding(32.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(48.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(title, style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center)
        Text(
            description,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
        actions()
    }
}

/** Sends a file of the app's cache through the share sheet. The file provider lends it to the receiving app. */
object ShareFile {
    /** `cacheDir/exports`, the one directory that the file provider serves (`res/xml/file_paths.xml`). */
    fun exports(context: Context): File = File(context.cacheDir, "exports").apply { mkdirs() }

    fun send(context: Context, file: File, type: String, title: String) {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
        val send = Intent(Intent.ACTION_SEND)
            .setType(type)
            .putExtra(Intent.EXTRA_STREAM, uri)
            .putExtra(Intent.EXTRA_TITLE, title)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        // The share sheet shows the preview, and grants the read, from the clip.
        send.clipData = ClipData.newRawUri(title, uri)
        context.startActivity(Intent.createChooser(send, title))
    }
}

/** A JPEG decoded off the main thread; null when the bytes are not an image. */
suspend fun decodeJpeg(jpeg: ByteArray): Bitmap? = withContext(Dispatchers.Default) {
    BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)?.apply { prepareToDraw() }
}

/** `1 step`, `3 steps`. */
fun stepsText(count: Int): String = if (count == 1) "1 step" else "$count steps"

/** A duration in minutes and seconds: `12 s`, `1 min 5 s`. */
fun durationText(millis: Long): String {
    val seconds = (millis.coerceAtLeast(0) + 500) / 1000
    return if (seconds < 60) "$seconds s" else "${seconds / 60} min ${seconds % 60} s"
}

/** A number with at most [decimals] decimals and no trailing zeros: `5`, `0.5`. */
fun numberText(value: Double, decimals: Int = 1): String =
    String.format(Locale.ROOT, "%.${decimals}f", value).let { if ('.' in it) it.trimEnd('0').trimEnd('.') else it }
