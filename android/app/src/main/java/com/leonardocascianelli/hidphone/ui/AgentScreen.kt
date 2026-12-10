package com.leonardocascianelli.hidphone.ui

import android.graphics.Bitmap
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.EditNote
import androidx.compose.material.icons.filled.FiberManualRecord
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.Key
import androidx.compose.material.icons.filled.Memory
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.QuestionAnswer
import androidx.compose.material.icons.filled.StopCircle
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.leonardocascianelli.hidphone.agentkit.ModelRole
import com.leonardocascianelli.hidphone.agentkit.RunEnd
import com.leonardocascianelli.hidphone.agentkit.RunStatus
import com.leonardocascianelli.hidphone.agentkit.StopReason
import com.leonardocascianelli.hidphone.graph
import com.leonardocascianelli.hidphone.model.BoardModel
import com.leonardocascianelli.hidphone.model.CapturePhase
import com.leonardocascianelli.hidphone.model.Hint
import com.leonardocascianelli.hidphone.run.RunModel
import com.leonardocascianelli.hidphone.run.RunPhase
import com.leonardocascianelli.hidphone.run.RunStep

/** Goals that the empty tab offers; a tap puts one into the goal field. */
private val examples = listOf(
    "Open Settings and show the About phone page",
    "Set a timer for 5 minutes in Clock",
    "Search Chrome for the weather in Verona",
)

/** The width of a row's thumbnail; the height follows the screenshot. */
private val thumbnailWidth = 40.dp

