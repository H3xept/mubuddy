package com.leonardocascianelli.hidphone.agentkit

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlinx.coroutines.test.runTest

class ModelListTest {
    private val chat = Endpoint("https://api.example.com/v1", "", "k")

    /** The chat role needs image input and text output; a server that says nothing about either keeps the model. */
    @Test
    fun theChatListKeepsOnlyModelsThatReadImagesAndWriteText() = runTest {
        val body = """
            {"data": [
              {"id": "a/vision", "name": "A: Vision", "architecture": {"input_modalities": ["text", "image"], "output_modalities": ["text"]}},
              {"id": "a/text-only", "name": "A: Text", "architecture": {"input_modalities": ["text"], "output_modalities": ["text"]}},
              {"id": "a/painter", "name": "A: Painter", "architecture": {"input_modalities": ["text", "image"], "output_modalities": ["image"]}},
              {"id": "llava:13b", "object": "model"}
            ]}
        """
        val transport = FakeHttp(200, body)
        val models = ModelRole.CHAT.models(chat, transport)
        assertEquals(listOf(ModelOption("a/vision", "A: Vision"), ModelOption("llava:13b")), models)
        val request = transport.requests.single()
        assertEquals("GET", request.method)
        assertEquals("https://api.example.com/v1/models", request.url)
        assertEquals("Bearer k", request.header("Authorization"))
    }

    /** TypeSafe lists only its aliases, but the pinned default must stay one tap away. */
    @Test
    fun theJevListPutsTheUnlistedDefaultFirst() = runTest {
        val body = """
            {"models": [
              {"name": "jev-latest", "description": "The most recent stable release.", "release_date": "2026-10-14"},
              {"name": "jev-preview", "description": "The most recent release.", "release_date": "2026-10-14"}
            ]}
        """
        val endpoint = ModelRole.JEV.defaultEndpoint.copy(model = "jev-latest")
        val models = ModelRole.JEV.models(endpoint, FakeHttp(200, body))
        assertEquals(listOf("jev-1.14.0", "jev-latest", "jev-preview"), models.map { it.id })
        assertEquals("The most recent stable release.", models[1].detail)
    }

    /** The picker shows the current choice even when the server no longer lists it, and never twice. */
    @Test
    fun theCurrentModelIsAlwaysOffered() = runTest {
        val body = """{"data": [{"id": "a/vision"}]}"""
        for ((current, ids) in listOf("gone/model" to listOf("gone/model", "a/vision"), "a/vision" to listOf("a/vision"))) {
            val models = ModelRole.CHAT.models(chat.copy(model = current), FakeHttp(200, body))
            assertEquals(ids, models.map { it.id })
        }
    }

    @Test
    fun anAnswerWithoutAListIsAnError() = runTest {
        val error = assertFailsWith<ModelClientError> {
            ModelRole.JEV.models(ModelRole.JEV.defaultEndpoint, FakeHttp(200, """{"data": []}"""))
        }
        assertEquals(ModelClientError.MalformedResponse("no model list in the answer"), error)
    }

    /** A busy server shows at once in the picker: one request, no retry. */
    @Test
    fun aBusyServerIsReportedWithoutRetry() = runTest {
        val transport = FakeHttp(FakeHttp.Reply.Http(429, "slow down"), FakeHttp.Reply.Http(200, """{"data": []}"""))
        val error = assertFailsWith<ModelClientError> { ModelRole.CHAT.models(chat, transport) }
        assertEquals(ModelClientError.Http(429, "slow down"), error)
        assertEquals(1, transport.requests.size)
    }
}
