package com.leonardocascianelli.hidphone

import com.leonardocascianelli.hidphone.agentkit.Endpoint
import com.leonardocascianelli.hidphone.agentkit.ModelRole
import com.leonardocascianelli.hidphone.agentkit.ModelSettings
import com.leonardocascianelli.hidphone.agentkit.ReasoningEffort
import org.junit.Test
import kotlin.test.assertEquals

class DebugIntentsTest {
    @Test
    fun endpointExtrasReachTheirRoles() {
        val edited = DebugIntents.edited(
            ModelSettings(),
            mapOf(
                "hidphone.chat_url" to "http://10.0.2.2:8080/v1",
                "hidphone.chat_model" to "qwen",
                "hidphone.chat_key" to "sk-1",
                "hidphone.chat_effort" to "low",
                "hidphone.chat_max_tokens" to "900",
                "hidphone.chat_json" to "false",
                "hidphone.jev_key" to "jk-2",
            ),
        )
        assertEquals(
            Endpoint("http://10.0.2.2:8080/v1", "qwen", "sk-1", ReasoningEffort.LOW, 900, jsonMode = false),
            edited[ModelRole.CHAT],
        )
        assertEquals(ModelRole.JEV.defaultEndpoint.copy(apiKey = "jk-2"), edited[ModelRole.JEV])
    }

    @Test
    fun valuesThatDoNotParseLeaveTheirField() {
        val start = ModelSettings().with(
            ModelRole.CHAT,
            ModelRole.CHAT.defaultEndpoint.copy(reasoningEffort = ReasoningEffort.HIGH, maxTokens = 500),
        )
        val edited = DebugIntents.edited(
            start,
            mapOf("hidphone.chat_effort" to "extreme", "hidphone.chat_max_tokens" to "-3", "hidphone.chat_json" to "yes"),
        )
        assertEquals(start[ModelRole.CHAT], edited[ModelRole.CHAT])
    }

    @Test
    fun defaultClearsTheOptionsAndAnEmptyKeyDeletesTheKey() {
        val start = ModelSettings()
            .with(ModelRole.CHAT, ModelRole.CHAT.defaultEndpoint.copy(apiKey = "sk-1", reasoningEffort = ReasoningEffort.HIGH, maxTokens = 500))
            .with(ModelRole.JEV, ModelRole.JEV.defaultEndpoint.copy(apiKey = "jk-2"))
        val edited = DebugIntents.edited(
            start,
            mapOf(
                "hidphone.chat_effort" to "default",
                "hidphone.chat_max_tokens" to "default",
                "hidphone.chat_key" to "",
                "hidphone.jev_key" to "",
            ),
        )
        assertEquals(ModelRole.CHAT.defaultEndpoint, edited[ModelRole.CHAT])
        assertEquals(ModelRole.JEV.defaultEndpoint, edited[ModelRole.JEV])
    }
}
