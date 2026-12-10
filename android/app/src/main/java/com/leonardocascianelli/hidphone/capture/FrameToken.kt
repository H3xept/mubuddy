package com.leonardocascianelli.hidphone.capture

import android.content.Context
import com.leonardocascianelli.hidphone.framekit.FrameAuth
import java.io.File

/**
 * The frame server's token (`docs/protocol.md` section 2): 64 hex digits created on first use and kept in the app's
 * private files, so it survives restarts and only this app (and `run-as` on a debug build) can read it.
 */
object FrameToken {
    private const val FILE_NAME = "frame-token"
    private val lock = Any()

    @Volatile private var cached: String? = null

    fun get(context: Context): String {
        cached?.let { return it }
        return synchronized(lock) {
            cached ?: load(File(context.filesDir, FILE_NAME)).also { cached = it }
        }
    }

    private fun load(file: File): String {
        if (file.exists()) {
            val stored = file.readText().trim()
            if (stored.isNotEmpty()) return stored
        }
        val token = FrameAuth.randomToken()
        // Written aside and renamed, so a crash never leaves a half-written token behind.
        val partial = File(file.parentFile, "$FILE_NAME.partial")
        partial.writeText(token)
        if (!partial.renameTo(file)) {
            partial.delete()
            throw IllegalStateException("could not save the frame token")
        }
        return token
    }
}
