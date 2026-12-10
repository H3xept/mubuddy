package com.leonardocascianelli.hidphone.ui

import android.content.Context
import android.webkit.WebView
import android.widget.Toast
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.StopCircle
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import com.leonardocascianelli.hidphone.agentkit.RunExport
import com.leonardocascianelli.hidphone.agentkit.RunLog
import com.leonardocascianelli.hidphone.agentkit.RunReport
import com.leonardocascianelli.hidphone.agentkit.StopReason
import com.leonardocascianelli.hidphone.graph
import java.io.File
import java.io.IOException
import java.text.DateFormat
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The run logs on the phone, newest first. A run opens as its report; Export sends one run or all of them as a zip with
 * the reports, the step logs and the screenshots, to study each step on the Mac.
 */
@Composable
fun PastRunsScreen(onClose: () -> Unit) {
    val context = LocalContext.current
    val root = context.graph.run.runsDirectory
    val scope = rememberCoroutineScope()
    // Null until the logs are read.
    val logs by produceState<List<RunLog>?>(null) { value = withContext(Dispatchers.IO) { RunLog.all(root) } }
    var opened by remember { mutableStateOf<RunLog?>(null) }

    FullScreen(
        "Past Runs",
        onClose,
        actions = {
            if (!logs.isNullOrEmpty()) {
                IconButton(onClick = {
                    scope.launch {
                        val name = "HIDPhone-runs-" + SimpleDateFormat("yyyyMMdd-HHmmss", Locale.ROOT).format(Date())
                        export(context, "${logs?.size} agent runs") { RunExport.archive(root, name, it) }
                    }
                }) {
                    Icon(Icons.Filled.Share, contentDescription = "Export All")
                }
            }
        },
    ) { padding ->
        val shown = logs
        when {
            shown == null -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            shown.isEmpty() -> EmptyState(
                Icons.Filled.Schedule,
                "No runs yet",
                "Each run of the agent is logged here, with the screenshot of each step.",
                Modifier.padding(padding),
            )
            else -> LazyColumn(Modifier.fillMaxSize(), contentPadding = padding) {
                items(shown, key = { it.name }) { log -> PastRunRow(log) { opened = log } }
            }
        }
    }
    opened?.let { RunReportScreen(it) { opened = null } }
}

/** The goal, how the run ended, when it started, and its steps. */
@Composable
private fun PastRunRow(log: RunLog, open: () -> Unit) {
    val end = log.end
    val cancelled = end?.reason == StopReason.Cancelled.code
    val (icon, tint) = when {
        end == null -> Icons.Filled.Schedule to Tint.neutral
        end.isDone -> Icons.Filled.CheckCircle to Tint.good
        cancelled -> Icons.Filled.StopCircle to Tint.neutral
        else -> Icons.Filled.Warning to Tint.warn
    }
    val steps = stepsText(log.steps.size)
    val started = log.started?.let {
        DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(it))
    }
    Item(
        log.title,
        supporting = if (started != null) "$started · $steps" else steps,
        icon = icon,
        iconTint = tint,
        onClick = open,
    )
}

private val RunLog.title: String get() = goal.ifEmpty { name }

/**
 * The report of one run, written afresh from its log when it opens, so that it shows a run that is still going as far
 * as it got.
 */
@Composable
private fun RunReportScreen(log: RunLog, onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    // A file once written, a failure text, or null while it is written.
    val report by produceState<Result<File>?>(null, log) {
        value = withContext(Dispatchers.IO) {
            try {
                Result.success(RunReport.write(RunLog(log.directory)))
            } catch (e: IOException) {
                Result.failure(e)
            }
        }
    }
    FullScreen(
        log.title,
        onClose,
        actions = {
            IconButton(onClick = { scope.launch { export(context, log.title) { RunExport.archive(log.directory, it) } } }) {
                Icon(Icons.Filled.Share, contentDescription = "Export")
            }
        },
    ) { padding ->
        val file = report?.getOrNull()
        val failure = report?.exceptionOrNull()
        when {
            file != null -> ReportWebView(file, Modifier.padding(padding).fillMaxSize())
            failure != null -> EmptyState(
                Icons.Filled.Warning,
                "No report",
                failure.message ?: failure.toString(),
                Modifier.padding(padding),
            )
            else -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        }
    }
}

/** The report page, which loads the screenshots from the run directory beside it. */
@Composable
private fun ReportWebView(file: File, modifier: Modifier) {
    AndroidView(
        factory = { context ->
            WebView(context).apply {
                settings.allowFileAccess = true
                loadUrl("file://${file.absolutePath}")
            }
        },
        modifier = modifier,
    )
}

/** Builds a zip in the share directory off the main thread, then hands it to the share sheet. */
private suspend fun export(context: Context, title: String, archive: (into: File) -> File) {
    try {
        val zip = withContext(Dispatchers.IO) { archive(ShareFile.exports(context)) }
        ShareFile.send(context, zip, "application/zip", title)
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        Toast.makeText(context, "No export: ${e.message ?: e}", Toast.LENGTH_LONG).show()
    }
}
