package com.leonardocascianelli.hidphone.framekit

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.flow
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.ProtocolException
import java.net.URI
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

/** An answer from the frame API with a status outside 200 to 299, and the text of its `{"error": ...}` body. */
class FrameApiError(val status: Int, message: String) : Exception(message) {
    override val message: String get() = super.message.orEmpty()

    override fun equals(other: Any?): Boolean = other is FrameApiError && status == other.status && message == other.message

    override fun hashCode(): Int = 31 * status + message.hashCode()

    override fun toString(): String = "FrameApiError($status, $message)"
}

/** A JPEG from `/frame.jpg` with the values of its `X-Frame-*` headers. */
class JpegFrame(
    val seq: Long,
    /** Time from the capture to the answer, as the server measured it. */
    val ageMs: Int,
    val width: Int,
    val height: Int,
    /** The orientation of the phone at the capture. */
    val orientation: FrameOrientation,
    val jpeg: ByteArray,
) {
    override fun equals(other: Any?): Boolean = other is JpegFrame && seq == other.seq && ageMs == other.ageMs &&
        width == other.width && height == other.height && orientation == other.orientation &&
        jpeg.contentEquals(other.jpeg)

    override fun hashCode(): Int = (((seq.hashCode() * 31 + ageMs) * 31 + width) * 31 + height) * 31 + orientation.hashCode()

    override fun toString(): String =
        "JpegFrame(seq=$seq, ${width}x$height, ${orientation.wire}, ageMs=$ageMs, ${jpeg.size} bytes)"
}

/**
 * Calls the frame API (`docs/protocol.md` section 2). The app uses it over 127.0.0.1.
 * A call throws an `IOException` (a `java.net.ConnectException` when no server listens, which means that no capture
 * runs) and [FrameApiError] when the server rejects the request.
 */
