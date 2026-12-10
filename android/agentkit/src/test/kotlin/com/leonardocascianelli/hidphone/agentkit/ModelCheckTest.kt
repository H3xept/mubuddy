package com.leonardocascianelli.hidphone.agentkit

import java.util.Base64
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class ModelCheckTest {
    private val chat = Endpoint("https://api.example.com/v1", "m", "sk-check-key")

    private fun jevBody(choice: String) = """{"answers": {"colour": {"type": "choice", "choice": "$choice", "confidence": 0.9}}}"""

    @Test
    fun aChatModelThatNamesTheColourPasses() = runTest {
        for (reply in listOf("Red", "red.", "The image is red.")) {
            ModelRole.CHAT.check(chat, FakeHttp(200, chatBody(reply)))
        }
    }

    /** A server that drops the image part can still answer; only the colour proves that the model saw it. */
    @Test
    fun aChatModelThatDoesNotNameTheColourFails() = runTest {
        for (reply in listOf("ok", "I cannot see images.", "Colored")) {
            val error = assertFailsWith<ModelClientError> { ModelRole.CHAT.check(chat, FakeHttp(200, chatBody(reply))) }
            assertEquals(
                ModelClientError.MalformedResponse("the model answered \"$reply\" about a red image, so it does not see images"),
                error,
            )
        }
    }

    /** The check sends a real red image, at a size that Jev takes (280 to 1568 px per side). */
    @Test
    fun theCheckSendsARedImage() = runTest {
        val transport = FakeHttp(200, chatBody("red"))
        ModelRole.CHAT.check(chat, transport)
        val parts = transport.requests.single().jsonBody.getValue("messages").jsonArray[1].jsonObject
            .getValue("content").jsonArray
        val url = parts[1].jsonObject.getValue("image_url").jsonObject.getValue("url").jsonPrimitive.content
        val jpeg = Base64.getDecoder().decode(url.removePrefix("data:image/jpeg;base64,"))
        assertEquals(320 to 320, AwtImageCodec.size(jpeg))
        val grey = assertNotNull(AwtImageCodec.grey(jpeg, 4))
        // Pure red is luma 76 in BT.601.
        assertTrue(grey.all { it in 70..82 }, grey.toList().toString())
    }

    /** With JSON replies on, a run parses JSON; a model that answers in prose would fail every step. */
    @Test
    fun aJsonReplyThatNamesTheColourPasses() = runTest {
        for (reply in listOf("""{"colour": "red"}""", "```json\n{\"colour\": \"Red\"}\n```")) {
            val transport = FakeHttp(200, chatBody(reply))
            ModelRole.CHAT.check(chat.copy(jsonMode = true), transport)
            // OpenAI-compatible servers refuse `json_object` unless a message names JSON.
            val body = transport.requests.single().jsonBody
            assertTrue("response_format" in body)
            assertTrue("JSON" in body.getValue("messages").toString())
        }
    }

    @Test
    fun aJsonReplyWithoutARedColourFails() = runTest {
        for (reply in listOf("Red", """{"color": "red"}""", """{"colour": "blue"}""", """{"colour": ["red"]}""")) {
            assertFailsWith<ModelClientError.MalformedResponse>(reply) {
                ModelRole.CHAT.check(chat.copy(jsonMode = true), FakeHttp(200, chatBody(reply)))
            }
        }
    }

    /** The Test button waits for one request at most: a busy server is reported, not retried. */
    @Test
    fun theCheckSendsOneRequest() = runTest {
        val transport = FakeHttp(FakeHttp.Reply.Http(503, "busy"), FakeHttp.Reply.Http(200, chatBody("red")))
        assertEquals(ModelClientError.Http(503, "busy"), assertFailsWith<ModelClientError> { ModelRole.CHAT.check(chat, transport) })
        assertEquals(1, transport.requests.size)
    }

    @Test
    fun jevThatChoosesTheColourPasses() = runTest {
        val transport = FakeHttp(200, jevBody("red"))
        ModelRole.JEV.check(ModelRole.JEV.defaultEndpoint, transport)
        // Jev leans toward the first option, so red must not be it.
        val criteria = transport.requests.single().jsonBody.getValue("questions").jsonObject.getValue("colour").jsonObject
            .getValue("criteria").jsonObject
        assertTrue(criteria.keys.first() != "red" && "red" in criteria)
    }

    @Test
    fun jevThatChoosesAnotherColourFails() = runTest {
        assertFailsWith<ModelClientError> { ModelRole.JEV.check(ModelRole.JEV.defaultEndpoint, FakeHttp(200, jevBody("blue"))) }
    }

    @Test
    fun theJevCheckSendsOneRequest() = runTest {
        val transport = FakeHttp(FakeHttp.Reply.Http(429, "slow down"), FakeHttp.Reply.Http(200, jevBody("red")))
        assertFailsWith<ModelClientError.Http> { ModelRole.JEV.check(ModelRole.JEV.defaultEndpoint, transport) }
        assertEquals(1, transport.requests.size)
    }
}
