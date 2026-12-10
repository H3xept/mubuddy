package com.leonardocascianelli.hidphone.agentkit

import java.io.EOFException
import java.io.IOException
import java.net.ConnectException
import java.net.HttpURLConnection
import java.net.NoRouteToHostException
import java.net.PortUnreachableException
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.URI
import java.net.UnknownHostException
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * One HTTP request. [timeout] is the time one attempt may take in total (see [send]). [toString] shows the method and
 * the URL without its query, never a header: a header carries the key (AGENTS.md rule 16).
 */
class HttpRequest(
    val url: String,
    val method: String = "GET",
    val headers: Map<String, String> = emptyMap(),
    val body: ByteArray? = null,
    val timeout: Duration = 60.seconds,
) {
    /** The value of the header [name], compared without case; null when the request has none. */
    fun header(name: String): String? = headers.entries.firstOrNull { it.key.equals(name, ignoreCase = true) }?.value

    override fun toString(): String = "HttpRequest($method ${url.substringBefore('?')})"
}

/** The answer to an [HttpRequest], of any status. Header names are lower case. */
class HttpResponse(val status: Int, val headers: Map<String, String> = emptyMap(), val body: ByteArray = ByteArray(0)) {
    override fun toString(): String = "HttpResponse($status, ${body.size} bytes)"
}

/** Sends HTTP requests. [UrlConnectionTransport] is the real one; tests inject a fake. */
interface HttpTransport {
    /**
     * Sends [request] once and returns the response of any status. Throws [IOException] when the request does not
     * complete (no connection, a lost connection, [SocketTimeoutException]), and [CancellationException] when the
     * coroutine is cancelled.
     */
    suspend fun data(request: HttpRequest): HttpResponse
}

/**
 * An [HttpTransport] on [HttpURLConnection]. The blocking exchange runs on [Dispatchers.IO]; a cancelled coroutine
 * disconnects the connection, which ends a read that waits for the server.
 *
 * With [trace], each attempt adds one `http` event, also an attempt that failed or was cancelled: `host`, `path` and
 * `status` (labels; never the query or a header, either can hold a key), and `sent_bytes` (the body),
 * `received_bytes`, `connect_s`, `wait_s` (with the upload) and `download_s` as far as the attempt got. A reused connection
 * shows as `connect_s` near 0: `HttpURLConnection` does not tell.
 */
class UrlConnectionTransport(private val trace: StepTrace? = null) : HttpTransport {
    override suspend fun data(request: HttpRequest): HttpResponse = suspendCancellableCoroutine { continuation ->
        val connection = URI(request.url).toURL().openConnection() as HttpURLConnection
        continuation.invokeOnCancellation { connection.disconnect() }
        Dispatchers.IO.asExecutor().execute {
            // After a cancellation the coroutine ignores this result: it ended with the cancellation already.
            continuation.resumeWith(runCatching { exchange(connection, request) })
        }
    }

    private fun exchange(connection: HttpURLConnection, request: HttpRequest): HttpResponse {
        val start = TimeSource.Monotonic.markNow()
        val numbers = mutableMapOf<String, Double>()
        val labels = mutableMapOf<String, String>()
        URI(request.url).let { uri ->
            uri.host?.let { labels["host"] = it }
            labels["path"] = uri.rawPath.orEmpty().ifEmpty { "/" }
        }
        var mark = start
        fun lap(name: String) {
            numbers[name] = mark.elapsedNow().inWholeNanoseconds / 1e9
            mark = TimeSource.Monotonic.markNow()
        }
        try {
            // Both limit only one wait each; `send` limits the whole attempt.
            val millis = request.timeout.inWholeMilliseconds.coerceIn(1, Int.MAX_VALUE.toLong()).toInt()
            connection.connectTimeout = millis
            connection.readTimeout = millis
            connection.requestMethod = request.method
            connection.useCaches = false
            request.headers.forEach { (name, value) -> connection.setRequestProperty(name, value) }
            // Not in streaming mode: the JDK's connection then drops the body of a 401, which holds the reason.
            // So the body goes out with the request head, and `wait_s` holds its upload.
            connection.doOutput = request.body != null
            connection.connect()
            lap("connect_s")
            request.body?.let { body ->
                connection.outputStream.use { it.write(body) }
                numbers["sent_bytes"] = body.size.toDouble()
            }
            val status = connection.responseCode
            if (status < 0) throw IOException("not an HTTP response")
            labels["status"] = status.toString()
            lap("wait_s")
            val stream = if (status >= 400) connection.errorStream else connection.inputStream
            val received = stream?.use { it.readBytes() } ?: ByteArray(0)
            numbers["received_bytes"] = received.size.toDouble()
            lap("download_s")
            val headers = connection.headerFields.entries
                .filter { it.key != null }
                .associate { (name, values) -> name.lowercase() to values.joinToString(", ") }
            return HttpResponse(status, headers, received)
        } finally {
            trace?.add(TraceEvent("http", start.elapsedNow().inWholeNanoseconds / 1e9, numbers, labels))
        }
    }
}

