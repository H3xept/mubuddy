package com.leonardocascianelli.hidphone.ui

import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Memory
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionOnScreen
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.leonardocascianelli.hidphone.boardkit.BoardError
import com.leonardocascianelli.hidphone.boardkit.BoardPoint
import com.leonardocascianelli.hidphone.framekit.FrameOrientation
import com.leonardocascianelli.hidphone.graph
import com.leonardocascianelli.hidphone.model.CapturePhase
import com.leonardocascianelli.hidphone.model.StatusSummary
import java.util.Locale
import kotlin.math.hypot
import kotlin.math.roundToLong
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.TimeSource
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * The debug screen of the closed loop: a tap on the preview makes the board tap the same point of the screen. It draws
 * the aim as a red cross and the board's touch as a green ring, and lists their distance in dp.
 */
@Composable
fun AimScreen(onClose: () -> Unit) {
    val graph = LocalContext.current.graph
    val activity = LocalActivity.current
    val density = LocalDensity.current.density
    val phase by graph.capture.phase.collectAsStateWithLifecycle()
    val link by graph.board.link.collectAsStateWithLifecycle()
    val status by graph.board.status.collectAsStateWithLifecycle()

    // A 5 s long press instead of a tap, to try Stop during a gesture.
    var hold by remember { mutableStateOf(false) }
    // The latest shot first.
    val shots = remember { mutableStateListOf<Shot>() }
    var note by remember { mutableStateOf<String?>(null) }
    var stoppedAt by remember { mutableStateOf<TimeSource.Monotonic.ValueTimeMark?>(null) }
    // Where this screen's top left lies on the display: the marks and the touches are in display pixels.
    var origin by remember { mutableStateOf(Offset.Zero) }

    fun update(id: Int, change: (Shot) -> Shot) {
        val index = shots.indexOfFirst { it.id == id }
        if (index >= 0) shots[index] = change(shots[index])
    }

    // On the app's scope, as a task on iOS: a command already sent finishes after the screen closes.
    fun fire(shot: Shot) = graph.scope.launch {
        val start = TimeSource.Monotonic.markNow()
        var reply = "ok"
        try {
            graph.board.session.send(shot.command)
        } catch (e: BoardError) {
            reply = e.message
            val stop = stoppedAt
            if (e == BoardError.Cancelled && stop != null && stop > start) reply += " ${milliseconds(stop.elapsedNow())} after Stop"
        }
        update(shot.id) { it.copy(reply = "$reply in ${milliseconds(start.elapsedNow())}") }
        // The touch lands before the reply comes back. A touch that never lands ends the wait after a moment.
        delay(500.milliseconds)
        update(shot.id) { it.copy(listening = false) }
    }

    fun aim(fractionX: Float, fractionY: Float, frameWidth: Int, frameHeight: Int) {
        val running = phase as? CapturePhase.Running ?: return
        val host = activity ?: return
        // The capture and the board's units span the whole display, not this window, which split screen makes smaller.
        val display = host.windowManager.maximumWindowMetrics.bounds
        // `/status` follows a rotation within a second. Until then the frame, the screen and the orientation disagree.
        // The display's own rotation also catches a half turn, which keeps every size.
        val orientation = running.status.orientation
        val shown = host.display?.rotation?.let(FrameOrientation::fromDisplayRotation)
        val sideways = orientation == FrameOrientation.LEFT || orientation == FrameOrientation.RIGHT
        if (shown != orientation || sideways != (frameWidth > frameHeight) ||
            sideways != (display.width() > display.height())
        ) {
            note = "The screen turned. Wait a second, then tap again."
            return
        }
        note = null
        // The touch build's units follow the phone's natural (portrait) frame.
        val target = BoardPoint.fromFractions(fractionX.toDouble(), fractionY.toDouble())
        val (x, y) = orientation.toNatural(target.x, target.y, BoardPoint.MAX_UNIT)
        val command = if (hold) "longpress $x $y 5000" else "tap $x $y"
        val shot = Shot(
            shots.size + 1, orientation, command,
            Offset(fractionX * display.width(), fractionY * display.height()),
        )
        shots.add(0, shot)
        fire(shot)
    }

    FullScreen(
        "Aim test",
        onClose,
        actions = { StopButton(Modifier.padding(end = 8.dp)) { stoppedAt = TimeSource.Monotonic.markNow() } },
    ) { padding ->
        Box(Modifier.fillMaxSize().onGloballyPositioned { origin = it.positionOnScreen() }) {
            BoxWithConstraints(Modifier.padding(padding).padding(16.dp)) {
                val info = @Composable { modifier: Modifier ->
                    Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                            listOf(false to "Tap", true to "Hold 5 s").forEachIndexed { index, (value, label) ->
                                SegmentedButton(
                                    selected = hold == value,
                                    onClick = { hold = value },
                                    shape = SegmentedButtonDefaults.itemShape(index, 2),
                                ) { Text(label) }
                            }
                        }
                        StatusRow("Board", Icons.Filled.Memory, StatusSummary.of(link, status))
                        Text(
                            note ?: "Tap the preview. The board taps the same point of this screen.",
                            style = MaterialTheme.typography.bodySmall,
                        )
                        LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            items(shots, key = { it.id }) {
                                Text(
                                    it.summary(density),
                                    style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                                )
                            }
                        }
                    }
                }
                if (maxWidth > maxHeight) {
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Box(Modifier.weight(1f).fillMaxHeight(), contentAlignment = Alignment.Center) {
                            LivePreview(onTap = ::aim)
                        }
                        info(Modifier.width(280.dp).fillMaxHeight())
                    }
                } else {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                            LivePreview(onTap = ::aim)
                        }
                        info(Modifier.fillMaxWidth().heightIn(max = 260.dp))
                    }
                }
            }
            // The newest shot: its aim and the touch that the board made.
            Canvas(Modifier.fillMaxSize()) {
                val shot = shots.firstOrNull() ?: return@Canvas
                val r = 14.dp.toPx()
                val line = 2.dp.toPx()
                val aim = shot.aim - origin
                drawLine(Color.Red, Offset(aim.x - r, aim.y), Offset(aim.x + r, aim.y), line)
                drawLine(Color.Red, Offset(aim.x, aim.y - r), Offset(aim.x, aim.y + r), line)
                shot.landed?.let { drawCircle(Color.Green, r, it - origin, style = Stroke(line)) }
            }
            // Only the newest shot can wait for its touch: the catcher covers the screen until the touch lands, so the
            // board's touch does not aim again.
            if (shots.firstOrNull()?.listening == true) {
                Box(
                    Modifier
                        .fillMaxSize()
                        .pointerInput(Unit) {
                            awaitEachGesture {
                                val down = awaitFirstDown(requireUnconsumed = false)
                                down.consume()
                                val shot = shots.firstOrNull()
                                if (shot != null && shot.listening) {
                                    shots[0] = shot.copy(landed = down.position + origin, listening = false)
                                }
                            }
                        },
                )
            }
        }
    }
}

/** One command from the aim screen and where its touch landed, in display pixels. */
private data class Shot(
    val id: Int,
    val orientation: FrameOrientation,
    val command: String,
    /** Where the board should touch. */
    val aim: Offset,
    /** Where the touch landed. */
    val landed: Offset? = null,
    val reply: String? = null,
    /** The next touch on the screen is the board's. */
    val listening: Boolean = true,
) {
    /** The line of the list; [density] turns pixels into dp. */
    fun summary(density: Float): String {
        fun point(at: Offset) = String.format(Locale.ROOT, "(%.1f, %.1f)", at.x / density, at.y / density)
        val touch = landed?.let {
            "landed ${point(it)} · ${String.format(Locale.ROOT, "%.1f", hypot(it.x - aim.x, it.y - aim.y) / density)} dp"
        } ?: if (listening) "waiting for the touch" else "no touch"
        return "#$id ${orientation.wire} · $command · aim ${point(aim)} · $touch · ${reply ?: "no reply yet"}"
    }
}

private fun milliseconds(duration: Duration): String = "${(duration.inWholeMicroseconds / 1000.0).roundToLong()} ms"
