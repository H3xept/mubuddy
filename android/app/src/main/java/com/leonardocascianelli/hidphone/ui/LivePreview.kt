package com.leonardocascianelli.hidphone.ui

import android.graphics.Bitmap
import androidx.compose.foundation.Image
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CropFree
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.leonardocascianelli.hidphone.graph
import com.leonardocascianelli.hidphone.model.CapturePhase
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

/**
 * The frames of `/stream`. Each frame is drawn at its own size, so a rotation of the captured screen needs no handling.
 * [onTap] gets a tapped point as fractions of the frame, and the frame's size in pixels.
 */
@Composable
fun LivePreview(
    modifier: Modifier = Modifier,
    onTap: ((fractionX: Float, fractionY: Float, width: Int, height: Int) -> Unit)? = null,
) {
    val capture = LocalContext.current.graph.capture
    val phase by capture.phase.collectAsStateWithLifecycle()
    val running = phase is CapturePhase.Running
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var frame by remember { mutableStateOf<Bitmap?>(null) }
    LaunchedEffect(running) {
        if (!running) {
            frame = null
            return@LaunchedEffect
        }
        // The stream stays open only while the user can see it.
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (true) {
                try {
                    // 30 is the highest rate the server offers: the preview shows every frame the capture keeps.
                    capture.client.stream(fps = 30).collect { jpeg -> decodeJpeg(jpeg)?.let { frame = it } }
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    // `CaptureModel.poll` notices within 1 s that the capture ended, and `running` then ends this loop.
                }
                delay(1.seconds)
            }
        }
    }

    val shown = frame
    if (shown == null) {
        EmptyState(Icons.Filled.CropFree, "No preview", "The screen shows here while the capture runs.", modifier)
        return
    }
    val tap by rememberUpdatedState(onTap)
    val bitmap = remember(shown) { shown.asImageBitmap() }
    val shape = RoundedCornerShape(10.dp)
    Image(
        bitmap,
        contentDescription = "Preview of the screen",
        contentScale = ContentScale.FillBounds,
        modifier = modifier
            .aspectRatio(shown.width.toFloat() / shown.height, matchHeightConstraintsFirst = true)
            .clip(shape)
            .border(1.dp, MaterialTheme.colorScheme.outlineVariant, shape)
            .pointerInput(shown.width, shown.height) {
                detectTapGestures { at ->
                    tap?.invoke(at.x / size.width, at.y / size.height, shown.width, shown.height)
                }
            },
    )
}
