package com.leonardocascianelli.hidphone.agentkit

import java.util.Base64
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class JevLocatorTest {
    private val screen = makeScreenshot(590, 1280)

    private fun jevBody(visible: Double) = """
        {"model": "jev-1.14.0", "answers": {
          "box": {"type": "box", "box": {"left": 0.1, "top": 0.2, "right": 0.3, "bottom": 0.45}, "confidence": 0.8},
          "visible": {"type": "noul", "noul": $visible}
        }, "usage": {"input_tokens": 1624, "output_tokens": 20}}
    """

    private fun locator(transport: HttpTransport) =
        JevLocator(JevClient(Endpoint("https://api.typesafe.ai/v1", "jev-1.14.0", "k"), transport = transport), AwtImageCodec)

    @Test
    fun tapsTheCentreOfTheBox() = runTest {
        val location = locator(FakeHttp(200, jevBody(0.7))).locate("the Wi-Fi row", screen)
        assertEquals(Location.Found(200, 325, Grounding("the Wi-Fi row", 0.7, listOf(100, 200, 300, 450))), location)
    }

    @Test
    fun belowTheThresholdTheTargetIsNotVisible() = runTest {
        assertEquals(Location.NotVisible(0.69), locator(FakeHttp(200, jevBody(0.69))).locate("the Wi-Fi row", screen))
    }

    @Test
    fun sendsTheFittedScreenshotAsTheAssetOfScreen() = runTest {
        val transport = FakeHttp(200, jevBody(0.9))
        locator(transport).locate("the Wi-Fi row", screen)

        val request = transport.requests.single()
        assertEquals("https://api.typesafe.ai/v1/systemone", request.url)
        assertEquals("true", request.header("TypeSafe-Danger-Zone-Images"))
        assertEquals("Bearer k", request.header("Authorization"))
        val body = request.jsonBody
        assertEquals("jev-1.14.0", body.getValue("model").jsonPrimitive.content)
        val state = body.getValue("state").jsonObject
        assertEquals("the Wi-Fi row", state.getValue("task").jsonPrimitive.content)
        val ref = state.getValue("screen").jsonPrimitive.content
        val asset = body.getValue("assets").jsonObject.getValue(ref).jsonObject
        assertEquals("image", asset.getValue("type").jsonPrimitive.content)
        assertEquals("jpg", asset.getValue("format").jsonPrimitive.content)
        val image = Base64.getDecoder().decode(asset.getValue("data_base64").jsonPrimitive.content)
        assertEquals(472 to 1024, AwtImageCodec.size(image))
        assertEquals(setOf("box", "visible"), body.getValue("questions").jsonObject.keys)
    }

    @Test
    fun aReplyWithoutTheAnswersIsAnError() = runTest {
        for (body in listOf("""{"answers": {}}""", """{"result": 1}""")) {
            assertFailsWith<ModelClientError.MalformedResponse> { locator(FakeHttp(200, body)).locate("the Wi-Fi row", screen) }
        }
    }

    /** A 200 body that is no answer and echoes the key gives an error without it (AGENTS.md rule 16). */
    @Test
    fun aMalformedAnswerHidesTheKey() = runTest {
        val client = JevClient(Endpoint("https://api.typesafe.ai/v1", "jev-1.14.0", "ts-sentinel-0815"),
            transport = FakeHttp(200, """{"detail": "bad key ts-sentinel-0815"}"""))
        val error = assertFailsWith<ModelClientError> { client.ask(emptyMap(), null, emptyMap()) }
        assertEquals(ModelClientError.MalformedResponse("no answers in body: bad key <key>"), error)
    }

    @Test
    fun theRouteGoesIntoThePathOfABaseWithAQuery() = runTest {
        val transport = FakeHttp(200, """{"answers": {}}""")
        JevClient(Endpoint("https://jev.example.com/v1?region=eu", "jev"), transport = transport)
            .ask(emptyMap(), null, emptyMap())
        assertEquals("https://jev.example.com/v1/systemone?region=eu", transport.requests.single().url)
    }

    /** Jev is an outside model: a box that reaches past the image must still give a point on the screen. */
    @Test
    fun aBoxPastTheEdgeTapsOnTheScreen() = runTest {
        val body = """
            {"answers": {
              "box": {"type": "box", "box": {"left": -0.1, "top": 0.95, "right": 0.05, "bottom": 1.1}, "confidence": null},
              "visible": {"type": "noul", "noul": 0.9}
            }}
        """
        val location = locator(FakeHttp(200, body)).locate("the Back button", screen)
        assertEquals(Location.Found(0, 1000, Grounding("the Back button", 0.9, listOf(-100, 950, 50, 1100))), location)
    }

    private fun holdsBody(visible: Double, typed: Double) = """
        {"answers": {
          "box": {"type": "box", "box": {"left": 0.1, "top": 0.2, "right": 0.3, "bottom": 0.45}, "confidence": 0.8},
          "visible": {"type": "noul", "noul": $visible},
          "typed": {"type": "noul", "noul": $typed}
        }}
    """

    private suspend fun holds(transport: HttpTransport) = locator(transport).holds("milk", "the search field", screen)

    @Test
    fun theTextHoldsOnlyWhenTheElementIsVisibleAndHoldsIt() = runTest {
        assertFalse(holds(FakeHttp(200, holdsBody(0.69, 0.95))))
        assertFalse(holds(FakeHttp(200, holdsBody(0.9, 0.84))))
        assertTrue(holds(FakeHttp(200, holdsBody(0.7, 0.85))))
    }

    @Test
    fun holdsAsksOneRequestWithTheTargetAndTheText() = runTest {
        val transport = FakeHttp(200, holdsBody(0.9, 0.9))
        holds(transport)

        val body = transport.requests.single().jsonBody
        val state = body.getValue("state").jsonObject
        assertEquals("the search field", state.getValue("task").jsonPrimitive.content)
        assertEquals("milk", state.getValue("text").jsonPrimitive.content)
        // Jev's scores depend on the order of the state keys: they go out sorted.
        assertEquals(listOf("screen", "task", "text"), state.keys.toList())
        assertEquals(setOf("box", "typed", "visible"), body.getValue("questions").jsonObject.keys)
    }

    @Test
    fun holdsWithoutTheTypedAnswerIsAnError() = runTest {
        assertFailsWith<ModelClientError.MalformedResponse> { holds(FakeHttp(200, jevBody(0.9))) }
    }
}

