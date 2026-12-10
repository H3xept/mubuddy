package com.leonardocascianelli.hidphone.framekit

import kotlinx.coroutines.delay
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.util.concurrent.atomic.AtomicInteger
import kotlin.time.ComparableTimeMark
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource

const val TEST_TOKEN = "secret-token"

/** JPEG stand-in: the bytes spell out the seq so tests can tell frames apart. */
fun fakeJpeg(n: Int): ByteArray = "jpeg-$n".encodeToByteArray()

/** Publishes a frame whose encoder returns `fakeJpeg(n)` and counts its runs in [counter]. */
fun publish(
    store: FrameStore,
    n: Int,
    width: Int = 590,
    height: Int = 1280,
    orientation: FrameOrientation = FrameOrientation.UP,
    counter: AtomicInteger? = null,
): Long =
    store.publish(FrameMeta(width, height, orientation)) {
        counter?.incrementAndGet()
        fakeJpeg(n)
    }

/** Parses raw request text with the real parser; null when it is no complete request. */
internal fun parse(raw: String): HttpRequest? =
    (HttpRequestParser().feed(raw.encodeToByteArray()) as? HttpRequestParser.Outcome.Request)?.request

/** A request as a client would send it, with the bearer token unless [token] is null. */
internal fun request(method: String, target: String, token: String? = TEST_TOKEN, body: String = ""): HttpRequest {
    var raw = "$method $target HTTP/1.1\r\nHost: 127.0.0.1\r\n"
    if (token != null) raw += "Authorization: Bearer $token\r\n"
    if (body.isNotEmpty()) raw += "Content-Length: ${body.encodeToByteArray().size}\r\n"
    return parse(raw + "\r\n" + body)!!
}

internal fun get(target: String, token: String? = TEST_TOKEN) = request("GET", target, token)

internal fun makeService(
    store: FrameStore = FrameStore(),
    auth: FrameAuth = FrameAuth.Token(TEST_TOKEN),
    now: () -> ComparableTimeMark = { TimeSource.Monotonic.markNow() },
    config: FrameConfig = FrameConfig(),
    onConfigChange: (FrameConfig) -> Unit = {},
    switchLan: suspend (Boolean) -> Unit = {},
) = FrameService(store, TokenAuthority(auth, now = now), ConfigController(config, onConfigChange), switchLan)

internal val Reply.response: HttpResponse?
    get() = when (this) {
        is Reply.Response -> response
        is Reply.Frame -> response
        is Reply.Stream -> null
    }

internal val Reply.status: Int? get() = response?.status

internal val Reply.jsonBody: JsonObject? get() = response?.body?.let(::jsonObject)

internal fun jsonObject(bytes: ByteArray): JsonObject? =
    runCatching { Json.parseToJsonElement(bytes.decodeToString()) as? JsonObject }.getOrNull()

internal fun JsonObject.string(key: String): String? = (get(key) as? JsonPrimitive)?.takeIf { it.isString }?.content
internal fun JsonObject.literal(key: String): String? = (get(key) as? JsonPrimitive)?.takeIf { !it.isString }?.content

/** Polls [condition] every 5 ms until it holds or [timeout] passes; virtual time under `runTest`. */
suspend fun eventually(timeout: Duration = 2.seconds, condition: suspend () -> Boolean): Boolean {
    val deadline = TimeSource.Monotonic.markNow() + timeout
    var waited = Duration.ZERO
    while (TimeSource.Monotonic.markNow() < deadline && waited < timeout) {
        if (condition()) return true
        delay(5.milliseconds)
        waited += 5.milliseconds
    }
    return condition()
}
