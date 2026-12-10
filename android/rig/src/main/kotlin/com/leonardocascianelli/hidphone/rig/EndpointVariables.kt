package com.leonardocascianelli.hidphone.rig

import com.leonardocascianelli.hidphone.agentkit.ControlMethod
import com.leonardocascianelli.hidphone.agentkit.ModelRole
import com.leonardocascianelli.hidphone.agentkit.ModelSettings
import com.leonardocascianelli.hidphone.agentkit.ReasoningEffort
import java.net.URI

// The port of ios/Sim/Sources/SimRig/EndpointVariables.swift.

/**
 * The environment variables of one role's endpoint: its server, its model, its key, and for the chat role its
 * options. Jev sends none of the options, so it has no variables for them.
 */
class EndpointVariables(role: ModelRole) {
    private val prefix = "HIDPHONE_${role.wire.uppercase()}_"
    val url = prefix + "URL"
    val model = prefix + "MODEL"
    val key = prefix + "KEY"
    /** Read when [key] is unset: the chat role's default server is OpenRouter. */
    val fallbackKey: String? = if (role == ModelRole.CHAT) "OPENROUTER_API_KEY" else null
    /** `none`, `minimal`, `low`, `medium` or `high`. */
    val effort: String? = if (role == ModelRole.CHAT) prefix + "EFFORT" else null
    /** A positive integer. */
    val maxTokens: String? = if (role == ModelRole.CHAT) prefix + "MAX_TOKENS" else null
    /** `1` or `0`. */
    val json: String? = if (role == ModelRole.CHAT) prefix + "JSON" else null

    /** The lines of the usage text. */
    val usage: List<String>
        get() = buildList {
            add("$url, $model, $key" + (fallbackKey?.let { " (else $it)" } ?: ""))
            if (effort != null && maxTokens != null && json != null) {
                add("$effort ($EFFORTS), $maxTokens (a positive integer), $json (1 or 0)")
            }
        }
}

private val EFFORTS = ReasoningEffort.entries.joinToString(", ") { it.wire }

/** A variable whose value the run cannot use. The message names the variable. */
class EndpointVariableError(message: String) : Exception(message)

/**
 * The endpoints that [environment] sets: Swift's `ModelSettings(environment:)`. An unset variable keeps the default
 * endpoint's value; a key that is unset stays empty. Throws [EndpointVariableError] for a value the run cannot use.
 */
fun modelSettings(environment: Map<String, String>): ModelSettings {
    var settings = ModelSettings()
    for (role in ModelRole.entries) {
        val names = EndpointVariables(role)
        var endpoint = settings[role]
        environment[names.url]?.let { text ->
            if (text.isEmpty() || runCatching { URI(text) }.getOrNull()?.scheme == null) {
                throw EndpointVariableError("${names.url} is not a URL")
            }
            endpoint = endpoint.copy(baseUrl = text)
        }
        endpoint = endpoint.copy(
            model = environment[names.model] ?: endpoint.model,
            apiKey = environment[names.key] ?: names.fallbackKey?.let { environment[it] } ?: "",
        )
        names.effort?.let { name ->
            environment[name]?.let { text ->
                val effort = ReasoningEffort.ofWire(text) ?: throw EndpointVariableError("$name is not one of $EFFORTS")
                endpoint = endpoint.copy(reasoningEffort = effort)
            }
        }
        names.maxTokens?.let { name ->
            environment[name]?.let { text ->
                val limit = text.toIntOrNull()?.takeIf { it > 0 }
                    ?: throw EndpointVariableError("$name is not a positive integer")
                endpoint = endpoint.copy(maxTokens = limit)
            }
        }
        names.json?.let { name ->
            environment[name]?.let { text ->
                endpoint = endpoint.copy(
                    jsonMode = when (text) {
                        "1" -> true
                        "0" -> false
                        else -> throw EndpointVariableError("$name is not 1 or 0")
                    },
                )
            }
        }
        settings = settings.with(role, endpoint)
    }
    return settings
}

/** The hint for each role that [method] needs and that cannot work yet: `model needs Chat model: set HIDPHONE_CHAT_KEY`. */
fun ModelSettings.missingHints(method: ControlMethod): List<String> = missing(method.needs).map { role ->
    val names = EndpointVariables(role)
    "${method.wire} needs ${role.title}: set ${if (this[role].model.isEmpty()) names.model else names.key}"
}
