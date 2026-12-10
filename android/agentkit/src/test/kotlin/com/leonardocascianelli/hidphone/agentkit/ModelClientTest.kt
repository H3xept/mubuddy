package com.leonardocascianelli.hidphone.agentkit

import java.net.UnknownHostException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

@OptIn(ExperimentalCoroutinesApi::class)
class ModelClientTest {
    private val prompt = Prompt("SYSTEM TEXT", "USER TEXT")
    private val jpeg = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE0.toByte(), 0x00, 0x10, 0xFB.toByte(),
        0xFF.toByte(), 0xD9.toByte())
    private val okBody = """{"choices": [{"index": 0, "message": {"role": "assistant", "content": "{\"action\": \"home\"}"}}]}"""

    private fun client(
        transport: HttpTransport,
        baseUrl: String = "https://api.example.com/v1",
        apiKey: String = "sk-test",
        trace: StepTrace? = null,
    ) = ModelClient(Endpoint(baseUrl, "gpt-test", apiKey), 42.seconds, transport, trace)

    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.content

    @Test
    fun sendsAChatCompletionRequest() = runTest {
        val transport = FakeHttp(200, okBody)

        assertEquals("""{"action": "home"}""", client(transport).complete(prompt, jpeg))

        val request = transport.requests.single()
        assertEquals("https://api.example.com/v1/chat/completions", request.url)
        assertEquals("POST", request.method)
        assertEquals("Bearer sk-test", request.header("Authorization"))
        assertEquals("application/json", request.header("Content-Type"))
        assertEquals(42.seconds, request.timeout)

        val body = request.jsonBody
        assertEquals(setOf("model", "messages"), body.keys)
        assertEquals("gpt-test", body.text("model"))
        val messages = body.getValue("messages").jsonArray.map { it.jsonObject }
        assertEquals(2, messages.size)
        assertEquals("system", messages[0].text("role"))
        assertEquals("SYSTEM TEXT", messages[0].text("content"))
        assertEquals("user", messages[1].text("role"))
        val parts = messages[1].getValue("content").jsonArray.map { it.jsonObject }
        assertEquals(2, parts.size)
        assertEquals("text", parts[0].text("type"))
        assertEquals("USER TEXT", parts[0].text("text"))
        assertEquals("image_url", parts[1].text("type"))
        assertEquals("data:image/jpeg;base64,/9j/4AAQ+//Z", parts[1].getValue("image_url").jsonObject.text("url"))
    }

    @Test
    fun sendsTheOptionsThatTheEndpointSets() = runTest {
        val transport = FakeHttp(200, okBody)
        val endpoint = Endpoint("https://api.example.com/v1", "gpt-test", reasoningEffort = ReasoningEffort.OFF,
            maxTokens = 900, jsonMode = true)
        ModelClient(endpoint, transport = transport).complete(prompt, jpeg)

        val body = transport.requests.single().jsonBody
        assertEquals("none", body.getValue("reasoning").jsonObject.text("effort"))
        assertEquals(900, body.getValue("max_tokens").jsonPrimitive.int)
        assertEquals("json_object", body.getValue("response_format").jsonObject.text("type"))
    }

    @Test
    fun joinsABaseUrlWithATrailingSlash() = runTest {
        val transport = FakeHttp(200, okBody)
        client(transport, baseUrl = "http://192.168.1.5:8080/v1/").complete(prompt, jpeg)
        assertEquals("http://192.168.1.5:8080/v1/chat/completions", transport.requests.single().url)
    }

    /** An Azure-style base carries a query: the route goes into the path, the query stays, a fragment goes. */
    @Test
    fun theRouteGoesIntoThePathOfABaseWithAQuery() = runTest {
        val cases = listOf(
            "https://example.com/v1?api-version=x" to "https://example.com/v1/chat/completions?api-version=x",
            "https://example.com/v1/?api-version=x#top" to "https://example.com/v1/chat/completions?api-version=x",
            "https://example.com" to "https://example.com/chat/completions",
        )
        for ((base, url) in cases) {
            val transport = FakeHttp(200, okBody)
            client(transport, baseUrl = base).complete(prompt, jpeg)
            assertEquals(url, transport.requests.single().url)
        }
    }

    @Test
    fun omitsAuthorizationWithoutAKey() = runTest {
        val transport = FakeHttp(200, okBody)
        client(transport, apiKey = "").complete(prompt, jpeg)
        assertNull(transport.requests.single().header("Authorization"))
    }

    @Test
    fun joinsContentParts() = runTest {
        val body = """{"choices": [{"message": {"content": [{"type": "text", "text": "{\"action\":"}, """ +
            """{"type": "image_url"}, {"type": "text", "text": " \"home\"}"}]}}]}"""
        assertEquals("""{"action": "home"}""", client(FakeHttp(200, body)).complete(prompt, jpeg))
    }

    @Test
    fun mapsHttpErrors() = runTest {
        val cases = listOf(
            Triple(401, """{"error": {"message": "Incorrect API key provided", "type": "invalid_request_error"}}""",
                ModelClientError.Http(401, "Incorrect API key provided")),
            Triple(403, """{"error": "forbidden"}""", ModelClientError.Http(403, "forbidden")),
            Triple(401, """{"detail": "Invalid API key"}""", ModelClientError.Http(401, "Invalid API key")),
            Triple(400, """{"detail": {"error_type": "api_usage_error", "message": "Unknown model: jev-x"}}""",
                ModelClientError.Http(400, "Unknown model: jev-x")),
            Triple(404, "  Not Found\n", ModelClientError.Http(404, "Not Found")),
            Triple(500, "", ModelClientError.Http(500, "empty body")),
            Triple(500, "y".repeat(301), ModelClientError.Http(500, "y".repeat(300) + "...")),
        )
        for ((status, body, expected) in cases) {
            assertEquals(expected, assertFailsWith<ModelClientError> { client(FakeHttp(status, body)).complete(prompt, jpeg) })
        }
        assertEquals(
            "Model server error 401: Invalid API key",
            ModelClientError.Http(401, "Invalid API key").message,
        )
    }

    @Test
    fun mapsANetworkFailure() = runTest {
        val error = assertFailsWith<ModelClientError> {
            client(FakeHttp(UnknownHostException("api.example.com"))).complete(prompt, jpeg)
        }
        assertIs<ModelClientError.Network>(error)
    }

    /** Stop while the request is out ends in a cancellation, not in an error that the loop would report. */
    @Test
    fun aCancelledCallThrowsCancellation() = runTest {
        val completing = async { client(FakeHttp(FakeHttp.Reply.Stall)).complete(prompt, jpeg) }
        runCurrent()
        completing.cancel()
        assertFailsWith<CancellationException> { completing.await() }
    }

    @Test
    fun mapsMalformedResponses() = runTest {
        val limit = "the reply limit ended the reply before its text: raise the reply limit or lower the thinking"
        val cases = listOf(
            "<html>gateway</html>" to "no chat completion in body: <html>gateway</html>",
            """{"choices": [{"message": {"content": 5}}]}""" to
                """no chat completion in body: {"choices": [{"message": {"content": 5}}]}""",
            """{"choices": []}""" to "no choices",
            """{"choices": [{"message": {"content": null, "refusal": "I can't help with that."}}]}""" to
                "the model refused: I can't help with that.",
            """{"choices": [{"message": {"content": ""}}]}""" to "the assistant message has no text",
            """{"choices": [{"message": {"content": ""}, "finish_reason": "length"}]}""" to limit,
            """{"choices": [{"message": {"content": null}, "finish_reason": "length"}]}""" to limit,
        )
        for ((body, detail) in cases) {
            assertEquals(
                ModelClientError.MalformedResponse(detail),
                assertFailsWith<ModelClientError> { client(FakeHttp(200, body)).complete(prompt, jpeg) },
            )
        }
        assertEquals(
            "Unexpected model server response: no choices",
            ModelClientError.MalformedResponse("no choices").message,
        )
    }

    /** The key never reaches an error text or the trace (AGENTS.md rule 16), whatever the server echoes. */
    @Test
    fun noErrorTextAndNoTraceEventCarriesTheKey() = runTest {
        val key = "sk-sentinel-4711"
        val bodies = listOf(
            401 to """{"error": {"message": "Invalid key $key"}}""",
            500 to "bad key $key",
            // A provider can answer 200 with an error body or a refusal that echoes the key.
            200 to """{"error": {"message": "Invalid key $key"}}""",
            200 to "<html>key: $key</html>",
            200 to """{"choices": [{"message": {"content": null, "refusal": "I won't use $key"}}]}""",
        )
        for ((status, body) in bodies) {
            val trace = StepTrace()
            val error = assertFailsWith<ModelClientError> {
                client(FakeHttp(status, body), apiKey = key, trace = trace).complete(prompt, jpeg)
            }
            val texts = listOf(error.message.orEmpty(), error.toString()) + trace.drain().map { it.text }
            for (text in texts) assertFalse("sentinel" in text, text)
            assertTrue("<key>" in error.message.orEmpty(), error.message)
        }
    }

    /** The reply reaches the history, the prompt and the run log, so it never carries the key either. */
    @Test
    fun aReplyThatEchoesTheKeyComesBackWithoutIt() = runTest {
        val reply = client(FakeHttp(200, chatBody("""{"action": "type", "text": "sk-sentinel-4711"}""")),
            apiKey = "sk-sentinel-4711").complete(prompt, jpeg)
        assertEquals("""{"action": "type", "text": "<key>"}""", reply)
    }

    @Test
    fun aCompletionAddsAChatEventWithTheTokenCountsOfUsage() = runTest {
        val body = """{"choices": [{"message": {"content": "hi"}}], "usage": {"prompt_tokens": 1200,
            "completion_tokens": 80, "completion_tokens_details": {"reasoning_tokens": 50}}}"""
        val transport = FakeHttp(200, body)
        val trace = StepTrace()

        assertEquals("hi", client(transport, trace = trace).complete(prompt, jpeg))
        val sent = transport.requests.single().body!!.size.toDouble()
        val event = trace.drain().single()
        assertEquals("chat", event.name)
        assertEquals(
            mapOf("request_bytes" to sent, "prompt_tokens" to 1200.0, "completion_tokens" to 80.0,
                "reasoning_tokens" to 50.0),
            event.numbers,
        )
    }

    /** A server's own shape of `usage` must not cost the reply. */
    @Test
    fun aCompletionWithoutReadableUsageStillAddsItsChatEvent() = runTest {
        val bodies = listOf(
            """{"choices": [{"message": {"content": "hi"}}]}""",
            """{"choices": [{"message": {"content": "hi"}}], "usage": {"prompt_tokens": "many"}}""",
            """{"choices": [{"message": {"content": "hi"}}], "usage": null}""",
        )
        for (body in bodies) {
            val transport = FakeHttp(200, body)
            val trace = StepTrace()
            assertEquals("hi", client(transport, trace = trace).complete(prompt, jpeg))
            val sent = transport.requests.single().body!!.size.toDouble()
            assertEquals(mapOf("request_bytes" to sent), trace.drain().single().numbers, body)
        }
    }
}