/**
 * The Agent tab: what is missing, the steps of the current or last run, its end, and at the bottom the goal with Run
 * or Stop. An empty tab offers example goals.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AgentScreen() {
    val graph = LocalContext.current.graph
    val run = graph.run
    val actions = LocalAppActions.current
    val phase by run.phase.collectAsStateWithLifecycle()
    val steps by run.steps.collectAsStateWithLifecycle()
    val isActive by run.isActive.collectAsStateWithLifecycle()
    val method by run.method.collectAsStateWithLifecycle()
    val started by run.started.collectAsStateWithLifecycle()
    val ended by run.ended.collectAsStateWithLifecycle()
    val missing = missingItems()

    var opened by remember { mutableStateOf<RunStep?>(null) }
    var showsPastRuns by rememberSaveable { mutableStateOf(false) }
    var editing by rememberSaveable { mutableStateOf<ModelRole?>(null) }
    var typing by remember { mutableStateOf(false) }
    var answer by rememberSaveable { mutableStateOf("") }
    val goalFocus = remember { FocusRequester() }
    val focusManager = LocalFocusManager.current
    // The field's own state, which changes at each key as a text field needs; the run's goal follows it, and an
    // example, New Run or a debug intent changes it from the other side.
    var goal by remember { mutableStateOf(run.goal.value) }
    LaunchedEffect(run) { run.goal.collect { if (it != goal) goal = it } }
    val canRun = missing.isEmpty() && goal.isNotBlank()

    fun start() {
        if (!canRun) return
        focusManager.clearFocus()
        answer = ""
        actions.startRun()
    }

    fun send() {
        val text = answer.trim()
        if (text.isEmpty()) return
        answer = ""
        run.reply(text)
    }

    // A short buzz at the end: a success, or a warning when the goal was not reached.
    val haptics = LocalHapticFeedback.current
    var lastPhase by remember { mutableStateOf(phase) }
    LaunchedEffect(phase) {
        val end = (phase as? RunPhase.Ended)?.end
        if (end != null && lastPhase !is RunPhase.Ended) {
            haptics.performHapticFeedback(if (end is RunEnd.Done) HapticFeedbackType.Confirm else HapticFeedbackType.Reject)
        }
        lastPhase = phase
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Agent") },
                actions = {
                    TextButton(onClick = { showsPastRuns = true }) {
                        Icon(Icons.Filled.History, contentDescription = null, modifier = Modifier.size(ButtonDefaults.IconSize))
                        Spacer(Modifier.width(ButtonDefaults.IconSpacing))
                        Text("Past Runs")
                    }
                    if (phase is RunPhase.Ended) {
                        TextButton(onClick = {
                            run.clear()
                            goalFocus.requestFocus()
                        }) {
                            Icon(Icons.Filled.EditNote, contentDescription = null, modifier = Modifier.size(ButtonDefaults.IconSize))
                            Spacer(Modifier.width(ButtonDefaults.IconSpacing))
                            Text("New Run")
                        }
                    }
                },
            )
        },
        bottomBar = {
            Composer(
                goal = goal,
                onGoal = {
                    goal = it
                    run.goal.value = it
                },
                status = statusText(phase, missing.isEmpty(), steps.size, ended - started),
                mark = { StatusMark(phase, missing.isEmpty()) },
                isActive = isActive,
                stopping = phase == RunPhase.Stopping,
                canRun = canRun,
                onRun = ::start,
                focus = goalFocus,
                onTyping = { typing = it },
            )
        },
    ) { padding ->
        val list = rememberLazyListState()
        val progress = progressRow(phase, steps)
        LazyColumn(
            state = list,
            contentPadding = PaddingValues(top = padding.calculateTopPadding(), bottom = padding.calculateBottomPadding() + 8.dp),
            modifier = Modifier.fillMaxSize(),
        ) {
            if (missing.isNotEmpty()) {
                item(key = "missing") {
                    Section(header = "Before you run") {
                        missing.forEach { MissingRow(it, onEdit = { role -> editing = role }) }
                    }
                }
            }
            items(steps, key = { "step ${it.record.index}" }) { step ->
                StepRow(step) { opened = step }
            }
            if (progress != null) item(key = "progress") { progress() }
            (phase as? RunPhase.Asking)?.let { asking ->
                item(key = "question") { QuestionCard(asking.question, answer, { answer = it }, ::send) }
            }
            (phase as? RunPhase.Ended)?.let { ending ->
                item(key = "end") { EndCard(ending.end, steps.size) }
            }
        }
        // The newest element of the list comes into view whenever it changes.
        val tail = when (phase) {
            is RunPhase.Looking, is RunPhase.Deciding, RunPhase.Stopping -> "progress"
            is RunPhase.Asking -> "question"
            is RunPhase.Ended -> "end"
            RunPhase.Idle -> steps.lastOrNull()?.let { "step ${it.record.index}" } ?: ""
        }
        LaunchedEffect(tail) {
            val last = list.layoutInfo.totalItemsCount - 1
            if (tail.isNotEmpty() && last >= 0) list.animateScrollToItem(last)
        }
        if (phase == RunPhase.Idle && missing.isEmpty()) {
            EmptyState(
                Icons.Filled.AutoAwesome,
                "What should the phone do?",
                "Type a goal below. The agent looks at the screen, then taps and types until it is done.",
                Modifier.padding(padding),
            ) {
                // The keyboard leaves no room for them, and a typed goal needs none.
                if (goal.isEmpty() && !typing) {
                    Spacer(Modifier.size(8.dp))
                    examples.forEach { example ->
                        OutlinedButton(onClick = { run.goal.value = example }) { Text(example) }
                    }
                }
            }
        }
    }

    opened?.let { StepDetail(it, method) { opened = null } }
    if (showsPastRuns) PastRunsScreen { showsPastRuns = false }
    editing?.let { EndpointEditor(it) { editing = null } }
}

/** The goal field with Run or Stop, under one status line. */
@Composable
private fun Composer(
    goal: String,
    onGoal: (String) -> Unit,
    status: String,
    mark: @Composable () -> Unit,
    isActive: Boolean,
    stopping: Boolean,
    canRun: Boolean,
    onRun: () -> Unit,
    focus: FocusRequester,
    onTyping: (Boolean) -> Unit,
) {
    Surface(color = MaterialTheme.colorScheme.surfaceContainer) {
        Column(
            Modifier
                .imePadding()
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                mark()
                Text(
                    status,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                TextField(
                    value = goal,
                    onValueChange = onGoal,
                    placeholder = { Text("Type a goal") },
                    enabled = !isActive,
                    maxLines = 4,
                    shape = RoundedCornerShape(24.dp),
                    colors = TextFieldDefaults.colors(
                        focusedIndicatorColor = Color.Transparent,
                        unfocusedIndicatorColor = Color.Transparent,
                        disabledIndicatorColor = Color.Transparent,
                    ),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Go),
                    keyboardActions = KeyboardActions(onGo = { onRun() }),
                    modifier = Modifier
                        .weight(1f)
                        .focusRequester(focus)
                        .onFocusChanged { onTyping(it.isFocused) },
                )
                if (isActive) {
                    StopButton(enabled = !stopping, modifier = Modifier.padding(bottom = 4.dp))
                } else {
                    Button(onClick = onRun, enabled = canRun, modifier = Modifier.padding(bottom = 4.dp)) {
                        Icon(Icons.Filled.PlayArrow, contentDescription = null, modifier = Modifier.size(ButtonDefaults.IconSize))
                        Spacer(Modifier.width(ButtonDefaults.IconSpacing))
                        Text("Run")
                    }
                }
            }
        }
    }
}

