package com.leonardocascianelli.hidphone.agentkit

import java.util.Base64
import java.util.UUID
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject

/** One typed question to Jev. Jev writes no text: it answers each question with a value. */
sealed interface JevQuestion {
    /** One of [options]. Jev gets them in this order and leans toward the first one. */
    data class Choice(val instructions: String, val options: List<String>) : JevQuestion

    /** A probability 0..1 that the answer is yes. */
    data class Noul(val instructions: String) : JevQuestion

    /** A box on the image, as fractions of its sides. */
    data class Box(val instructions: String) : JevQuestion
}

/** The body of [question] for the API. An option name says enough, so it has no description (null). */
private fun wire(question: JevQuestion): JsonObject = buildJsonObject {
    when (question) {
        is JevQuestion.Choice -> {
            put("type", "choice")
            put("instructions", question.instructions)
            putJsonObject("criteria") { question.options.distinct().forEach { put(it, JsonNull) } }
        }
        is JevQuestion.Noul -> {
            put("type", "noul")
            put("instructions", question.instructions)
        }
        is JevQuestion.Box -> {
            put("type", "box")
            put("instructions", question.instructions)
        }
    }
}

/** A Box answer: [edges] are left, top, right, bottom as fractions 0..1. [confidence] is 0 when Jev gives none: its
 * API documents `null` there. */
data class JevBox(val edges: List<Double>, val confidence: Double)

/** Jev's answers, by question name. Each accessor is null when the question had no answer of that type. */
class JevAnswers internal constructor(private val answers: Map<String, Answer>) {
    fun choice(name: String): String? = answers[name]?.choice

    fun noul(name: String): Double? = answers[name]?.noul

    fun box(name: String): JevBox? {
        val answer = answers[name] ?: return null
        val box = answer.box ?: return null
        return JevBox(listOf(box.left, box.top, box.right, box.bottom), answer.confidence ?: 0.0)
    }

    @Serializable
    internal class Answer(
        val choice: String? = null,
        val confidence: Double? = null,
        val noul: Double? = null,
        val box: Edges? = null,
    )

    @Serializable
    internal class Edges(val left: Double, val top: Double, val right: Double, val bottom: Double)

    @Serializable
    internal class Response(val answers: Map<String, Answer>)
}

/**
 * A client of TypeSafe's question-answering API: `POST {endpoint.baseUrl}/systemone`.
 * `docs/research/jev-system-one.md` describes the API; `tools/spike/jev_box.py` is a working request.
 *
 * [timeout] is the time of one attempt. [trace] gets one `jev` event per request that got a 2xx body: the time with
 * the retries, and the request's size.
 */
class JevClient(
    val endpoint: Endpoint,
    val timeout: Duration = 30.seconds,
    private val transport: HttpTransport = UrlConnectionTransport(),
    val trace: StepTrace? = null,
) {
    /** Off for the settings screen's check, so that it takes at most one timeout. */
    internal var retries = true

    /**
     * [state] values name what the questions refer to; [screen], when given, goes in as the image asset that the
     * state key "screen" points at. Always sends `TypeSafe-Danger-Zone-Images: true`, which images and Box need.
     * Jev takes an image of 280 to 1568 px per side and never resizes one.
     *
     * The state keys go out in alphabetical order. Jev's scores depend on that order: one Spotlight frame scored
     * 0.97 on a question with "screen" first and 0.22 to 0.86 with "name" first. So a threshold holds only for the
     * order that it was measured with. The questions go out in alphabetical order too.
     *
     * [op] names the caller's use in the `jev` trace event, because every request goes to one path. Pass a constant,
     * so that no model text reaches the trace.
     *
     * Throws [ModelClientError], or `CancellationException` when the coroutine is cancelled.
     * Retries a transient failure, as [send] describes.
     */
    suspend fun ask(
        state: Map<String, String>,
        screen: Screenshot?,
        questions: Map<String, JevQuestion>,
        op: String? = null,
    ): JevAnswers {
        val allState = state.toMutableMap()
        val body = buildJsonObject {
            put("model", endpoint.model)
            putJsonObject("questions") { questions.toSortedMap().forEach { (name, question) -> put(name, wire(question)) } }
            if (screen != null) {
                // The API replaces this placeholder, wherever it appears in a state string, with the asset.
                val ref = UUID.randomUUID().toString().uppercase()
                allState["screen"] = ref
                putJsonObject("assets") {
                    putJsonObject(ref) {
                        put("type", "image")
                        put("format", "jpg")
                        put("data_base64", Base64.getEncoder().encodeToString(screen.jpeg))
                    }
                }
            }
            putJsonObject("state") { allState.toSortedMap().forEach { (key, value) -> put(key, value) } }
        }.toString().encodeToByteArray()
        val request = endpoint.jsonPost("systemone", timeout, body).let {
            HttpRequest(it.url, it.method, it.headers + ("TypeSafe-Danger-Zone-Images" to "true"), it.body, it.timeout)
        }
        val start = TimeSource.Monotonic.markNow()
        val data = transport.send(request, if (retries) defaultRetryDelays else emptyList())
        trace?.add("jev", start, mapOf("request_bytes" to body.size.toDouble()), op?.let { mapOf("op" to it) }.orEmpty())
        val response = runCatching { wireJson.decodeFromString(JevAnswers.Response.serializer(), data.decodeToString()) }
            .getOrElse { throw ModelClientError.MalformedResponse("no answers in body: ${request.errorMessage(data)}") }
        return JevAnswers(response.answers)
    }
}