class JevClientTest {
    /** Jev leans toward the first option of a Choice, so the caller's order must reach it, each option once. */
    @Test
    fun sendsTheOptionsOfAChoiceInTheirOrder() = runTest {
        val options = listOf("tap", "type", "scroll down", "scroll up", "home", "wait", "no way", "back", "zoom")
        val transport = FakeHttp(200, """{"answers": {"next": {"type": "choice", "choice": "tap"}}}""")
        val client = JevClient(ModelRole.JEV.defaultEndpoint, transport = transport)

        val answers = client.ask(emptyMap(), null, mapOf("next" to JevQuestion.Choice("What next?", options + "tap")))

        assertEquals("tap", answers.choice("next"))
        val body = transport.requests.single().jsonBody
        val question = body.getValue("questions").jsonObject.getValue("next").jsonObject
        assertEquals("choice", question.getValue("type").jsonPrimitive.content)
        assertEquals("What next?", question.getValue("instructions").jsonPrimitive.content)
        val criteria = question.getValue("criteria").jsonObject
        assertEquals(options, criteria.keys.toList())
        assertTrue(criteria.values.all { it == JsonNull })
        assertFalse("assets" in body)
    }

    @Test
    fun readsEachTypeOfAnswer() = runTest {
        val body = """{"answers": {
            "pick": {"type": "choice", "choice": "red", "confidence": 0.9},
            "yes": {"type": "noul", "noul": 0.25},
            "where": {"type": "box", "box": {"left": 0.1, "top": 0.2, "right": 0.3, "bottom": 0.4}, "confidence": null}
        }}"""
        val answers = JevClient(ModelRole.JEV.defaultEndpoint, transport = FakeHttp(200, body))
            .ask(emptyMap(), null, mapOf("pick" to JevQuestion.Noul("?")))
        assertEquals("red", answers.choice("pick"))
        assertEquals(0.25, answers.noul("yes"))
        assertEquals(JevBox(listOf(0.1, 0.2, 0.3, 0.4), 0.0), answers.box("where"))
        assertEquals(null, answers.noul("pick"))
        assertEquals(null, answers.box("missing"))
    }
}