/** One line; its first word is the one the end-to-end checks wait for: Ready, Step, Question, Done or Stopped. */
private fun statusText(phase: RunPhase, ready: Boolean, steps: Int, millis: Long): String = when (phase) {
    RunPhase.Idle -> if (ready) "Ready" else "Not ready · set up what is listed above"
    is RunPhase.Looking -> "Step ${phase.step}"
    is RunPhase.Deciding -> "Step ${phase.step}"
    is RunPhase.Asking -> "Question · waiting for your answer"
    RunPhase.Stopping -> "Stopping…"
    is RunPhase.Ended ->
        "${if (phase.end is RunEnd.Done) "Done" else "Stopped"} · ${stepsText(steps)} in ${durationText(millis)}"
}

/** A dot, a spinner or a symbol that shows the kind of the status line at a glance. */
@Composable
private fun StatusMark(phase: RunPhase, ready: Boolean) {
    val size = Modifier.size(14.dp)
    when (phase) {
        RunPhase.Idle -> Box(
            Modifier
                .size(8.dp)
                .background(if (ready) Tint.good else Tint.warn, CircleShape),
        )
        is RunPhase.Looking, is RunPhase.Deciding, RunPhase.Stopping -> CircularProgressIndicator(size, strokeWidth = 2.dp)
        is RunPhase.Asking -> Icon(Icons.Filled.QuestionAnswer, contentDescription = null, tint = Tint.info, modifier = size)
        is RunPhase.Ended -> if (phase.end is RunEnd.Done) {
            Icon(Icons.Filled.CheckCircle, contentDescription = null, tint = Tint.good, modifier = size)
        } else {
            Icon(Icons.Filled.StopCircle, contentDescription = null, tint = Tint.neutral, modifier = size)
        }
    }
}

/**
 * The row below the steps while the run works. Until the model has the step's screenshot, a placeholder of the last
 * screenshot's shape stands in, so the row keeps its height from step to step.
 */
private fun progressRow(phase: RunPhase, steps: List<RunStep>): (@Composable () -> Unit)? {
    val shape = steps.lastOrNull()?.thumbnail?.let { it.width.toFloat() / it.height } ?: (9f / 19.5f)
    val choosing = "Choosing the next action…"
    return when (phase) {
        is RunPhase.Looking -> { { ProgressRow(choosing, "The agent takes a screenshot.", null, shape) } }
        is RunPhase.Deciding -> { { ProgressRow(choosing, "The model looks at this screen.", phase.screen, shape) } }
        RunPhase.Stopping -> { { ProgressRow("Stopping…", "No further action reaches the phone.", null, shape) } }
        RunPhase.Idle, is RunPhase.Asking, is RunPhase.Ended -> null
    }
}

/** What the run does now, next to the screenshot the model decides on; [screen] is null until the model has it. */
@Composable
private fun ProgressRow(title: String, detail: String, screen: Bitmap?, shape: Float) {
    Row(
        Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(
            Modifier
                .width(thumbnailWidth)
                .aspectRatio(screen?.let { it.width.toFloat() / it.height } ?: shape)
                .background(MaterialTheme.colorScheme.surfaceContainerHighest, RoundedCornerShape(6.dp)),
            contentAlignment = Alignment.Center,
        ) {
            if (screen != null) {
                Image(
                    screen.asImageBitmap(),
                    contentDescription = null,
                    contentScale = ContentScale.Fit,
                    modifier = Modifier.fillMaxSize(),
                )
                Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.35f), RoundedCornerShape(6.dp)))
            }
            CircularProgressIndicator(
                Modifier.size(18.dp),
                strokeWidth = 2.dp,
                color = if (screen == null) MaterialTheme.colorScheme.primary else Color.White,
            )
        }
        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
            Text(detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** One finished step. A tap anywhere on the row opens its screenshot. */
@Composable
private fun StepRow(step: RunStep, open: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(onClickLabel = "Open the screenshot of step ${step.record.index}", onClick = open)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        StepScreen(step.thumbnail, step.record.marks, Modifier.width(thumbnailWidth))
        StepText(step.record, Modifier.weight(1f))
    }
}

