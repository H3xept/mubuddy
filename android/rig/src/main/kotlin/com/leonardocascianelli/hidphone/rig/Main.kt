package com.leonardocascianelli.hidphone.rig

import com.leonardocascianelli.hidphone.agentkit.ControlMethod
import com.leonardocascianelli.hidphone.agentkit.ModelRole
import com.leonardocascianelli.hidphone.framekit.EmulatorRig
import java.io.File
import java.io.IOException
import kotlin.system.exitProcess
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.runBlocking

val USAGE = """
    usage: rig serve [--serial S] [--port N]
           rig run --goal TEXT [--method ID] [--step-limit N] [--log DIR] [--serial S] [--port N]

      serve: the emulated board for the app on the Android emulator S (default emulator-5554): docs/protocol.md
        section 1 on TCP 127.0.0.1:N (default ${EmulatorRig.BOARD_PORT}), which the emulator reaches on its port
        ${EmulatorRig.BOARD_PORT} through `adb reverse tcp:${EmulatorRig.BOARD_PORT} tcp:N`. Each command becomes input
        on the emulator through `adb shell input`. S must be an emulator: the rig refuses a real phone.
      run: serves the board, starts a run of the app on S through its debug intent (the app's debug build must be
        installed), answers the screen capture's consent dialog, and prints one line per step, then
        `done: <summary>` (exit status 0) or `stopped: <why>` (exit status 1). Exit status 2: the run did not start
        within 90 s, or a model is not set.
        --method: ${ControlMethod.entries.joinToString(", ") { "${it.wire} (${it.title})" }}.
          Default: ${ControlMethod.DEFAULT.wire}.
        --step-limit: the step limit; default the app's.
        --log: copies the run's directory into DIR at the end: run.json, steps.jsonl, the screenshots, report.html.
        The models come from the environment; an unset variable keeps the app's default:
          ${ModelRole.entries.flatMap { EndpointVariables(it).usage }.joinToString("\n          ")}
""".trimIndent()

/** What the command line asks for. */
sealed interface Command {
    data class Serve(val serial: String, val port: Int) : Command
    data class Run(
        val goal: String,
        val method: ControlMethod,
        val stepLimit: Int?,
        val log: File?,
        val serial: String,
        val port: Int,
    ) : Command

    companion object {
        const val DEFAULT_SERIAL = "emulator-5554"

        /** Null when the words are not a valid command line: the caller prints the usage. */
        fun parse(arguments: List<String>): Command? {
            val rest = arguments.drop(1)
            return when (arguments.firstOrNull()) {
                "serve" -> {
                    val given = options(rest, setOf("serial", "port")) ?: return null
                    Serve(given["serial"] ?: DEFAULT_SERIAL, port(given) ?: return null)
                }
                "run" -> {
                    val given = options(rest, setOf("goal", "method", "step-limit", "log", "serial", "port")) ?: return null
                    val goal = given["goal"]?.takeIf { it.isNotBlank() } ?: return null
                    val method = ControlMethod.ofWire(given["method"] ?: ControlMethod.DEFAULT.wire) ?: return null
                    val stepLimit = given["step-limit"]?.let { text -> text.toIntOrNull()?.takeIf { it > 0 } ?: return null }
                    Run(goal, method, stepLimit, given["log"]?.let(::File), given["serial"] ?: DEFAULT_SERIAL, port(given) ?: return null)
                }
                else -> null
            }
        }

        private fun port(given: Map<String, String>): Int? {
            val text = given["port"] ?: return EmulatorRig.BOARD_PORT
            return text.toIntOrNull()?.takeIf { it in 1..65535 }
        }

        /** The value of each `--name value` pair; null when a word is not such a pair or a name is not in [allowed]. */
        fun options(words: List<String>, allowed: Set<String>): Map<String, String>? {
            if (words.size % 2 != 0) return null
            return words.chunked(2).associate { (flag, value) ->
                val name = flag.removePrefix("--")
                if (!flag.startsWith("--") || name !in allowed) return null
                name to value
            }
        }
    }
}