/** The errors of [ModelClient] and [JevClient]. [message] is the text for the user; it never holds a key. */
sealed class ModelClientError(text: String) : Exception(text) {
    /** The server answered with a non-2xx status. [detail] is the API error message, or the start of the body when
     * it has none. */
    data class Http(val status: Int, val detail: String) : ModelClientError("Model server error $status: $detail")

    /** One attempt of the request took longer than the client's timeout, and so did each retry. */
    class Timeout : ModelClientError("The model server did not answer in time.") {
        override fun equals(other: Any?): Boolean = other is Timeout
        override fun hashCode(): Int = 1
        override fun toString(): String = "Timeout"
    }

    /** The request did not complete, e.g. no connection or a TLS failure. */
    data class Network(val detail: String) : ModelClientError("Cannot reach the model server: $detail")

    /** A 2xx response without the answer the client asked for. */
    data class MalformedResponse(val detail: String) : ModelClientError("Unexpected model server response: $detail")
}

/** The waits before the retries of [send]: at most two, after 1 s and 2 s. */
internal val defaultRetryDelays = listOf(1.seconds, 2.seconds)

/**
 * Sends [request] and returns the body of its 2xx response.
 *
 * Each attempt has `request.timeout` in total, and past it fails with [ModelClientError.Timeout]. A socket timeout
 * limits only the time between two bytes: a server that kept streaming held one request for 227 s. A transient
 * failure (a timeout, a lost connection, HTTP 429, 502, 503 or 529) is sent again after each of [retryDelays], so at
 * most twice by default. A cancelled coroutine gets no retry: its delay throws.
 * Throws [ModelClientError], or [CancellationException] when the coroutine is cancelled.
 */
internal suspend fun HttpTransport.send(request: HttpRequest, retryDelays: List<Duration> = defaultRetryDelays): ByteArray {
    val delays = retryDelays.iterator()
    while (true) {
        try {
            return sendOnce(request)
        } catch (failure: Failure) {
            if (!failure.transient || !delays.hasNext()) throw failure.error
            delay(delays.next())
        }
    }
}

private suspend fun HttpTransport.sendOnce(request: HttpRequest): ByteArray =
    withTimeoutOrNull(request.timeout) { receive(request) } ?: throw Failure(ModelClientError.Timeout(), transient = true)

private suspend fun HttpTransport.receive(request: HttpRequest): ByteArray {
    val response = try {
        data(request)
    } catch (cancellation: CancellationException) {
        throw cancellation
    } catch (error: Exception) {
        // A connection closed by a cancellation throws an IOException; the cancellation is what happened.
        currentCoroutineContext().ensureActive()
        throw when {
            error is SocketTimeoutException -> Failure(ModelClientError.Timeout(), transient = true)
            error.isConnectionLost -> Failure(ModelClientError.Network(error.text), transient = true)
            else -> Failure(ModelClientError.Network(error.text))
        }
    }
    if (response.status !in 200..299) {
        throw Failure(
            ModelClientError.Http(response.status, request.errorMessage(response.body)),
            transient = response.status in listOf(429, 502, 503, 529),
        )
    }
    return response.body
}

/** A connection that broke after it was made. A connection that was never made (refused, no route) is no such case:
 * the server is not there, and a retry a second later finds the same. */
