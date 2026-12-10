package com.leonardocascianelli.hidphone.run

import java.io.File
import java.io.IOException
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** The run logs on the phone: one directory per run under a root, named by its start. */
object RunDirectory {
    /**
     * A name for a new run's directory under [root], after the older runs beyond [kept] are deleted, so that [kept]
     * runs remain with the new one. The names sort by time, and the milliseconds keep two runs in one second apart.
     * A file such as the index.html of an export is not a run, so it neither counts nor goes. The directory itself is
     * left to `RunRecorder`.
     */
    fun next(root: File, kept: Int, now: Date = Date()): File {
        if (!root.isDirectory && !root.mkdirs()) throw IOException("cannot create ${root.path}")
        val runs = root.listFiles { file -> file.isDirectory && !file.isHidden }.orEmpty().sortedBy { it.name }
        for (run in runs.dropLast(kept - 1)) {
            if (!run.deleteRecursively()) throw IOException("cannot delete ${run.path}")
        }
        return File(root, SimpleDateFormat("yyyyMMdd-HHmmss-SSS", Locale.US).format(now))
    }
}
