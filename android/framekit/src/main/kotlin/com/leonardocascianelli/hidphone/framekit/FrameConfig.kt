package com.leonardocascianelli.hidphone.framekit

import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlin.coroutines.cancellation.CancellationException

/** Capture settings the app sets with `POST /config`. The server owns [lan]; the capture applies the rest. */
@Serializable
data class FrameConfig(
    /** Kept frames per second at most, over a long time. [CaptureThrottle] gives the rule. */
    val fpsCap: Double = 5.0,
    /** Long side of served frames, in pixels. */
    val maxEdge: Int = 1280,
    /** JPEG quality, 0.1 to 1.0. */
    val quality: Double = 0.7,
    /** Whether the server also listens on the LAN address ([LanAddress]). */
    val lan: Boolean = false,
) {
    companion object {
        val fpsCapRange = 1.0..30.0
        val maxEdgeRange = 320..2560
        val qualityRange = 0.1..1.0
    }
}

/** The JSON of the frame API: every field written, unknown fields ignored when reading. */
internal val FrameJson = Json {
    encodeDefaults = true
    ignoreUnknownKeys = true
}

internal class ConfigError(override val message: String) : Exception(message)

/** A `POST /config` body: any subset of the config fields. Unknown fields, wrong types and out-of-range values are errors. */
internal data class ConfigPatch(
    val fpsCap: Double? = null,
    val maxEdge: Int? = null,
    val quality: Double? = null,
    val lan: Boolean? = null,
) {
    fun applied(to: FrameConfig): FrameConfig = to.copy(
        fpsCap = fpsCap ?: to.fpsCap,
        maxEdge = maxEdge ?: to.maxEdge,
        quality = quality ?: to.quality,
        lan = lan ?: to.lan,
    )

    companion object {
        private val fields = setOf("fpsCap", "maxEdge", "quality", "lan")

        /** Throws [ConfigError] with the text of the `400` answer. */
        fun parse(body: ByteArray): ConfigPatch {
            val json = try {
                Json.parseToJsonElement(body.decodeToString(throwOnInvalidSequence = true))
            } catch (_: SerializationException) {
                null
            } catch (_: IllegalArgumentException) {
                null
            } catch (_: CharacterCodingException) {
                null
            }
            if (json !is JsonObject) throw ConfigError("body must be a JSON object")
            json.keys.firstOrNull { it !in fields }?.let { throw ConfigError("unknown field $it") }

            // A JSON string never counts as a number or a bool, although its text may read as one.
            fun <T : Any> field(name: String, kind: String, read: (JsonPrimitive) -> T?): T? {
                val value = json[name] ?: return null
                if (value is JsonNull) return null
                val primitive = value as? JsonPrimitive
                return primitive?.takeIf { !it.isString }?.let(read) ?: throw ConfigError("$name must be $kind")
            }

            val patch = ConfigPatch(
                fpsCap = field("fpsCap", "a number") { it.doubleOrNull },
                maxEdge = field("maxEdge", "an integer") { it.intOrNull },
                quality = field("quality", "a number") { it.doubleOrNull },
                lan = field("lan", "a bool") { it.booleanOrNull },
            )
            if (patch.fpsCap != null && patch.fpsCap !in FrameConfig.fpsCapRange) {
                throw ConfigError("fpsCap must be between 1 and 30")
            }
            if (patch.maxEdge != null && patch.maxEdge !in FrameConfig.maxEdgeRange) {
                throw ConfigError("maxEdge must be between 320 and 2560")
            }
            if (patch.quality != null && patch.quality !in FrameConfig.qualityRange) {
                throw ConfigError("quality must be between 0.1 and 1.0")
            }
            return patch
        }
    }
}

/** The current config, and the `POST /config` logic: validate, switch LAN if asked, store, notify. */
internal class ConfigController(initial: FrameConfig, private val onChange: (FrameConfig) -> Unit) {
    private val lock = Any()
    private var config = initial

    val current: FrameConfig
        get() = synchronized(lock) { config }

    /**
     * Validates [body] and applies it. [switchLan] runs first when `lan` changes; if it throws, nothing changes.
     * [onChange] runs once with the new config when any value changed.
     */
    suspend fun apply(body: ByteArray, switchLan: suspend (Boolean) -> Unit): Result<FrameConfig> {
        val patch = try {
            ConfigPatch.parse(body)
        } catch (error: ConfigError) {
            return Result.failure(error)
        }
        if (patch.lan != null && patch.lan != current.lan) {
            try {
                switchLan(patch.lan)
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                return Result.failure(ConfigError("lan: ${error.message}"))
            }
        }
        return Result.success(update { patch.applied(it) })
    }

    /** Replaces the config through [change] and calls [onChange] if the value changed. */
    fun update(change: (FrameConfig) -> FrameConfig): FrameConfig {
        val (old, new) = synchronized(lock) {
            val old = config
            config = change(config)
            old to config
        }
        if (new != old) onChange(new)
        return new
    }
}
