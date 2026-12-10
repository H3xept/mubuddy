package com.leonardocascianelli.hidphone.agentkit

import kotlin.time.Duration.Companion.seconds
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * One model that the settings screen offers for a role. [id] is the name that goes into `Endpoint.model`; [name] the
 * server's display name, or the [id] when the server gives none; [detail] one line under the name, or null.
 */
data class ModelOption(val id: String, val name: String = id, val detail: String? = null)

/**
 * The models that [endpoint]'s server offers for this role, for the settings screen's model picker.
 *
 * It sends `GET {baseUrl}/models` with the key. A chat server answers in the OpenAI shape (`data`, each with an `id`);
 * the list keeps a model only when it takes images and writes text, as far as the server says: OpenRouter gives
 * `architecture.input_modalities`, while a local server such as Ollama gives none, and then every model stays.
 * TypeSafe answers with `models`, each with a `name` and a `description`, and lists only its aliases.
 *
 * Two names come first when the server does not list them: the role's default model, when [endpoint] is on the
 * default server (TypeSafe takes the pinned `jev-1.14.0` without listing it), and `endpoint.model`, so the picker
 * always shows the current choice. The server's list follows in its own order. The request is not retried, so the
 * list takes at most 30 s. Throws [ModelClientError].
 */
suspend fun ModelRole.models(endpoint: Endpoint, transport: HttpTransport = UrlConnectionTransport()): List<ModelOption> {
    val data = transport.send(endpoint.jsonGet("models", 30.seconds), retryDelays = emptyList())
    val listed = try {
        val text = data.decodeToString()
        when (this) {
            ModelRole.CHAT -> wireJson.decodeFromString(ChatModelList.serializer(), text).data
                .filter { it.architecture?.takesImagesAndWritesText ?: true }
                .map { ModelOption(it.id, it.name ?: it.id) }
            ModelRole.JEV -> wireJson.decodeFromString(JevModelList.serializer(), text).models
                .map { ModelOption(it.name, detail = it.description) }
        }
    } catch (_: IllegalArgumentException) {
        throw ModelClientError.MalformedResponse("no model list in the answer")
    }

    val unlisted = mutableListOf<ModelOption>()
    fun addUnlisted(id: String, detail: String) {
        if (id.isEmpty() || listed.any { it.id == id } || unlisted.any { it.id == id }) return
        unlisted += ModelOption(id, detail = detail)
    }
    if (endpoint.baseUrl == defaultEndpoint.baseUrl) {
        addUnlisted(defaultEndpoint.model, "The default. The server takes it but does not list it.")
    }
    addUnlisted(endpoint.model, "The current choice. The server does not list it.")
    return unlisted + listed
}

@Serializable
private class ChatModelList(val data: List<Model>) {
    @Serializable
    class Model(val id: String, val name: String? = null, val architecture: Architecture? = null)

    @Serializable
    class Architecture(
        @SerialName("input_modalities") val inputModalities: List<String>? = null,
        @SerialName("output_modalities") val outputModalities: List<String>? = null,
    ) {
        val takesImagesAndWritesText: Boolean
            get() = (inputModalities?.contains("image") ?: true) && (outputModalities?.contains("text") ?: true)
    }
}

@Serializable
private class JevModelList(val models: List<Model>) {
    @Serializable
    class Model(val name: String, val description: String? = null)
}
