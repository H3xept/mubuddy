package com.leonardocascianelli.hidphone.agentkit

import java.io.DataInputStream
import java.io.EOFException
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * A run log as one HTML page, to find the step where a run went wrong: the goal, the end, a table of the steps with
 * their outcomes, then each step with the screenshot that the model saw (the touch and the locator's box drawn on it),
 * the screenshot after the action, the decision, the result, and where its time went. The page needs no network: it
 * loads the screenshots from its own directory, so it works in the app and in a copy of the directory on a computer.
 */
object RunReport {
    /** The report of one run, in the run directory. */
    const val FILE_NAME = "report.html"

    /** The list of runs, in the directory that holds them. */
    const val INDEX_NAME = "index.html"

    /** Writes report.html into the run directory and returns its file. */
    fun write(log: RunLog): File = File(log.directory, FILE_NAME).also { writeAtomically(it, html(log)) }

    /** Writes index.html into [root], with a link to the report of each run in [logs], and returns its file. */
    fun writeIndex(logs: List<RunLog>, root: File): File = File(root, INDEX_NAME).also { writeAtomically(it, indexHTML(logs)) }

    fun html(log: RunLog): String {
        val page = StringBuilder(head("Run: ${log.goal}"))
        page.append("<header>\n<h1>${escape(log.goal.ifEmpty { "No goal" })}</h1>\n")
        page.append("<p class=\"end ${endClass(log.end)}\"><strong>${endTitle(log.end)}</strong>")
        log.end?.text?.takeIf { it.isNotEmpty() }?.let { page.append(" ${escape(it)}") }
        page.append("</p>\n<dl class=\"info\">\n")
        log.started?.let { page.append(item("Started", escape(dateText(it)))) }
        for ((key, value) in log.info.toSortedMap()) {
            if (key != "goal") page.append(item(escape(key), escape(value)))
        }
        page.append(item("Steps", "${log.steps.size} in ${seconds(log.seconds)}"))
        page.append(item("Directory", escape(log.name)))
        page.append("</dl>\n<p class=\"counts\">${counts(log.steps)}</p>\n</header>\n")

        page.append("<table class=\"steps\">\n<thead><tr><th>#</th><th>Action</th><th>Outcome</th><th>Result</th>")
        page.append("<th>Decide</th><th>Act</th></tr></thead>\n<tbody>\n")
        for (step in log.steps) {
            page.append("<tr class=\"${step.outcome.wire}\"><td><a href=\"#step-${step.index}\">${step.index}</a></td>")
            page.append("<td>${escape(step.title ?: "No action")}</td><td>${badge(step.outcome)}</td>")
            page.append("<td>${escape(step.result)}</td><td>${seconds(step.decideSeconds)}</td>")
            page.append("<td>${seconds(step.actSeconds)}</td></tr>\n")
        }
        page.append("</tbody>\n</table>\n")

        log.steps.forEachIndexed { position, step ->
            page.append(section(step, log.steps.getOrNull(position + 1), log.directory))
        }
        if (log.endTrace.isNotEmpty()) {
            // The events of a decision that failed or was stopped: no step took them.
            page.append("<section class=\"step\">\n<h2>After the last step</h2>\n<dl>\n")
            page.append(item("Trace", trace(log.endTrace)) + "</dl>\n</section>\n")
        }
        return page.append("</body>\n</html>\n").toString()
    }

    fun indexHTML(logs: List<RunLog>): String {
        val page = StringBuilder(head("Agent runs"))
        page.append("<header>\n<h1>Agent runs</h1>\n<p>${if (logs.size == 1) "1 run" else "${logs.size} runs"}, newest first. ")
        page.append("Each run opens as its report.</p>\n</header>\n")
        page.append("<table class=\"runs\">\n<thead><tr><th>Started</th><th>Goal</th><th>Method</th><th>End</th>")
        page.append("<th>Steps</th><th>Outcomes</th></tr></thead>\n<tbody>\n")
        for (log in logs) {
            page.append("<tr><td>${log.started?.let { escape(dateText(it)) } ?: ""}</td>")
            page.append("<td><a href=\"${escape(pathComponent(log.name))}/$FILE_NAME\">")
            page.append("${escape(log.goal.ifEmpty { log.name })}</a></td>")
            page.append("<td>${escape(log.info["method"] ?: "")}</td>")
            page.append("<td><span class=\"end ${endClass(log.end)}\">${endTitle(log.end)}</span>")
            log.end?.reason?.let { page.append(" <code>${escape(it)}</code>") }
            page.append("</td><td>${log.steps.size}</td><td>${counts(log.steps)}</td></tr>\n")
        }
        return page.append("</tbody>\n</table>\n</body>\n</html>\n").toString()
    }

    // Parts

    private fun section(step: RunLog.Step, next: RunLog.Step?, directory: File): String {
        val html = StringBuilder("<section id=\"step-${step.index}\" class=\"step ${step.outcome.wire}\">\n")
        html.append("<h2>${step.index}. ${escape(step.title ?: "No action")} ${badge(step.outcome)}</h2>\n")
        html.append("<div class=\"screens\">\n")
        html.append(figure(step.screen, "Seen by the model", step, directory))
        if (next != null) {
            html.append(figure(next.screen, "After the action: the screen of step ${next.index}", null, directory))
        } else {
            html.append("<figure class=\"none\"><figcaption>The run ended at this step: no later screenshot.</figcaption>")
            html.append("</figure>\n")
        }
        html.append("</div>\n<dl>\n")
        if (step.reason != null && step.action != AgentAction.Kind.GIVE_UP.wire) {
            html.append(item("Reason", escape(step.reason)))
        }
        step.target?.let { target ->
            var text = "\u201C${escape(target)}\u201D"
            step.confidence?.let { text += ", visible ${String.format(Locale.ROOT, "%.2f", it)}" }
            step.box?.let { box -> text += ", box ${box.joinToString(", ")}" }
            html.append(item("Target", text))
        }
        if (step.action == null) {
            html.append(item("Model reply", "<pre>${escape(step.actionText)}</pre>"))
        } else {
            html.append(item("Action", "<code>${escape(step.actionText)}</code>"))
        }
        html.append(item("Result", escape(step.result)))
        html.append(item("Time", "decided in ${seconds(step.decideSeconds)}, acted in ${seconds(step.actSeconds)}"))
        if (step.trace.isNotEmpty()) html.append(item("Trace", trace(step.trace)))
        return html.append("</dl>\n</section>\n").toString()
    }

    /** One line per event. */
    private fun trace(events: List<TraceEvent>): String =
        "<pre>${escape(events.joinToString("\n") { it.text })}</pre>"

    /**
     * A screenshot, with the touch and the box of [marks] drawn over it in the screenshot's own pixels, so that a dot
     * stays round.
     */
    private fun figure(file: String, caption: String, marks: RunLog.Step?, directory: File): String {
        val html = StringBuilder("<figure><div class=\"shot\"><img src=\"${escape(pathComponent(file))}\" alt=\"${escape(caption)}\">")
        if (marks != null) {
            pixelSize(File(directory, file))?.let { (width, height) -> html.append(overlay(marks, width, height)) }
        }
        return html.append("</div><figcaption>${escape(caption)}</figcaption></figure>\n").toString()
    }

    private fun overlay(step: RunLog.Step, width: Int, height: Int): String {
        fun format(value: Double) = String.format(Locale.ROOT, "%.1f", value)
        fun x(value: Int) = format(value.toDouble() * width / 1000)
        fun y(value: Int) = format(value.toDouble() * height / 1000)
        val line = format(width / 150.0)
        val svg = StringBuilder()
        step.box?.let { box ->
            svg.append("<rect class=\"box\" x=\"${x(box[0])}\" y=\"${y(box[1])}\" ")
            svg.append("width=\"${x(box[2] - box[0])}\" height=\"${y(box[3] - box[1])}\" stroke-width=\"$line\"/>")
        }
        step.touchEnd?.let { end ->
            step.touchStart?.let { start ->
                svg.append("<line class=\"drag\" x1=\"${x(start.x)}\" y1=\"${y(start.y)}\" x2=\"${x(end.x)}\" ")
                svg.append("y2=\"${y(end.y)}\" stroke-width=\"$line\"/>")
            }
            val radius = format(width / 40.0)
            svg.append("<circle class=\"touch\" cx=\"${x(end.x)}\" cy=\"${y(end.y)}\" r=\"$radius\" stroke-width=\"$line\"/>")
        }
        if (svg.isEmpty()) return ""
        return "<svg viewBox=\"0 0 $width $height\" aria-hidden=\"true\">$svg</svg>"
    }

    /**
     * The pixel size from the JPEG header, without decoding the image: the first start-of-frame marker. Null when the
     * file is missing or is no JPEG.
     */
    internal fun pixelSize(file: File): Pair<Int, Int>? = try {
        DataInputStream(file.inputStream().buffered()).use(::frameSize)
    } catch (_: IOException) {
        // EOFException too: a file cut short.
        null
    }

    private fun frameSize(input: DataInputStream): Pair<Int, Int>? {
        if (input.readUnsignedShort() != 0xFFD8) return null
        while (true) {
            if (input.readUnsignedByte() != 0xFF) return null
            var marker = input.readUnsignedByte()
            while (marker == 0xFF) marker = input.readUnsignedByte()
            // Markers without a length: TEM and the restart markers.
            if (marker == 0x01 || marker in 0xD0..0xD7) continue
            if (marker == 0xD9 || marker == 0xDA) return null
            val length = input.readUnsignedShort()
            // SOF0 to SOF15, except DHT (C4), JPG (C8) and DAC (CC).
            if (marker in 0xC0..0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC) {
                input.readUnsignedByte()
                val height = input.readUnsignedShort()
                val width = input.readUnsignedShort()
                return if (width > 0 && height > 0) width to height else null
            }
            var left = length - 2
            while (left > 0) {
                val skipped = input.skipBytes(left)
                if (skipped <= 0) throw EOFException()
                left -= skipped
            }
        }
    }

    private fun counts(steps: List<RunLog.Step>): String = StepOutcome.entries.mapNotNull { outcome ->
        val count = steps.count { it.outcome == outcome }
        if (count == 0) null else "<span class=\"badge ${outcome.wire}\">$count ${outcome.title}</span>"
    }.joinToString(" ")

    private fun badge(outcome: StepOutcome): String = "<span class=\"badge ${outcome.wire}\">${outcome.title}</span>"

    private fun endTitle(end: RunLog.End?): String = when {
        end == null -> "Unfinished"
        end.isDone -> "Done"
        else -> "Stopped"
    }

    private fun endClass(end: RunLog.End?): String = when {
        end == null -> "unfinished"
        end.isDone -> "done"
        end.reason == StopReason.Cancelled.code -> "cancelled"
        else -> "stopped"
    }

    private fun item(term: String, html: String): String = "<dt>$term</dt><dd>$html</dd>\n"

    private fun seconds(value: Double): String = String.format(Locale.ROOT, "%.2f s", value)

    private val dateFormat = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss", Locale.ROOT)

    private fun dateText(epochMillis: Long): String =
        dateFormat.format(Instant.ofEpochMilli(epochMillis).atZone(ZoneId.systemDefault()))

    /** The characters that a URL path keeps as they are, without `/`: a file name as a relative URL. */
    private const val PATH_ALLOWED = "-._~!$&'()*+,;=:@"

    /** A file name as a relative URL. */
    private fun pathComponent(name: String): String {
        val out = StringBuilder()
        for (byte in name.toByteArray(Charsets.UTF_8)) {
            val c = byte.toInt() and 0xFF
            val char = c.toChar()
            if (c < 0x80 && (char.isLetterOrDigit() || char in PATH_ALLOWED)) {
                out.append(char)
            } else {
                out.append('%').append(String.format(Locale.ROOT, "%02X", c))
            }
        }
        return out.toString()
    }

    /** Text as HTML: the goal, the model's replies and the results come from people and models. */
    internal fun escape(text: String): String {
        val html = StringBuilder(text.length)
        for (char in text) {
            when (char) {
                '&' -> html.append("&amp;")
                '<' -> html.append("&lt;")
                '>' -> html.append("&gt;")
                '"' -> html.append("&quot;")
                '\'' -> html.append("&#39;")
                else -> html.append(char)
            }
        }
        return html.toString()
    }

    private fun writeAtomically(file: File, text: String) {
        val temporary = File(file.parentFile, "${file.name}.tmp")
        temporary.writeText(text)
        Files.move(temporary.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
    }

    private fun head(title: String): String = """
        |<!doctype html>
        |<html lang="en">
        |<head>
        |<meta charset="utf-8">
        |<meta name="viewport" content="width=device-width, initial-scale=1">
        |<title>${escape(title)}</title>
        |<style>
        |:root { color-scheme: light dark; --ok: #1a7f37; --unchanged: #b35900; --failed: #cf222e; --skipped: #6e7781;
        |  --done: #0969da; --line: rgba(128,128,128,.3); }
        |body { font: 15px/1.45 -apple-system, system-ui, sans-serif; margin: 0 auto; padding: 16px; max-width: 1100px; }
        |h1 { font-size: 1.4em; margin: 0 0 6px; } h2 { font-size: 1.1em; margin: 0 0 10px; }
        |dl { display: grid; grid-template-columns: max-content 1fr; gap: 4px 12px; margin: 10px 0; }
        |dt { color: gray; } dd { margin: 0; overflow-wrap: anywhere; }
        |code, pre { font: 12px ui-monospace, Menlo, monospace; white-space: pre-wrap; overflow-wrap: anywhere; margin: 0; }
        |table { border-collapse: collapse; width: 100%; margin: 12px 0 24px; }
        |th, td { text-align: left; vertical-align: top; padding: 5px 8px; border-bottom: 1px solid var(--line); }
        |.steps td:nth-last-child(-n+2) { white-space: nowrap; font-variant-numeric: tabular-nums; }
        |/* On a phone the seconds stay in each step's section below the table. */
        |@media (max-width: 600px) { .steps th:nth-last-child(-n+2), .steps td:nth-last-child(-n+2) { display: none; } }
        |.badge { display: inline-block; padding: 1px 8px; border-radius: 10px; color: white; font-size: 12px;
        |  font-weight: 600; white-space: nowrap; background: var(--skipped); }
        |.badge.ok { background: var(--ok); } .badge.unchanged { background: var(--unchanged); }
        |.badge.failed { background: var(--failed); } .badge.done { background: var(--done); }
        |.end.done { color: var(--ok); } .end.stopped { color: var(--failed); } .end.cancelled, .end.unfinished { color: gray; }
        |.step { border-top: 1px solid var(--line); padding: 16px 0; scroll-margin-top: 8px; }
        |.screens { display: flex; gap: 12px; flex-wrap: wrap; }
        |figure { margin: 0; width: calc(50% - 6px); max-width: 300px; }
        |figure.none { display: flex; align-items: center; color: gray; font-size: 13px; }
        |figcaption { color: gray; font-size: 13px; margin-top: 4px; }
        |.shot { position: relative; }
        |.shot img { display: block; width: 100%; border-radius: 8px; border: 1px solid var(--line); }
        |.shot svg { position: absolute; inset: 0; width: 100%; height: 100%; }
        |.box { fill: none; stroke: #0969da; } .drag { stroke: #cf222e; stroke-linecap: round; }
        |.touch { fill: rgba(207,34,46,.85); stroke: white; }
        |</style>
        |</head>
        |<body>
        |
        |""".trimMargin()
}
