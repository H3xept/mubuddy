@file:OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)

package com.leonardocascianelli.hidphone.framekit

import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.runTest
import java.util.concurrent.atomic.AtomicInteger
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TestTimeSource

class RoutingTest {
    @Test
    fun anUnknownPathGets404() = runTest {
        val service = makeService()
        assertEquals(404, service.respond(get("/nope")).status)
        assertEquals(404, service.respond(get("/status/extra")).status)
    }

    @Test
    fun aWrongMethodGets405WithAllow() = runTest {
        val cases = listOf(
            Triple("POST", "/status", "GET"), Triple("POST", "/frame.jpg", "GET"), Triple("PUT", "/stream", "GET"),
            Triple("GET", "/config", "POST"), Triple("GET", "/claim", "POST"),
        )
        for ((method, path, allowed) in cases) {
            val reply = makeService().respond(request(method, path))
            assertEquals(405, reply.status, "$method $path")
            assertEquals(allowed, reply.response!!.header("Allow"))
        }
    }

    @Test
    fun aMissingTokenGets401() = runTest {
        for (path in listOf("/status", "/frame.jpg", "/stream", "/config")) {
            val method = if (path == "/config") "POST" else "GET"
            val reply = makeService().respond(request(method, path, token = null, body = "{}"))
            assertEquals(401, reply.status, path)
            assertNotNull(reply.jsonBody!!.string("error"))
            assertEquals("Bearer", reply.response!!.header("WWW-Authenticate"))
        }
    }

    @Test
    fun aWrongTokenGets401() = runTest {
        val service = makeService()
        assertEquals(401, service.respond(get("/status", token = "secret-tokeN")).status)
        assertEquals(401, service.respond(get("/status", token = "secret-token-longer")).status)
        assertEquals(401, service.respond(get("/status?t=wrong", token = null)).status)
        assertEquals(401, service.respond(get("/status?t=", token = null)).status)
    }

    @Test
    fun anEmptyFixedTokenAuthorizesNobody() = runTest {
        val service = makeService(auth = FrameAuth.Token(""))
        assertEquals(401, service.respond(get("/status?t=", token = null)).status)
    }

    @Test
    fun theTokenInTheQueryOrTheBearerHeaderIsAccepted() = runTest {
        val service = makeService()
        assertEquals(200, service.respond(get("/status?t=$TEST_TOKEN", token = null)).status)
        assertEquals(200, service.respond(get("/status")).status)
        val lowercaseScheme = parse("GET /status HTTP/1.1\r\nauthorization: bearer $TEST_TOKEN\r\n\r\n")!!
        assertEquals(200, service.respond(lowercaseScheme).status)
    }

    @Test
    fun statusBeforeTheFirstFrame() = runTest {
        val reply = makeService().respond(get("/status"))
        assertEquals(200, reply.status)
        assertEquals("application/json", reply.response!!.header("Content-Type"))
        val body = reply.jsonBody!!
        assertEquals("false", body.literal("live"))
        assertEquals("0", body.literal("seq"))
        assertEquals("0", body.literal("clients"))
        assertEquals("false", body.literal("lan"))
    }

    @Test
    fun statusReportsTheLatestFrame() = runTest {
        val clock = TestTimeSource()
        val store = FrameStore(clock::markNow)
        val service = makeService(store, config = FrameConfig(lan = true))
        // 10 frames 200 ms apart: all inside the 2 s window, so 5 per second.
        for (n in 1..10) {
            if (n > 1) clock += 200.milliseconds
            store.publish(FrameMeta(1280, 590, FrameOrientation.LEFT)) { fakeJpeg(n) }
        }
        clock += 180.milliseconds
        val body = service.respond(get("/status")).jsonBody!!
        assertEquals(
            setOf("live", "seq", "ageMs", "width", "height", "orientation", "fpsIn", "fpsOut", "clients", "lan"),
            body.keys,
        )
        assertEquals("true", body.literal("live"))
        assertEquals("10", body.literal("seq"))
        assertEquals("180", body.literal("ageMs"))
        assertEquals("1280", body.literal("width"))
        assertEquals("590", body.literal("height"))
        assertEquals("left", body.string("orientation"))
        assertEquals(5.0, body.literal("fpsIn")!!.toDouble())
        assertEquals(0.0, body.literal("fpsOut")!!.toDouble())
        assertEquals("true", body.literal("lan"))

        store.setLive(false)
        val paused = service.respond(get("/status")).jsonBody!!
        assertEquals("false", paused.literal("live"))
        assertEquals("10", paused.literal("seq"))
    }