/** The agent's question, with the field for the answer. */
@Composable
private fun QuestionCard(question: String, answer: String, onAnswer: (String) -> Unit, send: () -> Unit) {
    val focus = remember { FocusRequester() }
    LaunchedEffect(question) { focus.requestFocus() }
    Section(
        header = "The agent asks",
        footer = "Without an answer within ${RunModel.ANSWER_LIMIT.inWholeMinutes} minutes, the run ends.",
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Icon(Icons.Filled.QuestionAnswer, contentDescription = null, tint = Tint.info)
                Text(question, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium)
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(
                    value = answer,
                    onValueChange = onAnswer,
                    placeholder = { Text("Your answer") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                    keyboardActions = KeyboardActions(onSend = { send() }),
                    modifier = Modifier
                        .weight(1f)
                        .focusRequester(focus),
                )
                Button(onClick = send, enabled = answer.isNotBlank()) {
                    Icon(Icons.AutoMirrored.Filled.Send, contentDescription = null, modifier = Modifier.size(ButtonDefaults.IconSize))
                    Spacer(Modifier.width(ButtonDefaults.IconSpacing))
                    Text("Send")
                }
            }
        }
    }
}

/** How the run ended: the title of its status, and the summary or the reason. A run the user stopped needs none. */
@Composable
private fun EndCard(end: RunEnd, steps: Int) {
    val status = RunStatus.ended(end, steps)
    val (color, icon) = when (status.kind) {
        RunStatus.Kind.DONE -> Tint.good to Icons.Filled.CheckCircle
        RunStatus.Kind.STOPPED -> Tint.neutral to Icons.Filled.StopCircle
        else -> Tint.warn to Icons.Filled.Warning
    }
    // Whole, unlike the status, which keeps only what a notification has room for. A run the user stopped needs none.
    val detail = when (end) {
        is RunEnd.Done -> end.summary
        is RunEnd.Stopped -> if (end.reason == StopReason.Cancelled) "" else end.reason.text
    }
    Card(
        colors = CardDefaults.cardColors(containerColor = color.copy(alpha = 0.12f)),
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 8.dp),
    ) {
        Row(Modifier.padding(16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Icon(icon, contentDescription = null, tint = color)
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(status.title, style = MaterialTheme.typography.titleMedium, color = color)
                if (detail.isNotEmpty()) Text(detail, style = MaterialTheme.typography.bodyMedium)
            }
        }
    }
}

/**
 * Something the agent needs before it can run. An item with a role opens that model's settings; the missing capture
 * holds the button that starts it.
 */
private class MissingItem(
    val icon: ImageVector,
    val title: String,
    val detail: String,
    val startsCapture: Boolean = false,
    val role: ModelRole? = null,
)

@Composable
private fun missingItems(): List<MissingItem> {
    val graph = LocalContext.current.graph
    val capture by graph.capture.phase.collectAsStateWithLifecycle()
    val link by graph.board.link.collectAsStateWithLifecycle()
    val board by graph.board.status.collectAsStateWithLifecycle()
    val models by graph.settings.models.collectAsStateWithLifecycle()
    val method by graph.settings.method.collectAsStateWithLifecycle()
    return buildList {
        when (capture) {
            CapturePhase.Stopped ->
                add(MissingItem(Icons.Filled.FiberManualRecord, Hint.NO_FRAMES, Hint.START_FRAMES, startsCapture = true))
            // The server's own answer is on the Status tab; here the user needs only the remedy.
            is CapturePhase.Failed -> add(
                MissingItem(
                    Icons.Filled.FiberManualRecord,
                    "No access to the frames",
                    "Stop the capture, then start it again. The Status tab shows why.",
                    startsCapture = true,
                ),
            )
            is CapturePhase.Running -> Unit
        }
        if (!link.isReady) {
            add(MissingItem(Icons.Filled.Memory, Hint.NO_BOARD, Hint.CONNECT_BOARD))
        } else if (!BoardModel.canAct(link, board)) {
            add(MissingItem(Icons.Filled.Memory, Hint.BOARD_NOT_READY, Hint.READY_BOARD))
        }
        models.missing(method.needs).forEach { role ->
            add(MissingItem(Icons.Filled.Key, "${role.title} not set up", role.summary, role = role))
        }
    }
}

@Composable
private fun MissingRow(item: MissingItem, onEdit: (ModelRole) -> Unit) {
    val role = item.role
    Item(
        item.title,
        supporting = item.detail,
        icon = item.icon,
        iconTint = Tint.warn,
        trailing = role?.let { { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null) } },
        onClick = role?.let { { onEdit(it) } },
    )
    if (item.startsCapture) CaptureButton(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp))
}
