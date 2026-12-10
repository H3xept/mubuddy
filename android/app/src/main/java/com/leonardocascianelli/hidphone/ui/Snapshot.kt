package com.leonardocascianelli.hidphone.ui

import android.graphics.Bitmap
import android.widget.Toast
import androidx.compose.foundation.Image
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.leonardocascianelli.hidphone.framekit.FrameApiError
import com.leonardocascianelli.hidphone.graph
import java.io.File
import java.io.IOException
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** One frame from `/frame.jpg`: the JPEG bytes as the server sent them, which the share sheet gets, and its image. */
private class Snapshot(val jpeg: ByteArray, val image: Bitmap)

/** The Snapshot tool of the Status tab: it takes one frame when it opens, and shares it or takes another. */
@Composable
fun SnapshotScreen(onClose: () -> Unit) {
    val context = LocalContext.current
    val client = context.graph.capture.client
    val scope = rememberCoroutineScope()
    var snapshot by remember { mutableStateOf<Snapshot?>(null) }
    var failure by remember { mutableStateOf<String?>(null) }

    suspend fun take() {
        fun fail(reason: String) {
            snapshot = null
            failure = reason
        }
        try {
            val jpeg = client.frame()
            val image = decodeJpeg(jpeg) ?: return fail("The frame server sent ${jpeg.size} bytes that are not an image.")
            snapshot = Snapshot(jpeg, image)
            failure = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: FrameApiError) {
            fail("The frame server answered ${e.status}: ${e.message}")
        } catch (_: Exception) {
            fail("No capture runs. Start it on the Status tab.")
        }
    }

    fun share(shot: Snapshot) = scope.launch {
        try {
            val name = "HIDPhone-snapshot-" + SimpleDateFormat("yyyyMMdd-HHmmss", Locale.ROOT).format(Date()) + ".jpg"
            val file = withContext(Dispatchers.IO) { File(ShareFile.exports(context), name).apply { writeBytes(shot.jpeg) } }
            ShareFile.send(context, file, "image/jpeg", "Snapshot")
        } catch (e: IOException) {
            Toast.makeText(context, "No snapshot to share: ${e.message}", Toast.LENGTH_LONG).show()
        }
    }

    LaunchedEffect(Unit) { take() }
    FullScreen(
        "Snapshot",
        onClose,
        actions = {
            IconButton(onClick = { scope.launch { take() } }) {
                Icon(Icons.Filled.Refresh, contentDescription = "Take Another")
            }
            snapshot?.let { shot ->
                IconButton(onClick = { share(shot) }) { Icon(Icons.Filled.Share, contentDescription = "Share") }
            }
        },
    ) { padding ->
        val shot = snapshot
        val reason = failure
        when {
            shot != null -> Column(
                Modifier
                    .padding(padding)
                    .verticalScroll(rememberScrollState())
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                val shape = RoundedCornerShape(12.dp)
                val image = remember(shot) { shot.image.asImageBitmap() }
                Image(
                    image,
                    contentDescription = "The snapshot",
                    contentScale = ContentScale.FillBounds,
                    modifier = Modifier
                        .fillMaxWidth()
                        .aspectRatio(shot.image.width.toFloat() / shot.image.height)
                        .clip(shape)
                        .border(1.dp, MaterialTheme.colorScheme.outlineVariant, shape),
                )
                Text(
                    "While HIDPhone is in front, the frame shows HIDPhone.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            reason != null -> EmptyState(Icons.Filled.Warning, "No snapshot", reason, Modifier.padding(padding)) {
                Button(onClick = { scope.launch { take() } }) { Text("Try Again") }
            }
            else -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        }
    }
}