private val Exception.isConnectionLost: Boolean
    get() = when (this) {
        is ConnectException, is NoRouteToHostException, is PortUnreachableException -> false
        is SocketException, is EOFException -> true
        else -> message?.contains("unexpected end of stream", ignoreCase = true) == true
    }

/** The text of a failed request for the user. */
private val Exception.text: String
    get() {
        val message = message?.takeIf { it.isNotBlank() }
        return when {
            this is UnknownHostException -> "unknown host ${message.orEmpty()}".trim()
            message != null -> message
            else -> javaClass.simpleName
        }
    }

/** The key values that this request carries: the `Authorization` value without `Bearer `, and `x-api-key`. */
private val HttpRequest.credentials: List<String>
    get() = listOfNotNull(header("Authorization")?.removePrefix("Bearer "), header("x-api-key")).filter { it.isNotEmpty() }

/**
 * [text] with each key of this request replaced by `<key>`. A provider can echo the key that it got, with any status,
 * and every provider text can reach an error, the run log and the screen (AGENTS.md rule 16).
 */
internal fun HttpRequest.hideKeys(text: String): String =
    credentials.fold(text) { result, secret -> result.replace(secret, "<key>") }

/**
 * [bodyMessage] of a response to this request, with its keys hidden. The body is cleaned before the cut to 300
 * characters, which could split a key, and the message again after JSON decoding, which could unescape one.
 */
internal fun HttpRequest.errorMessage(data: ByteArray): String =
    hideKeys(bodyMessage(hideKeys(data.decodeToString()).encodeToByteArray()))

/** One failed attempt of [send], and whether a later attempt can succeed. */
private class Failure(val error: ModelClientError, val transient: Boolean = false) : Exception(null, null, false, false)

/** The JSON reader of the server answers: a field this code does not know is no error. */
internal val wireJson = Json { ignoreUnknownKeys = true }

/**
 * The message of a JSON error body: a string `error`, `message` or `detail`, or the `message` of an `error` or
 * `detail` object (OpenAI, proxies, TypeSafe). Else the body text, cut to 300 characters. It can hold a key: callers
 * use [HttpRequest.errorMessage].
 */
private fun bodyMessage(data: ByteArray): String {
    val text = data.decodeToString()
    val body = runCatching { wireJson.parseToJsonElement(text) }.getOrNull() as? JsonObject
    if (body != null) {
        for (key in listOf("error", "message", "detail")) {
            val value = body[key]
            val message = (value as? JsonPrimitive) ?: ((value as? JsonObject)?.get("message") as? JsonPrimitive)
            if (message != null && message.isString) return message.content
        }
    }
    val trimmed = text.trim()
    if (trimmed.isEmpty()) return "empty body"
    return if (trimmed.length > 300) trimmed.take(300) + "..." else trimmed
}

/** A GET of `{baseUrl}/{path}` that accepts JSON and carries the key. */
internal fun Endpoint.jsonGet(path: String, timeout: Duration): HttpRequest =
    HttpRequest(url(path), "GET", headers(), timeout = timeout)

/** A JSON POST of [body] to `{baseUrl}/{path}` that carries the key. */
internal fun Endpoint.jsonPost(path: String, timeout: Duration, body: ByteArray): HttpRequest =
    HttpRequest(url(path), "POST", headers() + ("Content-Type" to "application/json"), body, timeout)

/**
 * `{baseUrl}/{path}`: [path] goes after the path of [Endpoint.baseUrl], and its query stays, as Foundation's
 * `URL.appending(path:)` joins them; a fragment goes, because it never reaches a server. A base that does not parse
 * as a URL with a host is joined as text, and the transport reports it.
 */
private fun Endpoint.url(path: String): String {
    val base = runCatching { URI(baseUrl) }.getOrNull()
    if (base?.scheme == null || base.rawAuthority == null) return baseUrl.trimEnd('/') + "/" + path
    val query = base.rawQuery?.let { "?$it" }.orEmpty()
    return "${base.scheme}://${base.rawAuthority}${base.rawPath.orEmpty().trimEnd('/')}/$path$query"
}

private fun Endpoint.headers(): Map<String, String> = buildMap {
    put("Accept", "application/json")
    if (apiKey.isNotEmpty()) put("Authorization", "Bearer $apiKey")
}
