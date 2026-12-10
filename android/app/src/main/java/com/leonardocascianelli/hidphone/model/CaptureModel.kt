package com.leonardocascianelli.hidphone.model

import android.app.Activity
import android.content.Context
import android.content.Intent
import com.leonardocascianelli.hidphone.capture.Capture
import com.leonardocascianelli.hidphone.capture.FrameToken
import com.leonardocascianelli.hidphone.framekit.FrameApiError
import com.leonardocascianelli.hidphone.framekit.FrameClient
import com.leonardocascianelli.hidphone.framekit.FrameConfig
import com.leonardocascianelli.hidphone.framekit.FrameStatus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

sealed interface CapturePhase {
    /** No server answers on 127.0.0.1: no capture runs. */
    data object Stopped : CapturePhase

    data class Running(val status: FrameStatus) : CapturePhase

    /** A capture runs, but the server rejects this app's requests, with the reason. */
    data class Failed(val reason: String) : CapturePhase
}

/**
 * What the app knows about the screen capture. It owns the client that every screen and the agent use to reach the
 * frame server, which runs in this process (`capture.CaptureService`) but is read over loopback as on iOS.
 */
class CaptureModel(context: Context, private val scope: CoroutineScope) {
    private val context = context.applicationContext
    private val prefs = this.context.getSharedPreferences("capture", Context.MODE_PRIVATE)

    val client = FrameClient(token = FrameToken.get(this.context))

    private val phases = MutableStateFlow<CapturePhase>(CapturePhase.Stopped)
    val phase: StateFlow<CapturePhase> = phases.asStateFlow()

    private val configErrors = MutableStateFlow<String?>(null)

    /** Why the server rejected the last config, for example `lan: no Wi-Fi or hotspot address`. */
    val configError: StateFlow<String?> = configErrors.asStateFlow()

    private val configs = MutableStateFlow(savedConfig())

    /**
     * The settings the app wants, kept across launches. The server starts each capture with its defaults, so the app
     * sends these after each start.
     */
    val config: StateFlow<FrameConfig> = configs.asStateFlow()

    /** Why the last capture ended early (the system took the projection back, the server could not start), or null. */
    val captureError: StateFlow<String?> get() = Capture.error

    private val consents = Channel<Unit>(Channel.CONFLATED)

    /**
     * Each element asks the activity to launch [consentIntent] and pass the answer to [onConsent]: only an activity
     * can show the system's consent dialog. A request waits here until the activity collects it.
     */
    val consentRequests: Flow<Unit> = consents.receiveAsFlow()

    private var configSent = false
    private val sending = Mutex()

    init {
        scope.launch {
            Capture.running.collectLatest { running ->
                if (running) {
                    configSent = false
                    // The server starts a moment after the service: try until it answers, a few seconds at most.
                    repeat(START_TRIES) {
                        refresh()
                        if (phases.value is CapturePhase.Running) return@collectLatest
                        delay(500.milliseconds)
                    }
                } else {
                    phases.value = CapturePhase.Stopped
                    configSent = false
                }
            }
        }
    }

    val isRunning: Boolean get() = phases.value is CapturePhase.Running

    /** Reads `/status` once a second until the caller is cancelled: the UI calls it while it is resumed. */
    suspend fun poll() {
        while (currentCoroutineContext().isActive) {
            refresh()
            delay(1.seconds)
        }
    }

    suspend fun refresh() {
        try {
            phases.value = CapturePhase.Running(client.status())
            if (!configSent) sendConfig()
        } catch (e: CancellationException) {
            throw e
        } catch (e: FrameApiError) {
            phases.value = CapturePhase.Failed("The frame server answered ${e.status}: ${e.message}")
        } catch (_: Exception) {
            phases.value = CapturePhase.Stopped
            configSent = false
        }
    }

    /** Saves [config] and sends it to a running server. */
    fun setConfig(config: FrameConfig) {
        if (config == configs.value) return
        store(config)
        scope.launch { sendConfig() }
    }

    fun consentIntent(): Intent = Capture.consentIntent(context)

    /** Asks the activity to show the consent dialog ([consentRequests]). */
    fun requestConsent() {
        consents.trySend(Unit)
    }

    /** The answer of the consent dialog; a refusal starts nothing. */
    fun onConsent(resultCode: Int, data: Intent?) {
        if (resultCode == Activity.RESULT_OK && data != null) Capture.start(context, resultCode, data)
    }

    fun stop() {
        Capture.stop(context)
    }

    /**
     * Sends the wanted config and stores the server's answer. One write at a time, so that they reach the server in
     * order; an answer to a config that the user changed meanwhile is not stored, because the newer one follows.
     */
    private suspend fun sendConfig(): Unit = sending.withLock {
        val wanted = configs.value
        try {
            val applied = client.configure(wanted)
            configSent = true
            configErrors.value = null
            if (configs.value == wanted) store(applied)
        } catch (e: CancellationException) {
            throw e
        } catch (e: FrameApiError) {
            configErrors.value = e.message
            configSent = true
            // Only the LAN can fail on a valid config: the rest goes again without it.
            if (wanted.lan && configs.value == wanted) {
                val local = wanted.copy(lan = false)
                store(local)
                try {
                    val applied = client.configure(local)
                    if (configs.value == local) store(applied)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                }
            }
        } catch (_: Exception) {
            // No server: the next start sends the config.
        }
    }

    private fun store(config: FrameConfig) {
        configs.value = config
        prefs.edit().putString(CONFIG_KEY, Json.encodeToString(FrameConfig.serializer(), config)).apply()
    }

    private fun savedConfig(): FrameConfig = prefs.getString(CONFIG_KEY, null)?.let {
        try {
            json.decodeFromString(FrameConfig.serializer(), it)
        } catch (_: SerializationException) {
            null
        } catch (_: IllegalArgumentException) {
            null
        }
    } ?: FrameConfig()

    private companion object {
        const val CONFIG_KEY = "frameConfig"
        const val START_TRIES = 10
        val json = Json { ignoreUnknownKeys = true }
    }
}
