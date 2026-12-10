package com.leonardocascianelli.hidphone.agentkit

import java.net.URI

/**
 * Where one model is served, and how the chat role asks it.
 *
 * [baseUrl] is the API root, e.g. `https://openrouter.ai/api/v1`; a client appends its own path. [apiKey] goes out as
 * `Authorization: Bearer <apiKey>`; an empty key sends no such header. The app keeps keys in the Android Keystore,
 * never with the rest of the endpoint. [reasoningEffort] goes out as `"reasoning": {"effort": ...}`; null sends
 * nothing. [maxTokens] goes out as `"max_tokens"`; null sends nothing. [jsonMode] sends
 * `"response_format": {"type": "json_object"}`, which some servers refuse (404).
 */
data class Endpoint(
    val baseUrl: String,
    val model: String,
    val apiKey: String = "",
    val reasoningEffort: ReasoningEffort? = null,
    val maxTokens: Int? = null,
    val jsonMode: Boolean = false,
) {
    /**
     * False for a server on a loopback address (`localhost`, 127.0.0.0/8, `::1`), at a `.local` name, or at a private
     * IPv4 address (10/8, 172.16/12, 192.168/16): a server on the user's own network usually takes no key. True for
     * every other host, e.g. the OpenRouter default, which refuses a request without one.
     */
    val needsKey: Boolean
        get() {
            val host = runCatching { URI(baseUrl).host }.getOrNull()?.lowercase()?.removeSurrounding("[", "]")
                ?: return true
            if (host == "localhost" || host == "::1" || host.endsWith(".local")) return false
            val parts = host.split(".").mapNotNull { it.toIntOrNull()?.takeIf { v -> v in 0..255 } }
            if (parts.size != 4 || host.split(".").size != 4) return true
            return !(parts[0] == 127 || parts[0] == 10 || (parts[0] == 172 && parts[1] in 16..31) ||
                (parts[0] == 192 && parts[1] == 168))
        }

    /** The key never shows in a description: a log line must not leak it (AGENTS.md rule 16). */
    override fun toString(): String =
        "Endpoint(baseUrl=$baseUrl, model=$model, apiKey=${if (apiKey.isEmpty()) "none" else "<redacted>"}, " +
            "reasoningEffort=${reasoningEffort?.wire}, maxTokens=$maxTokens, jsonMode=$jsonMode)"
}

/**
 * How long a reasoning model thinks before it answers. [wire] is the value the server gets. Some models refuse
 * `none` with 400 "Reasoning is mandatory"; `minimal` works on every model that was measured.
 */
enum class ReasoningEffort(val wire: String) {
    OFF("none"), MINIMAL("minimal"), LOW("low"), MEDIUM("medium"), HIGH("high");

    companion object {
        fun ofWire(wire: String): ReasoningEffort? = entries.firstOrNull { it.wire == wire }
    }
}

/** A job that a model does for the agent. Each role has one endpoint in [ModelSettings]. [wire] is the stored name. */
enum class ModelRole(val wire: String) {
    /** Reads the screenshot and chooses the next action: any OpenAI-compatible chat server with image input. */
    CHAT("chat"),

    /** Finds a described element on the screenshot: TypeSafe's question-answering model. */
    JEV("jev");

    val title: String
        get() = when (this) {
            CHAT -> "Chat model"
            JEV -> "Jev"
        }

    /** One line for the settings screen: what the model does and which API the server must speak. */
    val summary: String
        get() = when (this) {
            CHAT -> "Chooses each action. Any OpenAI-compatible server with image input."
            JEV -> "Finds the element to tap. A TypeSafe key."
        }

    /** What a fresh install shows. The key is empty. Jev takes none of the chat options. */
    val defaultEndpoint: Endpoint
        get() = when (this) {
            CHAT -> Endpoint("https://openrouter.ai/api/v1", "z-ai/glm-5.4", jsonMode = true)
            JEV -> Endpoint("https://api.typesafe.ai/v1", "jev-1.14.0")
        }

    companion object {
        fun ofWire(wire: String): ModelRole? = entries.firstOrNull { it.wire == wire }
    }
}

/** The endpoint of each role. A role that was never set has its default endpoint. */
data class ModelSettings(private val endpoints: Map<ModelRole, Endpoint> = emptyMap()) {
    operator fun get(role: ModelRole): Endpoint = endpoints[role] ?: role.defaultEndpoint

    fun with(role: ModelRole, endpoint: Endpoint): ModelSettings = ModelSettings(endpoints + (role to endpoint))

    /** The [roles] that cannot work yet: no model name, or no key where the endpoint needs one. */
    fun missing(roles: List<ModelRole>): List<ModelRole> = roles.filter { role ->
        val endpoint = get(role)
        endpoint.model.isEmpty() || (endpoint.needsKey && endpoint.apiKey.isEmpty())
    }
}