    @Test
    fun aFrameBeforeTheFirstFrameGets503() = runTest {
        assertEquals(503, makeService().respond(get("/frame.jpg")).status)
    }

    @Test
    fun aFrameHasTheJpegAndTheFrameHeaders() = runTest {
        val clock = TestTimeSource()
        val store = FrameStore(clock::markNow)
        val service = makeService(store)
        publish(store, 1)
        publish(store, 2, width = 600, height = 1300, orientation = FrameOrientation.RIGHT)
        clock += 42.milliseconds
        val response = assertIs<Reply.Frame>(service.respond(get("/frame.jpg"))).response
        assertEquals(200, response.status)
        assertContentEquals(fakeJpeg(2), response.body)
        assertEquals("image/jpeg", response.header("Content-Type"))
        assertEquals("2", response.header("X-Frame-Seq"))
        assertEquals("42", response.header("X-Frame-Age-Ms"))
        assertEquals("600", response.header("X-Frame-Width"))
        assertEquals("1300", response.header("X-Frame-Height"))
        assertEquals("right", response.header("X-Frame-Orientation"))
        val head = response.head.decodeToString()
        assertTrue(head.startsWith("HTTP/1.1 200 OK\r\n"))
        assertTrue("Content-Length: ${fakeJpeg(2).size}\r\n" in head)
        assertTrue("Connection: close\r\n" in head)
    }

    @Test
    fun aFailingEncoderGets500() = runTest {
        val store = FrameStore()
        store.publish(FrameMeta(1, 1)) { throw IllegalStateException("encoder failed") }
        assertEquals(500, makeService(store).respond(get("/frame.jpg")).status)
    }

    @Test
    fun streamFpsDefaultsTo5AndAccepts1To30() = runTest {
        val service = makeService()
        assertEquals(Reply.Stream(5), service.respond(get("/stream")))
        assertEquals(Reply.Stream(1), service.respond(get("/stream?fps=1")))
        assertEquals(Reply.Stream(30), service.respond(get("/stream?fps=30")))
        for (bad in listOf("0", "31", "2.5", "x", "")) {
            assertEquals(400, service.respond(get("/stream?fps=$bad")).status, "fps=$bad")
        }
    }
}

class LongPollTest {
    @Test
    fun timesOutWith204WhenNoNewerFrameArrives() = runTest {
        val store = FrameStore()
        val service = makeService(store)
        publish(store, 1)
        val start = testScheduler.currentTime
        val reply = service.respond(get("/frame.jpg?after=1&wait=80"))
        assertEquals(80, testScheduler.currentTime - start)
        assertEquals(204, reply.status)
        assertTrue(reply.response!!.body.isEmpty())
        assertFalse("Content-Length" in reply.response!!.head.decodeToString())
    }

    @Test
    fun answersAtOnceWhenANewerFrameAlreadyExists() = runTest {
        val store = FrameStore()
        val service = makeService(store)
        publish(store, 1)
        publish(store, 2)
        val start = testScheduler.currentTime
        val reply = service.respond(get("/frame.jpg?after=1&wait=30000"))
        assertEquals(0, testScheduler.currentTime - start)
        assertEquals("2", reply.response!!.header("X-Frame-Seq"))
    }

    @Test
    fun answersWhenANewerFrameIsPublished() = runTest {
        val store = FrameStore()
        val service = makeService(store)
        publish(store, 1)
        val reply = async { service.respond(get("/frame.jpg?after=1&wait=10000")) }
        delay(500.milliseconds)
        assertEquals(1, store.status().clients)
        publish(store, 2)
        val answer = reply.await()
        assertEquals(500, testScheduler.currentTime)
        assertEquals(200, answer.status)
        assertEquals("2", answer.response!!.header("X-Frame-Seq"))
        assertContentEquals(fakeJpeg(2), answer.response!!.body)
        assertEquals(0, store.status().clients)
    }

