package com.leonardocascianelli.hidphone.model

import android.content.Context
import com.leonardocascianelli.hidphone.agentkit.ControlMethod
import com.leonardocascianelli.hidphone.agentkit.Endpoint
import com.leonardocascianelli.hidphone.agentkit.ModelRole
import com.leonardocascianelli.hidphone.agentkit.ModelSettings
import com.leonardocascianelli.hidphone.agentkit.ReasoningEffort
import com.leonardocascianelli.hidphone.platform.KeyStore
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

/**
 * The agent's control method and model endpoints, kept across launches. App-private preferences hold the method and
 * each endpoint without its key; [KeyStore] holds each role's key. Every change saves at once.
 */
class AgentSettings(context: Context) {
    private val prefs = context.getSharedPreferences("agent", Context.MODE_PRIVATE)
    private val keys = KeyStore(context)

    private val methods = MutableStateFlow(
        prefs.getString(METHOD_KEY, null)?.let(ControlMethod::ofWire) ?: ControlMethod.DEFAULT,
    )
    val method: StateFlow<ControlMethod> = methods.asStateFlow()

    private val endpoints = MutableStateFlow(
        ModelRole.entries.fold(ModelSettings()) { models, role ->
            val stored = prefs.getString(endpointKey(role), null)?.let(::decode) ?: role.defaultEndpoint
            models.with(role, stored.copy(apiKey = keys.key(role)))
        },
    )

    /** The endpoint of each role, keys included. */
    val models: StateFlow<ModelSettings> = endpoints.asStateFlow()

    private val unsaved = MutableStateFlow(emptySet<ModelRole>())

    /** The roles whose last key change the Keystore refused. Such a key works until the app quits. */
    val unsavedKeys: StateFlow<Set<ModelRole>> = unsaved.asStateFlow()

    fun setMethod(method: ControlMethod) {
        methods.value = method
        prefs.edit().putString(METHOD_KEY, method.wire).apply()
    }

    fun setEndpoint(role: ModelRole, endpoint: Endpoint) {
        val old = endpoints.value[role]
        if (endpoint == old) return
        endpoints.update { it.with(role, endpoint) }
        prefs.edit().putString(endpointKey(role), encode(endpoint)).apply()
        if (endpoint.apiKey != old.apiKey) {
            val saved = keys.set(role, endpoint.apiKey)
            unsaved.update { if (saved) it - role else it + role }
        }
    }

    /** An endpoint as stored: every field but the key. */
    @Serializable
    private data class Stored(
        val baseUrl: String,
        val model: String,
        val reasoningEffort: String? = null,
        val maxTokens: Int? = null,
        val jsonMode: Boolean = false,
    )

    private fun encode(endpoint: Endpoint): String = Json.encodeToString(
        Stored.serializer(),
        Stored(endpoint.baseUrl, endpoint.model, endpoint.reasoningEffort?.wire, endpoint.maxTokens, endpoint.jsonMode),
    )

    private fun decode(text: String): Endpoint? = try {
        val stored = json.decodeFromString(Stored.serializer(), text)
        Endpoint(
            stored.baseUrl,
            stored.model,
            reasoningEffort = stored.reasoningEffort?.let(ReasoningEffort::ofWire),
            maxTokens = stored.maxTokens,
            jsonMode = stored.jsonMode,
        )
    } catch (_: SerializationException) {
        null
    } catch (_: IllegalArgumentException) {
        null
    }

    private companion object {
        const val METHOD_KEY = "agentMethod"
        val json = Json { ignoreUnknownKeys = true }

        fun endpointKey(role: ModelRole): String = "agentEndpoint.${role.wire}"
    }
}
