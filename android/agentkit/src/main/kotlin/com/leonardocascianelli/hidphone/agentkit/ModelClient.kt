package com.leonardocascianelli.hidphone.agentkit

import java.util.Base64
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject

/**
 * An OpenAI-compatible chat completions client that sends one prompt and one screenshot.
 * It posts to `{endpoint.baseUrl}/chat/completions`.
 *
 * [timeout] is the time of one attempt. [trace] gets one `chat` event per completion that got a 2xx body: the time
 * with the retries, the request's size and, when the server sends `usage`, its token counts.
 */
class ModelClient(
    val endpoint: Endpoint,
    val timeout: Duration = 60.seconds,
    private val transport: HttpTransport = UrlConnectionTransport(),
    val trace: StepTrace? = null,
) {
    /** Off for the settings screen's check, so that it takes at most one timeout. */
    internal var retries = true

    /**
     * Posts `prompt.system` as the system message and `prompt.user` plus the JPEG as a `data:image/jpeg;base64,...`
     * image in the user message. Returns the assistant text.
     *
     * Throws [ModelClientError], or `CancellationException` when the coroutine is cancelled.
     * Retries a transient failure, as [send] describes.
     */
    suspend fun complete(prompt: Prompt, jpeg: ByteArray): String {
        val request = request(prompt, jpeg)
        val start = TimeSource.Monotonic.markNow()
        val data = transport.send(request, if (retries) defaultRetryDelays else emptyList())
        val decoded = ChatReply.decode(data)
        trace?.add("chat", start, decoded?.usage.orEmpty() + ("request_bytes" to request.body!!.size.toDouble()))
        decoded ?: throw ModelClientError.MalformedResponse("no chat completion in body: ${request.errorMessage(data)}")
        // A provider can echo the key in any text of a 2xx body too, and the reply reaches the run log.
        return decoded.assistantText(request::hideKeys)
    }

    /**
     * The body carries each option that the endpoint sets and no key for one that it leaves unset, so a server that
     * does not know an option still gets the request it took before.
     */
    internal fun request(prompt: Prompt, jpeg: ByteArray): HttpRequest {
        val body = buildJsonObject {
            put("model", endpoint.model)
            putJsonArray("messages") {
                addJsonObject {
                    put("role", "system")
                    put("content", prompt.system)
                }
                addJsonObject {
                    put("role", "user")
                    putJsonArray("content") {
                        addJsonObject {
                            put("type", "text")
                            put("text", prompt.user)
                        }
                        addJsonObject {
                            put("type", "image_url")
                            putJsonObject("image_url") {
                                put("url", "data:image/jpeg;base64," + Base64.getEncoder().encodeToString(jpeg))
                            }
                        }
                    }
                }
            }
            endpoint.reasoningEffort?.let { effort -> putJsonObject("reasoning") { put("effort", effort.wire) } }
            endpoint.maxTokens?.let { put("max_tokens", it) }
            if (endpoint.jsonMode) putJsonObject("response_format") { put("type", "json_object") }
        }
        return endpoint.jsonPost("chat/completions", timeout, body.toString().encodeToByteArray())
    }
}

/** The parts of a chat completion that the client reads. */
private class ChatReply(val choices: List<Choice>, val usage: Map<String, Double>?) {
    /** [text] is null when the message has no content; [finishReason] is `"length"` when `max_tokens` ended it. */
    class Choice(val text: String?, val refusal: String?, val finishReason: String?)

    /** The assistant text, or the error that says why there is none. [hide] cleans each provider text of the keys. */
    fun assistantText(hide: (String) -> String): String {
        val choice = choices.firstOrNull() ?: throw ModelClientError.MalformedResponse("no choices")
        val text = choice.text.orEmpty()
        if (text.isNotEmpty()) return hide(text)
        if (!choice.refusal.isNullOrEmpty()) {
            throw ModelClientError.MalformedResponse("the model refused: ${hide(choice.refusal)}")
        }
        // `max_tokens` counts thinking tokens: a model that thinks past the limit returns no text at all.
        if (choice.finishReason == "length") {
            throw ModelClientError.MalformedResponse(
                "the reply limit ended the reply before its text: raise the reply limit or lower the thinking",
            )
        }
        throw ModelClientError.MalformedResponse("the assistant message has no text")
    }

    @Serializable
    private class Wire(val choices: List<WireChoice>, val usage: JsonElement? = null)

    @Serializable
    private class WireChoice(val message: WireMessage, @SerialName("finish_reason") val finishReason: String? = null)

    @Serializable
    private class WireMessage(val content: JsonElement? = null, val refusal: String? = null)

    @Serializable
    private class Part(val type: String, val text: String? = null)

    /** The token counts, and null when the server sent none or sent them in a shape that this does not read: the
     * reply's text does not depend on them. */
    @Serializable
    private class Usage(
        @SerialName("prompt_tokens") val promptTokens: Double? = null,
        @SerialName("completion_tokens") val completionTokens: Double? = null,
        @SerialName("completion_tokens_details") val details: Details? = null,
    ) {
        @Serializable
        class Details(@SerialName("reasoning_tokens") val reasoningTokens: Double? = null)

        /** The counts that the server sent, by their trace names. */
        val numbers: Map<String, Double>
            get() = buildMap {
                promptTokens?.let { put("prompt_tokens", it) }
                completionTokens?.let { put("completion_tokens", it) }
                details?.reasoningTokens?.let { put("reasoning_tokens", it) }
            }
    }

    companion object {
        /** Null when [data] is no chat completion. */
        fun decode(data: ByteArray): ChatReply? = runCatching {
            val wire = wireJson.decodeFromString(Wire.serializer(), data.decodeToString())
            val usage = wire.usage?.takeIf { it != JsonNull }?.let { element ->
                runCatching { wireJson.decodeFromJsonElement(Usage.serializer(), element).numbers }.getOrNull()
            }
            ChatReply(
                wire.choices.map { Choice(text(it.message.content), it.message.refusal, it.finishReason) },
                usage,
            )
        }.getOrNull()

        /** Most servers send a string; some send an array of `{"type": "text", "text": ...}` parts. Throws on any
         * other shape. */
        private fun text(content: JsonElement?): String? = when (content) {
            null, JsonNull -> null
            is JsonPrimitive -> if (content.isString) content.content else error("content is no text")
            is JsonArray -> content.map { wireJson.decodeFromJsonElement(Part.serializer(), it) }
                .filter { it.type == "text" }.mapNotNull { it.text }.joinToString("")
            is JsonObject -> error("content is no text")
        }
    }
}
