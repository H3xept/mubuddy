package com.leonardocascianelli.hidphone.rig

import com.leonardocascianelli.hidphone.agentkit.ControlMethod
import com.leonardocascianelli.hidphone.agentkit.ModelRole
import com.leonardocascianelli.hidphone.agentkit.ModelSettings
import com.leonardocascianelli.hidphone.agentkit.RunLog
import com.leonardocascianelli.hidphone.agentkit.RunRecorder
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.Locale
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withContext

/** What `rig run` asks of the app: the goal, the method, the endpoints, and the step limit (null: the app's). */
data class RunRequest(val goal: String, val method: ControlMethod, val models: ModelSettings, val stepLimit: Int?)

/**
 * `rig run`: starts a run in the app on the emulator through its debug intent, answers the screen capture's consent
 * dialog, and follows the run's directory: one line per step on standard output in the format of `simphone run`,
 * then `done: <summary>` or `stopped: <why>`. The board serves next to it, in the same process.
 * The app's side is the contract "The app's debug intent and run directory" of the Android port.
 */
class AppRun(
    private val adb: Adb,
    private val say: (String) -> Unit = ::println,
    private val sleep: suspend (Duration) -> Unit = { delay(it) },
    private val startTimeout: Duration = 90.seconds,
    private val clock: TimeSource = TimeSource.Monotonic,
) {
    /** How a run ended: [status] is the exit status of `rig run`, [directory] the run's name under `files/Runs`. */
    data class Outcome(val status: Int, val directory: String?)

    /** Starts the run and follows it to its end; status 0 done, 1 stopped, 2 not started within [startTimeout]. */
    suspend fun run(request: RunRequest): Outcome {
        for (command in PREPARE) {
            val result = adb.shell(command)
            if (result.status != 0) log("$command: ${result.output.trim().lines().joinToString(" ")}")
        }
        val before = runs().maxOrNull()
        // The device's clock: the logcat lines of this run are the ones at or after it.
        val since = adb.shell("date +%s").output.trim().toLongOrNull()
        val launch = launchArguments(request)
        log("starting: ${redacted(launch).joinToString(" ") { shellWord(it) }}")
        val started = adb.shell(launch.joinToString(" ") { shellWord(it) })
        if (started.status != 0 || "Error" in started.output) {
            log("am start failed: ${started.output.trim().lines().joinToString(" ")}")
            return Outcome(2, null)
        }
        val directory = awaitRun(before) ?: run {
            log("the run did not start within $startTimeout")
            return Outcome(2, null)
        }
        log("following files/Runs/$directory")
        val local = withContext(Dispatchers.IO) { Files.createTempDirectory("rig-run").toFile() }
        return try {
            Outcome(follow(directory, local, since), directory)
        } finally {
            local.deleteRecursively()
        }
    }

    /** The newest run directory after [before], tapping the capture's consent button whenever the dialog shows. */
    private suspend fun awaitRun(before: String?): String? {
        val start = clock.markNow()
        while (start.elapsedNow() < startTimeout) {
            runs().filter { before == null || it > before }.maxOrNull()?.let { return it }
            val dump = adb.shell("uiautomator dump $UI_DUMP >/dev/null && cat $UI_DUMP")
            consentButton(dump.output)?.let { button ->
                log("answering the capture's consent dialog at ${button.x}, ${button.y}")
                adb.shell("input tap ${button.x} ${button.y}")
            }
            sleep(1.seconds)
        }
        return null
    }

    /** The names under `files/Runs`, empty before the first run. */
    private suspend fun runs(): List<String> {
        val result = adb.shell(runAs("ls files/Runs"))
        if (result.status != 0) return emptyList()
        return result.output.lines().map { it.trim() }.filter { RUN_NAME.matches(it) }
    }

    /**
     * Prints each new step until run.json has its `end`; returns the exit status of the end. Each read copies run.json
     * and steps.jsonl into [local] and reads them with AgentKit's [RunLog]. The run also ends when the app logged
     * its end (`run ended: ...` on logcat, at or after [since]) but its run.json still has none a read later: the
     * log could not be written. And it ends when the app process is gone for 3 reads in a row.
     */
    private suspend fun follow(directory: String, local: File, since: Long?): Int {
        var printed = 0
        var gone = 0
        var logged: String? = null
        while (true) {
            // run.json first: the recorder writes every step before the end, so the steps read after it are all there.
            val info = adb.shell(runAs("cat files/Runs/$directory/run.json"))
            val steps = adb.shell(runAs("cat files/Runs/$directory/steps.jsonl"))
            val log = if (info.status != 0) null else withContext(Dispatchers.IO) {
                File(local, RunRecorder.RUN_FILE).writeText(info.output)
                File(local, RunRecorder.STEPS_FILE).writeText(if (steps.status == 0) steps.output else "")
                // run.json while it is being written.
                try { RunLog(local) } catch (_: IOException) { null }
            }
            if (log != null) {
                log.steps.drop(printed).forEach { stepLines(it).forEach(say) }
                printed = maxOf(printed, log.steps.size)
                log.end?.let { end ->
                    if (log.endTrace.isNotEmpty()) {
                        say("after the last step:")
                        log.endTrace.forEach { say("    " + it.text) }
                    }
                    say(endLine(end))
                    return if (end.isDone) 0 else 1
                }
            }
            logged?.let { line ->
                val done = line.startsWith("Done ")
                say("${if (done) "done" else "stopped"}: the app logged \"run ended: $line\", but its run log has no end")
                return if (done) 0 else 1
            }
            if (since != null) logged = loggedEnd(adb.shell(LOGCAT).output, since)
            gone = if (adb.shell("pidof $PACKAGE").output.isBlank()) gone + 1 else 0
            if (gone == 3) {
                say("stopped: the app ended without finishing the run")
                return 1
            }
            sleep(1.seconds)
        }
    }

    /**
     * Copies the run's directory into [destination] as `simphone run --log DIR` writes it: run.json, steps.jsonl and
     * the screenshots in DIR itself. Waits up to 10 s for report.html, which the app writes after the end.
     */
    suspend fun pull(serial: String, directory: String, destination: File) {
        val start = clock.markNow()
        while (start.elapsedNow() < 10.seconds) {
            if ("report.html" in adb.shell(runAs("ls files/Runs/$directory")).output.lines()) break
            sleep(1.seconds)
        }
        destination.mkdirs()
        runInterruptible(Dispatchers.IO) {
            val source = ProcessBuilder(
                AdbShell.ADB, "-s", serial, "exec-out", "run-as", PACKAGE, "tar", "cf", "-", "-C", "files/Runs/$directory", ".",
            ).redirectError(ProcessBuilder.Redirect.INHERIT).start()
            val sink = ProcessBuilder("tar", "xf", "-", "-C", destination.path)
                .redirectOutput(ProcessBuilder.Redirect.DISCARD).redirectError(ProcessBuilder.Redirect.INHERIT).start()
            sink.outputStream.use { source.inputStream.transferTo(it) }
            if (source.waitFor() != 0 || sink.waitFor() != 0) throw IOException("cannot copy the run into $destination")
        }
        log("log: ${destination.path}")
    }

    companion object {
        const val PACKAGE = "com.leonardocascianelli.hidphone"
        private const val UI_DUMP = "/data/local/tmp/rig-ui.xml"
        private val RUN_NAME = Regex("\\d{8}-\\d{6}-\\d{3}")
        private val SECRET_EXTRAS = setOf("hidphone.chat_key", "hidphone.jev_key")

        /** What the app needs before a run: the capture's app op and the notification permission. */
        val PREPARE = listOf(
            "appops set $PACKAGE PROJECT_MEDIA allow",
            "pm grant $PACKAGE android.permission.POST_NOTIFICATIONS",
        )

        /** [command] run as the app, in its data directory: a debug build allows it. */
        fun runAs(command: String) = "run-as $PACKAGE $command"

        /**
         * The `am start` that starts the run: a fresh MainActivity (`-S` stops the app first, so that no run of before
         * is in front) with the debug extras of the contract, in the order the app reads them. Every field of each
         * role's endpoint goes out, so the app's own settings never leak into a run, as with `simphone run`: an option
         * that the environment leaves unset goes out as `default`, which clears it, and an unset key as an empty
         * string, which deletes the stored key.
         */
        fun launchArguments(request: RunRequest): List<String> {
            val chat = request.models[ModelRole.CHAT]
            val jev = request.models[ModelRole.JEV]
            val extras = listOfNotNull(
                "hidphone.chat_url" to chat.baseUrl,
                "hidphone.chat_model" to chat.model,
                "hidphone.chat_key" to chat.apiKey,
                "hidphone.chat_effort" to (chat.reasoningEffort?.wire ?: DEFAULT),
                "hidphone.chat_max_tokens" to (chat.maxTokens?.toString() ?: DEFAULT),
                "hidphone.chat_json" to chat.jsonMode.toString(),
                "hidphone.jev_url" to jev.baseUrl,
                "hidphone.jev_model" to jev.model,
                "hidphone.jev_key" to jev.apiKey,
                "hidphone.method" to request.method.wire,
                "hidphone.capture" to "true",
                "hidphone.goal" to request.goal,
                request.stepLimit?.let { "hidphone.step_limit" to it.toString() },
            )
            return listOf("am", "start", "-S", "-n", "$PACKAGE/.MainActivity") +
                extras.flatMap { (name, value) -> listOf("--es", name, value) }
        }

        /** The value of a chat option's extra that clears the option: the server's own default applies. */
        private const val DEFAULT = "default"

        /**
         * [arguments] with the value of each key extra replaced, for a line that a person or a log reads. An empty key
         * stays empty: it shows that the run deletes the stored key.
         */
        fun redacted(arguments: List<String>): List<String> = arguments.mapIndexed { i, word ->
            if (i > 0 && arguments[i - 1] in SECRET_EXTRAS && word.isNotEmpty()) "<redacted>" else word
        }

        /**
         * The centre of the button that starts the screen capture in a `uiautomator dump`: `Start now` (Android 13
         * and earlier) or `Start` (Android 14 and later), in any case. Null when the dialog does not show.
         */
        fun consentButton(xml: String): Pixel? {
            for (node in Regex("<node\\b[^>]*>").findAll(xml)) {
                val attributes = Regex("([\\w-]+)=\"([^\"]*)\"").findAll(node.value).associate { it.groupValues[1] to it.groupValues[2] }
                val text = attributes["text"]?.trim()?.lowercase() ?: continue
                if (text != "start now" && text != "start") continue
                val bounds = Regex("\\[(\\d+),(\\d+)]\\[(\\d+),(\\d+)]").find(attributes["bounds"] ?: continue) ?: continue
                val (x1, y1, x2, y2) = bounds.destructured
                return Pixel((x1.toInt() + x2.toInt()) / 2, (y1.toInt() + y2.toInt()) / 2)
            }
            return null
        }

        /**
         * The lines of one step, as `simphone run` prints a step: `3. Tap "General" (About is in General) -> ok
         * [decide 2.10 s, act 1.25 s]`, then each trace event indented.
         */
        fun stepLines(step: RunLog.Step): List<String> {
            val action = step.title?.let { title -> title + (step.reason?.let { " ($it)" } ?: "") } ?: "No action"
            val text = "${step.index}. $action -> ${step.result} [decide ${format(step.decideSeconds)} s, act ${format(step.actSeconds)} s]"
            return listOf(text) + step.trace.map { "    " + it.text }
        }

        /** The last line of a run: `done: <summary>` or `stopped: <why>`. */
        fun endLine(end: RunLog.End): String = "${if (end.isDone) "done" else "stopped"}: ${end.text}"

        /** The app's log lines, with the time of each in epoch seconds: `1765380000.123  4242  4242 I HIDPhone: ...`. */
        const val LOGCAT = "logcat -d -v epoch -s HIDPhone:I"

        /**
         * What follows `run ended: ` in the last such line of [logcat] (the output of [LOGCAT]) at or after [since],
         * epoch seconds, e.g. `Done after 3 steps: Shown`; null when the app has not logged its end.
         */
        fun loggedEnd(logcat: String, since: Long): String? = logcat.lines().lastOrNull { line ->
            val time = line.trim().substringBefore(' ').toDoubleOrNull()
            time != null && time >= since && RUN_ENDED in line
        }?.substringAfter(RUN_ENDED)

        /** What the app's `RunModel` logs at the end of every run. */
        private const val RUN_ENDED = "HIDPhone: run ended: "

        private fun format(n: Double): String = String.format(Locale.ROOT, "%.2f", n)
    }
}