class FrameClient(
    host: String = "127.0.0.1",
    port: Int = FrameServer.DEFAULT_PORT,
    /** Sent as `Authorization: Bearer`. [claim] needs none. */
    val token: String? = null,
) {
    private val base = "http://${if (':' in host) "[$host]" else host}:$port"

    suspend fun status(): FrameStatus = FrameJson.decodeFromString(FrameStatus.serializer(), send("GET", "/status").text)

    /** Sends every config field and returns the config the server now has. */
    suspend fun configure(config: FrameConfig): FrameConfig {
        val body = FrameJson.encodeToString(FrameConfig.serializer(), config).encodeToByteArray()
        return FrameJson.decodeFromString(FrameConfig.serializer(), send("POST", "/config", body).text)
    }

    /** Claims the token of a server that runs with [FrameAuth.Claim]. Throws a `403` error once the token is taken or the window is over. */
    suspend fun claim(): String {
        val body = Json.parseToJsonElement(send("POST", "/claim", ByteArray(0)).text)
        return ((body as? JsonObject)?.get("token") as? JsonPrimitive)?.content
            ?: throw ProtocolException("the claim answer has no token")
    }

    /** The latest frame as a JPEG. Throws a `503` error while the capture has no frame yet. */
    suspend fun frame(): ByteArray = send("GET", "/frame.jpg").body

    /**
     * The long poll: the first frame with a seq above [after], or null when none arrives within [wait].
     * The server answers with the latest frame, so frames that arrived before the call count too.
     * [wait] is rounded up to whole milliseconds and must not exceed [MAX_WAIT]; the server rejects a longer one with `400`.
     * `frame(0, Duration.ZERO)` returns the latest frame with its headers, or null before the first frame.
     */
    suspend fun frame(after: Long, wait: Duration): JpegFrame? {
        val waitMs = (wait.inWholeNanoseconds + 999_999) / 1_000_000
        val answer = send("GET", "/frame.jpg?after=$after&wait=$waitMs", readTimeout = wait + READ_TIMEOUT)
        if (answer.status == 204) return null
        fun text(name: String): String = answer.headers["x-frame-$name"] ?: throw ProtocolException("no X-Frame-$name header")
        fun number(name: String): Long = text(name).toLongOrNull() ?: throw ProtocolException("no X-Frame-$name header")
        val orientation = text("orientation").let { wire -> FrameOrientation.entries.firstOrNull { it.wire == wire } }
            ?: throw ProtocolException("no X-Frame-orientation header")
        return JpegFrame(
            number("seq"),
            number("age-ms").toInt(),
            number("width").toInt(),
            number("height").toInt(),
            orientation,
            answer.body,
        )
    }

    /**
     * The frames of `/stream` as JPEGs, at most [fps] per second. Collecting opens the connection; the connection
     * closes when the collector stops. A collector that is slower than the stream gets the newest frame and skips the
     * ones in between. The flow ends when the server closes the stream. It throws [FrameApiError] when the server
     * rejects the request and an `IOException` when the connection fails.
     */
    fun stream(fps: Int = 5): Flow<ByteArray> = flow {
        val connection = open("GET", "/stream?fps=$fps", readTimeout = Duration.ZERO)
        try {
            val input = blockingIo(connection::disconnect) {
                val status = connection.responseCode
                if (status !in 200..299) throw apiError(status, connection.errorStream?.use { it.readBytes() })
                BufferedInputStream(connection.inputStream)
            }
            val parts = MultipartReader(input)
            while (true) {
                val part = blockingIo(connection::disconnect) { parts.next() } ?: break
                emit(part)
            }
        } finally {
            connection.disconnect()
        }
    }.conflate()

    private class Answer(val status: Int, val headers: Map<String, String>, val body: ByteArray) {
        val text: String get() = body.decodeToString()
    }

    /** Throws [FrameApiError] for a status outside 200 to 299. */
    private suspend fun send(
        method: String,
        target: String,
        body: ByteArray? = null,
        readTimeout: Duration = READ_TIMEOUT,
    ): Answer {
        val connection = open(method, target, readTimeout)
        return blockingIo(connection::disconnect) {
            try {
                if (body != null) {
                    connection.doOutput = true
                    connection.setFixedLengthStreamingMode(body.size)
                    connection.outputStream.use { it.write(body) }
                }
                val status = connection.responseCode
                if (status !in 200..299) throw apiError(status, connection.errorStream?.use { it.readBytes() })
                val headers = connection.headerFields.entries
                    .filter { it.key != null }
                    .associate { it.key.lowercase() to it.value.last() }
                Answer(status, headers, connection.inputStream.use { it.readBytes() })
            } finally {
                connection.disconnect()
            }
        }
    }

    private fun open(method: String, target: String, readTimeout: Duration): HttpURLConnection =
        (URI(base + target).toURL().openConnection() as HttpURLConnection).apply {
            requestMethod = method
            // No cache: every answer is live state.
            useCaches = false
            instanceFollowRedirects = false
            connectTimeout = CONNECT_TIMEOUT.inWholeMilliseconds.toInt()
            // The server sends nothing while the screen does not change, so a stream's silence is not a failure.
            this.readTimeout = readTimeout.inWholeMilliseconds.toInt()
            token?.let { setRequestProperty("Authorization", "Bearer $it") }
        }

    private fun apiError(status: Int, body: ByteArray?): FrameApiError {
        val message = try {
            ((Json.parseToJsonElement(body?.decodeToString().orEmpty()) as? JsonObject)?.get("error") as? JsonPrimitive)?.content
        } catch (_: Exception) {
            null
        }
        return FrameApiError(status, message.orEmpty())
    }

    companion object {
        /** The longest `wait` that the server accepts in one long poll. */
        val MAX_WAIT: Duration = FrameService.MAX_WAIT_MS.milliseconds

        private val CONNECT_TIMEOUT = 5.seconds
        private val READ_TIMEOUT = 30.seconds
    }
}

/**
 * Splits a `multipart/x-mixed-replace; boundary=frame` body into the bodies of its parts, by each part's
 * `Content-Length`.
 */
private class MultipartReader(private val input: InputStream) {
    /** The next part's body, or null when the stream ends between two parts. */
    fun next(): ByteArray? {
        var line = readLine() ?: return null
        while (line.isEmpty()) line = readLine() ?: return null
        if (line != "--frame") throw ProtocolException("expected a part boundary, got \"$line\"")
        var length = -1
        while (true) {
            val header = readLine() ?: throw EOFException("the stream ended inside a part head")
            if (header.isEmpty()) break
            val colon = header.indexOf(':')
            if (colon > 0 && header.substring(0, colon).trim().equals("Content-Length", ignoreCase = true)) {
                length = header.substring(colon + 1).trim().toIntOrNull() ?: -1
            }
        }
        if (length < 0) throw ProtocolException("a part has no Content-Length")
        val body = ByteArray(length)
        var read = 0
        while (read < length) {
            val count = input.read(body, read, length - read)
            if (count < 0) throw EOFException("the stream ended inside a part")
            read += count
        }
        return body
    }

    /** A line without its CRLF, or null at the end of the stream before any byte. */
    private fun readLine(): String? {
        val line = ByteArrayOutputStream()
        while (true) {
            val b = input.read()
            if (b < 0) return if (line.size() == 0) null else throw EOFException("the stream ended inside a line")
            if (b == '\n'.code) break
            line.write(b)
        }
        return line.toByteArray().toString(Charsets.ISO_8859_1).removeSuffix("\r")
    }
}
