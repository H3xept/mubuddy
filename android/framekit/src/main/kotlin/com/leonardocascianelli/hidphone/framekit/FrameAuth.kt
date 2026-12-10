package com.leonardocascianelli.hidphone.framekit

import java.security.SecureRandom
import kotlin.time.ComparableTimeMark
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

/** Where the server's token comes from. */
sealed interface FrameAuth {
    /** A token the app keeps (`capture.FrameToken`). `POST /claim` always gets `403`. */
    data class Token(val token: String) : FrameAuth

    /** Claim fallback: within the claim window after `start()`, the first `POST /claim` gets a fresh token. */
    data object Claim : FrameAuth

    companion object {
        private val random = SecureRandom()

        /** 256 random bits as 64 lowercase hex digits, from the OS CSPRNG. */
        fun randomToken(): String {
            val bytes = ByteArray(32).also(random::nextBytes)
            return bytes.joinToString("") { "%02x".format(it) }
        }
    }
}

/** Checks request tokens and runs the claim window. */
internal class TokenAuthority(
    auth: FrameAuth,
    claimWindow: Duration = 10.seconds,
    private val now: () -> ComparableTimeMark,
) {
    private val lock = Any()
    private var token: String?
    private val claimDeadline: ComparableTimeMark?

    init {
        when (auth) {
            is FrameAuth.Token -> {
                token = auth.token.ifEmpty { null }
                claimDeadline = null
            }
            FrameAuth.Claim -> {
                token = null
                claimDeadline = now() + claimWindow
            }
        }
    }

    /** The token for the first claim inside the window; `null` (answer `403`) for every other claim. */
    fun claim(): String? {
        val deadline = claimDeadline ?: return null
        if (now() >= deadline) return null
        val fresh = FrameAuth.randomToken()
        return synchronized(lock) {
            if (token != null) return null
            token = fresh
            fresh
        }
    }

    /** True if the request carries the token in `Authorization: Bearer` or in `?t=`. */
    fun authorizes(request: HttpRequest): Boolean {
        val expected = synchronized(lock) { token } ?: return false
        val bearer = request.header("authorization")?.let(::bearerToken)
        if (bearer != null && constantTimeEqual(bearer, expected)) return true
        val query = request.query["t"]
        return query != null && constantTimeEqual(query, expected)
    }

    companion object {
        fun bearerToken(header: String): String? {
            val space = header.indexOf(' ')
            if (space < 0 || !header.substring(0, space).equals("bearer", ignoreCase = true)) return null
            return header.substring(space + 1).trim().ifEmpty { null }
        }

        /** Compares every byte when the lengths match, so the time taken does not reveal where the first difference is. */
        fun constantTimeEqual(a: String, b: String): Boolean {
            val x = a.encodeToByteArray()
            val y = b.encodeToByteArray()
            if (x.size != y.size) return false
            var difference = 0
            for (i in x.indices) difference = difference or (x[i].toInt() xor y[i].toInt())
            return difference == 0
        }
    }
}