fun main(arguments: Array<String>) {
    val command = Command.parse(arguments.toList()) ?: run {
        println(USAGE)
        exitProcess(2)
    }
    val shells = mutableListOf<AdbShell>()
    // Ctrl+C ends the JVM; the adb shells end with it.
    Runtime.getRuntime().addShutdownHook(Thread { shells.forEach(AdbShell::close) })
    fun shell(serial: String) = AdbShell(serial).also { shells += it }
    val status = runBlocking {
        when (command) {
            is Command.Serve -> serve(command, shell(command.serial))
            is Command.Run -> run(command, shell(command.serial), shell(command.serial))
        }
    }
    exitProcess(status)
}

/** `rig serve`: the board until the process is stopped. Returns the exit status when it cannot start. */
private suspend fun serve(command: Command.Serve, adb: AdbShell): Int {
    if (!startBoard(command.serial, command.port, adb)) return 1
    awaitCancellation()
}

/**
 * Checks that [serial] is an emulator, runs `adb reverse`, checks that the emulator answers, and opens the board;
 * false with a logged reason when not. The board serves until the process exits. The app always connects to its
 * device's port [EmulatorRig.BOARD_PORT]; [port] is the Mac's side.
 */
private suspend fun startBoard(serial: String, port: Int, adb: AdbShell): Boolean {
    // AGENTS.md rule 1: nothing of the rig reaches a real phone. This is the first command on the device.
    val properties = try {
        adb.shell(EMULATOR_QUERY).output
    } catch (e: AdbException) {
        log("cannot reach $serial: ${e.message}")
        return false
    }
    if (!isEmulator(properties)) {
        log("$serial is not an emulator: the rig runs only on the Android emulator")
        return false
    }
    val reverse = AdbShell.host(serial, "reverse", "tcp:${EmulatorRig.BOARD_PORT}", "tcp:$port")
    if (reverse.status != 0) {
        log("adb reverse failed: ${reverse.output}")
        return false
    }
    val screen = try {
        Screen.parse(adb.shell(Screen.QUERY).output)
    } catch (e: AdbException) {
        log("${e.message}")
        return false
    }
    if (screen == null) {
        log("cannot read the screen of $serial")
        return false
    }
    try {
        BoardServer(EmulatorBoard(adb), CoroutineScope(SupervisorJob() + Dispatchers.Default)).start(port)
    } catch (e: IOException) {
        log("cannot open the board on 127.0.0.1:$port: ${e.message}")
        return false
    }
    log("serving $serial (${screen.width} x ${screen.height} px): board on 127.0.0.1:$port (adb reverse tcp:${EmulatorRig.BOARD_PORT} tcp:$port)")
    return true
}

/**
 * The properties that tell an emulator, on one line: `ro.boot.qemu`, `ro.kernel.qemu` (older images) and
 * `ro.hardware`, separated by commas, e.g. `1,,ranchu`.
 */
const val EMULATOR_QUERY = "echo \"\$(getprop ro.boot.qemu),\$(getprop ro.kernel.qemu),\$(getprop ro.hardware)\""

/** True when the output of [EMULATOR_QUERY] is an emulator's: a qemu property is 1, or the hardware is ranchu or goldfish. */
fun isEmulator(properties: String): Boolean {
    val values = properties.trim().split(",").map { it.trim() }
    if (values.size != 3) return false
    return values[0] == "1" || values[1] == "1" || values[2] == "ranchu" || values[2] == "goldfish"
}

/** `rig run`: see [AppRun]. Returns the exit status. */
private suspend fun run(command: Command.Run, board: AdbShell, device: AdbShell): Int {
    val models = try {
        modelSettings(System.getenv())
    } catch (e: EndpointVariableError) {
        log("${e.message}")
        return 2
    }
    val hints = models.missingHints(command.method)
    if (hints.isNotEmpty()) {
        hints.forEach(::log)
        return 2
    }
    if (!startBoard(command.serial, command.port, board)) return 2
    log("running ${command.method.wire} on ${command.serial}: ${command.method.needs.joinToString(", ") { "${it.wire} ${models[it].model}" }}")
    val app = AppRun(device)
    val outcome = try {
        app.run(RunRequest(command.goal, command.method, models, command.stepLimit))
    } catch (e: AdbException) {
        log("${e.message}")
        return 2
    }
    if (command.log != null && outcome.directory != null) {
        try {
            app.pull(command.serial, outcome.directory, command.log)
        } catch (e: IOException) {
            log("${e.message}")
        }
    }
    return outcome.status
}