    @Test
    fun framesUpToAfterDoNotAnswer() = runTest {
        val store = FrameStore()
        val service = makeService(store)
        publish(store, 1)
        val reply = async { service.respond(get("/frame.jpg?after=3&wait=300")) }
        delay(100.milliseconds)
        publish(store, 2)
        publish(store, 3)
        assertEquals(204, reply.await().status)
        assertEquals(300, testScheduler.currentTime)
    }

    @Test
    fun waitsForTheFirstFrame() = runTest {
        val store = FrameStore()
        val service = makeService(store)
        val reply = async { service.respond(get("/frame.jpg?wait=5000")) }
        delay(100.milliseconds)
        publish(store, 1)
        assertEquals("1", reply.await().response!!.header("X-Frame-Seq"))
    }

    @Test
    fun badParametersGet400() = runTest {
        for (query in listOf("after=x&wait=10", "after=-1&wait=10", "after=1&wait=30001", "after=1&wait=-1", "after=1&wait=1.5")) {
            val reply = makeService().respond(get("/frame.jpg?$query"))
            assertEquals(400, reply.status, query)
            assertNotNull(reply.jsonBody!!.string("error"))
        }
    }

    @Test
    fun aCancelledLongPollStopsCountingAsAClient() = runTest {
        val store = FrameStore()
        val service = makeService(store)
        publish(store, 1)
        val reply = async { service.respond(get("/frame.jpg?after=1&wait=30000")) }
        delay(20.milliseconds)
        assertEquals(1, store.status().clients)
        reply.cancel()
        reply.join()
        assertEquals(0, store.status().clients)
        assertEquals(20, testScheduler.currentTime)
    }
}

class ConfigTest {
    private suspend fun post(service: FrameService, body: String) = service.respond(request("POST", "/config", body = body))

    @Test
    fun aPartialUpdateReturnsTheFullConfigAndNotifiesOnce() = runTest {
        val changes = mutableListOf<FrameConfig>()
        val service = makeService(onConfigChange = { changes += it })
        val reply = post(service, """{"fpsCap": 12.5, "maxEdge": 2560}""")
        assertEquals(200, reply.status)
        val body = reply.jsonBody!!
        assertEquals(setOf("fpsCap", "maxEdge", "quality", "lan"), body.keys)
        assertEquals(12.5, body.literal("fpsCap")!!.toDouble())
        assertEquals("2560", body.literal("maxEdge"))
        assertEquals(0.7, body.literal("quality")!!.toDouble())
        assertEquals("false", body.literal("lan"))
        assertEquals(listOf(FrameConfig(fpsCap = 12.5, maxEdge = 2560)), changes)
        assertEquals(FrameConfig(fpsCap = 12.5, maxEdge = 2560), service.config.current)

        assertEquals(200, post(service, """{"fpsCap": 12.5}""").status)
        assertEquals(1, changes.size, "no callback when nothing changed")
    }

    @Test
    fun theRangeEdgesAreAccepted() = runTest {
        val service = makeService()
        assertEquals(200, post(service, """{"fpsCap": 1, "maxEdge": 320, "quality": 0.1}""").status)
        assertEquals(200, post(service, """{"fpsCap": 30, "maxEdge": 2560, "quality": 1.0}""").status)
        assertEquals(200, post(service, "{}").status)
    }

    @Test
    fun invalidBodiesGet400AndChangeNothing() = runTest {
        val bodies = listOf(
            """{"fpsCap": 0.9}""", """{"fpsCap": 31}""", """{"fpsCap": "5"}""", """{"fpsCap": true}""",
            """{"maxEdge": 319}""", """{"maxEdge": 2561}""", """{"maxEdge": 1280.5}""",
            """{"quality": 0.09}""", """{"quality": 1.01}""",
            """{"lan": "yes"}""", """{"lan": 1}""", """{"lan": "true"}""",
            """{"fps": 5}""", "[1]", "5", "not json", "",
        )
        for (body in bodies) {
            val changes = AtomicInteger()
            val service = makeService(onConfigChange = { changes.incrementAndGet() })
            val reply = post(service, body)
            assertEquals(400, reply.status, body)
            assertTrue(reply.jsonBody!!.string("error")!!.isNotEmpty(), body)
            assertEquals(FrameConfig(), service.config.current, body)
            assertEquals(0, changes.get(), body)
        }
    }

