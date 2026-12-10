package com.leonardocascianelli.hidphone.agentkit

import java.io.File
import java.io.IOException
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/**
 * Packs run logs as one zip file to take off the phone: each run directory with its report, its step log and its
 * screenshots. The zip goes into the directory `into`, whose zip files the next export deletes. Each call throws an
 * [IOException] when a file cannot be read or written.
 */
object RunExport {
    /** Writes report.html into the run directory, then zips the directory as `<directory name>.zip` in [into]. */
    fun archive(run: File, into: File): File {
        RunReport.write(RunLog(run))
        return zip(run, run.name, into)
    }

    /**
     * Writes report.html into each run directory under [runs] and index.html into [runs], then zips [runs] as
     * `<name>.zip` in [into].
     */
    fun archive(runs: File, name: String, into: File): File {
        val logs = RunLog.all(runs)
        for (log in logs) RunReport.write(log)
        RunReport.writeIndex(logs, runs)
        return zip(runs, name, into)
    }

    /**
     * Zips [directory] as `<name>.zip` in [into]. The zip holds the directory itself under [name], so it unpacks into
     * one folder. A directory [into] inside [directory] stays out of the zip.
     */
    internal fun zip(directory: File, name: String, into: File): File {
        if (!into.isDirectory && !into.mkdirs()) throw IOException("cannot create ${into.path}")
        into.listFiles { file -> file.isFile && file.name.endsWith(".zip") }?.forEach { it.delete() }
        val destination = File(into, "$name.zip")
        val skipped = into.canonicalFile
        ZipOutputStream(destination.outputStream().buffered()).use { zip ->
            fun add(file: File, path: String) {
                if (file.canonicalFile == skipped) return
                if (file.isDirectory) {
                    zip.putNextEntry(ZipEntry("$path/"))
                    zip.closeEntry()
                    file.listFiles()?.sortedBy { it.name }?.forEach { add(it, "$path/${it.name}") }
                } else {
                    zip.putNextEntry(ZipEntry(path))
                    file.inputStream().use { it.copyTo(zip) }
                    zip.closeEntry()
                }
            }
            add(directory, name)
        }
        return destination
    }
}
