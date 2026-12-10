package com.leonardocascianelli.hidphone.ui

import android.graphics.Bitmap
import androidx.compose.foundation.Image
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.leonardocascianelli.hidphone.agentkit.ActionPlanner
import com.leonardocascianelli.hidphone.agentkit.ActionResult
import com.leonardocascianelli.hidphone.agentkit.AgentAction
import com.leonardocascianelli.hidphone.agentkit.ControlMethod
import com.leonardocascianelli.hidphone.agentkit.StepDecision
import com.leonardocascianelli.hidphone.agentkit.StepRecord
import com.leonardocascianelli.hidphone.run.RunStep
import kotlin.math.max
import kotlin.math.min

/**
 * The marks of a step, as fractions of the screenshot: the Jev box, and the touch, which ends at [end] and for a
 * drag starts at [start].
 */
internal data class Marks(val box: Rect? = null, val start: Offset? = null, val end: Offset? = null)

/** A result line under a step, and whether it is the user's answer rather than a setback. */
internal class Note(val text: String, val isAnswer: Boolean)

internal val StepRecord.title: String
    get() = when (val d = decision) {
        is StepDecision.Act -> d.decision.title
        is StepDecision.Skip -> "No action"
    }

/** The reason of an action; the cause of a skip. */
internal val StepRecord.detail: String?
    get() = when (val d = decision) {
        is StepDecision.Act -> d.decision.reason?.let(::sentence)
        is StepDecision.Skip -> sentence(result)
    }

/**
 * The result, when the user needs to see it: not for a skip, which [detail] explains, nor for `ok`, nor for `done` and
 * `give_up`, whose text the end of the run shows.
 */
internal val StepRecord.note: Note?
    get() {
        val decision = (decision as? StepDecision.Act)?.decision ?: return null
        if (result == ActionResult.Ok.text) return null
        return when (decision.action) {
            is AgentAction.Done, is AgentAction.GiveUp -> null
            is AgentAction.AskUser -> Note(sentence(result), isAnswer = true)
            else -> Note(sentence(result), isAnswer = false)
        }
    }

internal val StepRecord.marks: Marks
    get() {
        val decision = (decision as? StepDecision.Act)?.decision ?: return Marks()
        fun unit(x: Int, y: Int) = Offset(x / 1000f, y / 1000f)
        val box = decision.grounding?.box?.takeIf { it.size == 4 }?.let { (x1, y1, x2, y2) ->
            Rect(unit(min(x1, x2), min(y1, y2)), unit(max(x1, x2), max(y1, y2)))
        }
        val action = (decision.action as? AgentAction.Swipe)?.let { ActionPlanner.drag(it.direction) } ?: decision.action
        return when (action) {
            is AgentAction.Tap -> Marks(box, end = unit(action.x, action.y))
            is AgentAction.Longpress -> Marks(box, end = unit(action.x, action.y))
            is AgentAction.Drag -> Marks(box, unit(action.x1, action.y1), unit(action.x2, action.y2))
            else -> Marks(box)
        }
    }

private fun sentence(text: String): String = text.replaceFirstChar { it.uppercase() }

/** A screenshot with the tap point and the Jev box drawn on it. [scale] is 1 for a thumbnail. */
@Composable
internal fun StepScreen(image: Bitmap, marks: Marks, modifier: Modifier = Modifier, scale: Float = 1f) {
    val bitmap = remember(image) { image.asImageBitmap() }
    val shape = RoundedCornerShape(6.dp * scale)
    val boxColor = Tint.info
    Image(
        bitmap,
        contentDescription = null,
        contentScale = ContentScale.FillBounds,
        modifier = modifier
            .aspectRatio(image.width.toFloat() / image.height, matchHeightConstraintsFirst = true)
            .clip(shape)
            .border(1.dp, MaterialTheme.colorScheme.outlineVariant, shape)
            .drawWithContent {
                drawContent()
                fun point(unit: Offset) = Offset(unit.x * size.width, unit.y * size.height)
                val line = 1.5.dp.toPx() * scale
                marks.box?.let { box ->
                    drawRect(
                        boxColor,
                        topLeft = point(box.topLeft),
                        size = Size(box.width * size.width, box.height * size.height),
                        style = Stroke(line),
                    )
                }
                val end = marks.end?.let(::point) ?: return@drawWithContent
                marks.start?.let { drawLine(Color.Red, point(it), end, strokeWidth = line * 1.5f, cap = StrokeCap.Round) }
                val radius = 3.5.dp.toPx() * scale
                drawCircle(Color.Red, radius, end)
                drawCircle(Color.White, radius, end, style = Stroke(line * 0.8f))
            },
    )
}

/** The title, the reason in a secondary style, and the result when it is not plain `ok`. */
@Composable
internal fun StepText(record: StepRecord, modifier: Modifier = Modifier) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(record.title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, maxLines = 2)
        record.detail?.let {
            Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        record.note?.let {
            Text(
                it.text,
                style = MaterialTheme.typography.bodySmall,
                color = if (it.isAnswer) MaterialTheme.colorScheme.onSurfaceVariant else Tint.warn,
            )
        }
    }
}

/**
 * One step, large: the full screenshot with its marks, what the step did, how the run's method spent its time, the
 * decision as the model's JSON, the result, and the trace of the step.
 */
@Composable
internal fun StepDetail(step: RunStep, method: ControlMethod, onClose: () -> Unit) {
    val record = step.record
    // The full screenshot, decoded once off the main thread; the thumbnail stands in until then.
    val screen by produceState<Bitmap?>(null, record) { value = decodeJpeg(record.screen.jpeg) }
    FullScreen("Step ${record.index}", onClose) { padding ->
        Column(
            Modifier
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            StepScreen(
                screen ?: step.thumbnail,
                record.marks,
                Modifier.heightIn(max = 600.dp).align(Alignment.CenterHorizontally),
                scale = 2.5f,
            )
            StepText(record)
            Text(
                "${method.title} · decided in ${numberText(record.decideSeconds)} s · " +
                    "acted in ${numberText(record.actSeconds)} s",
                style = MaterialTheme.typography.bodySmall.copy(fontFeatureSettings = "tnum"),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            val decision = when (val d = record.decision) {
                is StepDecision.Act -> d.decision.jsonText
                is StepDecision.Skip -> d.entry.action
            }
            Code("Decision", decision)
            Code("Result", record.result)
            if (record.trace.isNotEmpty()) Code("Trace", record.trace.joinToString("\n") { it.text })
        }
    }
}

/** A titled block of monospaced text that the user can select and copy. */
@Composable
private fun Code(title: String, text: String) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(title, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
        Surface(
            shape = MaterialTheme.shapes.small,
            color = MaterialTheme.colorScheme.surfaceContainerHigh,
            modifier = Modifier.fillMaxWidth(),
        ) {
            SelectionContainer {
                Text(
                    text,
                    style = MaterialTheme.typography.bodySmall,
                    fontFamily = FontFamily.Monospace,
                    modifier = Modifier.padding(12.dp),
                )
            }
        }
    }
}