    @Test
    fun anOutOfRangeErrorNamesTheField() = runTest {
        assertEquals("quality must be between 0.1 and 1.0", post(makeService(), """{"quality": 2}""").jsonBody!!.string("error"))
        assertEquals("unknown field fps", post(makeService(), """{"fps": 2}""").jsonBody!!.string("error"))
        assertEquals("maxEdge must be an integer", post(makeService(), """{"maxEdge": 1280.5}""").jsonBody!!.string("error"))
    }

    @Test
    fun aLanChangeSwitchesTheListener() = runTest {
        val switched = mutableListOf<Boolean>()
        val service = makeService(switchLan = { switched += it })
        assertEquals("true", post(service, """{"lan": true}""").jsonBody!!.literal("lan"))
        assertEquals(200, post(service, """{"lan": true}""").status)
        assertEquals("false", post(service, """{"lan": false}""").jsonBody!!.literal("lan"))
        assertEquals(listOf(true, false), switched)
    }

    @Test
    fun aFailedLanSwitchGets400AndKeepsTheConfig() = runTest {
        val service = makeService(switchLan = { throw FrameServerError.NoLanAddress() })
        val reply = post(service, """{"lan": true, "fpsCap": 10}""")
        assertEquals(400, reply.status)
        assertEquals("lan: no Wi-Fi or hotspot address", reply.jsonBody!!.string("error"))
        assertEquals(FrameConfig(), service.config.current)
    }
}

class ClaimTest {
    @Test
    fun theFirstClaimWinsAndLaterClaimsGet403() = runTest {
        val clock = TestTimeSource()
        val service = makeService(auth = FrameAuth.Claim, now = clock::markNow)
        assertEquals(401, service.respond(get("/status?t=", token = null)).status, "no token before the claim")

        clock += 9.seconds
        val first = service.respond(request("POST", "/claim", token = null))
        assertEquals(200, first.status)
        val token = first.jsonBody!!.string("token")!!
        assertTrue(Regex("[0-9a-f]{64}").matches(token))

        assertEquals(200, service.respond(get("/status", token = token)).status)
        assertEquals(403, service.respond(request("POST", "/claim", token = null)).status)
        assertEquals(403, service.respond(request("POST", "/claim", token = token)).status)
    }

    @Test
    fun aClaimAfter10SecondsGets403() = runTest {
        val clock = TestTimeSource()
        val service = makeService(auth = FrameAuth.Claim, now = clock::markNow)
        clock += 10.seconds
        val reply = service.respond(request("POST", "/claim", token = null))
        assertEquals(403, reply.status)
        assertEquals("claim window closed", reply.jsonBody!!.string("error"))
    }

    @Test
    fun aFixedTokenRejectsClaims() = runTest {
        assertEquals(403, makeService().respond(request("POST", "/claim", token = null)).status)
    }

    @Test
    fun claimedTokensDiffer() {
        val clock = TestTimeSource()
        val tokens = List(3) { TokenAuthority(FrameAuth.Claim, now = clock::markNow).claim() }
        assertEquals(3, tokens.filterNotNull().toSet().size)
    }

    @Test
    fun constantTimeEqualComparesWholeStrings() {
        assertTrue(TokenAuthority.constantTimeEqual("abc", "abc"))
        assertFalse(TokenAuthority.constantTimeEqual("abc", "abd"))
        assertFalse(TokenAuthority.constantTimeEqual("xbc", "abc"))
        assertFalse(TokenAuthority.constantTimeEqual("abc", "abcd"))
        assertFalse(TokenAuthority.constantTimeEqual("", "a"))
    }
}
