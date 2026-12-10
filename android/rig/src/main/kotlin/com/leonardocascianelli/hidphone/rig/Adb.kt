package com.leonardocascianelli.hidphone.rig

import java.io.BufferedReader
import java.io.File
import java.io.IOException
import java.io.Writer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

/** The output of one shell command on the device, standard error included, and its exit status. */
data class ShellResult(val output: String, val status: Int)

/** The device's shell. The tests give a fake; [AdbShell] is the emulator's. */
interface Adb {
    /** Runs [command] in the device's shell. Throws [AdbException] when the shell itself fails or takes over [timeout]. */
    suspend fun shell(command: String, timeout: Duration = 30.seconds): ShellResult
}

class AdbException(message: String) : IOException(message)

/**
 * One long-lived `adb -s SERIAL shell` that runs each command in turn: a command costs a few milliseconds, where a
 * new `adb` process costs about 30. The command's text goes through the shell's standard input, so a key in it never
 * shows in the Mac's process list. When the shell dies or a command takes too long, the shell is stopped, and the next
 * command starts a new one.
 */
class AdbShell(private val serial: String) : Adb, AutoCloseable {
    private val mutex = Mutex()
    private var process: Process? = null
    private var reader: BufferedReader? = null
    private var writer: Writer? = null
    private var count = 0L

    override suspend fun shell(command: String, timeout: Duration): ShellResult = mutex.withLock {
        val marker = "__rig_${++count}__"
        val (process, reader, writer) = started()
        coroutineScope {
            // A stream read cannot be interrupted; stopping the process ends it.
            val watchdog = launch {
                delay(timeout)
                process.destroyForcibly()
            }
            try {
                runInterruptible(Dispatchers.IO) {
                    // The group reads no input of ours; the newline before the marker ends a last line without one.
                    writer.write("{ $command\n} </dev/null 2>&1; printf '\\n%s %d\\n' $marker \$?\n")
                    writer.flush()
                    read(reader, marker) ?: throw AdbException(
                        if (watchdog.isCompleted) "adb shell took over $timeout" else "adb shell exited",
                    )
                }
            } catch (e: IOException) {
                stop()
                throw e as? AdbException ?: AdbException("adb shell: ${e.message}")
            } finally {
                watchdog.cancel()
            }
        }
    }

    /** The lines up to [marker]'s line and the status on it; null when the output ends first. */
    private fun read(reader: BufferedReader, marker: String): ShellResult? {
        val lines = mutableListOf<String>()
        while (true) {
            val line = reader.readLine() ?: return null
            if (line.startsWith("$marker ")) return ShellResult(lines.joinToString("\n"), line.substringAfter(' ').trim().toInt())
            lines += line
        }
    }

    private fun started(): Triple<Process, BufferedReader, Writer> {
        process?.takeIf { it.isAlive }?.let { return Triple(it, reader!!, writer!!) }
        stop()
        val started = try {
            ProcessBuilder(ADB, "-s", serial, "shell", "-T").redirectErrorStream(true).start()
        } catch (e: IOException) {
            throw AdbException("cannot start adb: ${e.message}")
        }
        process = started
        reader = started.inputStream.bufferedReader()
        writer = started.outputStream.bufferedWriter()
        return Triple(started, reader!!, writer!!)
    }

    private fun stop() {
        process?.destroyForcibly()
        process = null
        reader = null
        writer = null
    }

    override fun close() = stop()

    companion object {
        /** The `adb` of the SDK that `ANDROID_HOME` names, else the one on PATH. */
        val ADB: String by lazy {
            System.getenv("ANDROID_HOME")?.let { File(it, "platform-tools/adb") }?.takeIf { it.canExecute() }?.path ?: "adb"
        }

        /**
         * Runs `adb -s SERIAL ARGS...` on the Mac to its end, for what the device's shell cannot do (`reverse`), and
         * returns its output, standard error included.
         */
        fun host(serial: String, vararg args: String): ShellResult {
            val process = ProcessBuilder(ADB, "-s", serial, *args).redirectErrorStream(true).start()
            val output = process.inputStream.bufferedReader().readText()
            return ShellResult(output.trimEnd(), process.waitFor())
        }
    }
}
