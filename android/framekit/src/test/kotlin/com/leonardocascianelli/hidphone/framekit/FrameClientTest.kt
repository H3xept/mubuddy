package com.leonardocascianelli.hidphone.framekit

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import java.io.IOException
import java.util.Collections
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertIs
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource

/** Collects a frame flow in the background and records its frames and how it ended. */
class StreamLog(scope: CoroutineScope, frames: Flow<ByteArray>) {
    val received: MutableList<ByteArray> = Collections.synchronizedList(mutableListOf())

    @Volatile var ended = false
        private set

    @Volatile var failure: Throwable? = null
        private set

    val job = scope.launch(Dispatchers.IO) {
        try {
            frames.collect { received += it }
        } catch (error: IOException) {
            failure = error
        } catch (error: FrameApiError) {
            failure = error
        }
        ended = true
    }
}

/** [FrameClient] against the real server on 127.0.0.1: the two sides must agree on the contract. */
class FrameClientTest {
    private suspend fun start(
        store: FrameStore = FrameStore(),
        auth: FrameAuth = FrameAuth.Token(TEST_TOKEN),
    ): Pair<FrameServer, FrameClient> {
        val server = FrameServer(store, FrameServer.Options(port = 0, auth = auth, lanAddress = { null }))
        server.start()
        return server to FrameClient(port = server.port!!, token = TEST_TOKEN)
    }

    private fun withServer(
        store: FrameStore = FrameStore(),
        auth: FrameAuth = FrameAuth.Token(TEST_TOKEN),
        body: suspend CoroutineScope.(FrameServer, FrameClient) -> Unit,
    ) = runBlocking<Unit> {
        val (server, client) = start(store, auth)
        try {
            body(server, client)
        } finally {
            server.stop()
        }
    }

    private fun elapsed(since: TimeSource.Monotonic.ValueTimeMark): Duration = since.elapsedNow()

    @Test
    fun statusDecodesWhatTheServerReports() {
        val store = FrameStore()
        withServer(store) { _, client ->
            store.publish(FrameMeta(1280, 590, FrameOrientation.LEFT)) { fakeJpeg(1) }
            val status = client.status()
            assertTrue(status.live)
            assertEquals(1, status.seq)
            assertEquals(1280, status.width)
            assertEquals(590, status.height)
            assertEquals(FrameOrientation.LEFT, status.orientation)
            assertEquals(false, status.lan)
        }
    }

    @Test
    fun configureChangesTheServerConfig() = withServer { server, client ->
        val wanted = FrameConfig(fpsCap = 12.0, maxEdge = 640, quality = 0.5)
        assertEquals(wanted, client.configure(wanted))
        assertEquals(wanted, server.config)
    }

    @Test
    fun aRejectedConfigThrowsTheServersReason() = withServer { _, client ->
        val error = assertFailsWith<FrameApiError> { client.configure(FrameConfig(lan = true)) }
        assertEquals(FrameApiError(400, "lan: no Wi-Fi or hotspot address"), error)
    }

    @Test
    fun aWrongTokenThrows401() = withServer { server, _ ->
        val stranger = FrameClient(port = server.port!!, token = "wrong")
        assertEquals(FrameApiError(401, "missing or wrong token"), assertFailsWith<FrameApiError> { stranger.status() })
    }

    @Test
    fun theFirstClaimGetsAWorkingTokenAndTheSecondGets403() = withServer(auth = FrameAuth.Claim) { server, client ->
        val claimer = FrameClient(port = server.port!!, token = client.claim())
        assertEquals(0, claimer.status().seq)
        assertEquals(FrameApiError(403, "claim window closed"), assertFailsWith<FrameApiError> { client.claim() })
    }

    @Test
    fun aStoppedServerThrowsAnIoException() = runBlocking<Unit> {
        val (server, client) = start()
        server.stop()
        assertFailsWith<IOException> { client.status() }
    }

    @Test
    fun frameThrows503BeforeTheFirstFrameAndThenReturnsTheLatestJpeg() {
        val store = FrameStore()
        withServer(store) { _, client ->
            assertEquals(FrameApiError(503, "no frame yet"), assertFailsWith<FrameApiError> { client.frame() })
            publish(store, 1)
            publish(store, 2)
            assertContentEquals(fakeJpeg(2), client.frame())
        }
    }

    @Test
    fun theLongPollReturnsAFramePublishedAfterTheRequestWithItsSeqSizeAndOrientation() {
        val store = FrameStore()
        withServer(store) { _, client ->
            publish(store, 1)
            val polled = async { client.frame(after = 1, wait = 5.seconds) }
            assertTrue(eventually { store.status().clients == 1 })
            publish(store, 2, width = 1280, height = 590, orientation = FrameOrientation.LEFT)
            val frame = assertNotNull(polled.await())
            assertEquals(2, frame.seq)
            assertEquals(1280, frame.width)
            assertEquals(590, frame.height)
            assertEquals(FrameOrientation.LEFT, frame.orientation)
            assertContentEquals(fakeJpeg(2), frame.jpeg)
        }
    }

    @Test
    fun theLongPollGivesNullWhenNoNewerFrameArrivesWithinTheWait() {
        val store = FrameStore()
        withServer(store) { _, client ->
            publish(store, 1)
            val begin = TimeSource.Monotonic.markNow()
            assertNull(client.frame(after = 1, wait = 200.milliseconds))
            assertTrue(elapsed(begin) >= 200.milliseconds)
        }
    }

    @Test
    fun framesThatKeepArrivingDelayTheSettleUntilTheQuietTimePasses() {
        val store = FrameStore()
        withServer(store) { _, client ->
            publish(store, 1)
            val settle = async { client.settle(after = 1, bound = 5.seconds) }
            // Each frame arrives 100 ms after the one before, inside the default quiet time of 300 ms.
            var lastPublish = TimeSource.Monotonic.markNow()
            for (n in 2..5) {
                delay(100.milliseconds)
                lastPublish = TimeSource.Monotonic.markNow()
                publish(store, n)
            }
            val frame = assertIs<ScreenChange.Settled>(settle.await()).frame
            assertEquals(5, frame.seq)
            assertContentEquals(fakeJpeg(5), frame.jpeg)
            assertTrue(elapsed(lastPublish) >= 300.milliseconds)
        }
    }

    @Test
    fun aSettleWhoseFramesNeverStopReturnsTheNewestFrameAtTheBound() {
        val store = FrameStore()
        withServer(store) { _, client ->
            publish(store, 1)
            val publisher = launch {
                var n = 2
                while (true) {
                    delay(50.milliseconds)
                    publish(store, n++)
                }
            }
            val begin = TimeSource.Monotonic.markNow()
            val outcome = client.settle(after = 1, bound = 600.milliseconds)
            val took = elapsed(begin)
            val latest = store.seq
            publisher.cancel()
            val frame = assertIs<ScreenChange.Changing>(outcome).frame
            // The publisher may have added one frame after the server answered.
            assertTrue(frame.seq + 1 >= latest)
            assertTrue(took >= 600.milliseconds)
            assertTrue(took < 1500.milliseconds)
        }
    }

    @Test
    fun aStillScreenGivesUnchangedAtTheBound() {
        val store = FrameStore()
        withServer(store) { _, client ->
            publish(store, 1)
            val begin = TimeSource.Monotonic.markNow()
            assertEquals(ScreenChange.Unchanged, client.settle(after = 1, bound = 300.milliseconds))
            assertTrue(elapsed(begin) >= 300.milliseconds)
        }
    }

    /** The capture sends a still screen again; such frames must neither end the wait as a change nor come back on every poll. */
    @Test
    fun framesThatAreNoChangeGiveUnchangedAndAreEachSeenOnce() {
        val store = FrameStore()
        withServer(store) { _, client ->
            publish(store, 1)
            val publisher = launch {
                for (n in 2..4) {
                    delay(50.milliseconds)
                    publish(store, n)
                }
            }
            val seen = mutableListOf<Long>()
            val begin = TimeSource.Monotonic.markNow()
            val outcome = client.settle(after = 1, bound = 600.milliseconds) {
                seen += it.seq
                false
            }
            publisher.cancel()
            assertEquals(ScreenChange.Unchanged, outcome)
            assertTrue(elapsed(begin) >= 600.milliseconds)
            assertEquals(listOf(2L, 3L, 4L), seen)
        }
    }

    @Test
    fun aChangeFollowedByFramesThatAreNoChangeSettlesOneQuietTimeAfterTheChange() {
        val store = FrameStore()
        withServer(store) { _, client ->
            publish(store, 1)
            val publisher = launch {
                var n = 2
                while (true) {
                    delay(30.milliseconds)
                    publish(store, n++)
                }
            }
            val begin = TimeSource.Monotonic.markNow()
            val outcome = client.settle(after = 1, bound = 3.seconds, quiet = 200.milliseconds) {
                it.jpeg.contentEquals(fakeJpeg(2))
            }
            val took = elapsed(begin)
            publisher.cancel()
            assertEquals(2, assertIs<ScreenChange.Settled>(outcome).frame.seq)
            assertTrue(took >= 200.milliseconds)
            assertTrue(took < 1.seconds)
        }
    }

    @Test
    fun aSettleFromAFrameReturnsItAfterTheQuietTimeWhenNoFrameFollows() {
        val store = FrameStore()
        withServer(store) { _, client ->
            publish(store, 1)
            val latest = assertNotNull(client.frame(after = 0, wait = Duration.ZERO))
            val begin = TimeSource.Monotonic.markNow()
            val outcome = client.settle(from = latest, bound = 3.seconds, quiet = 200.milliseconds)
            assertEquals(ScreenChange.Settled(latest), outcome)
            val took = elapsed(begin)
            assertTrue(took >= 200.milliseconds)
            assertTrue(took < 1.seconds)
        }
    }

    @Test
    fun aServerThatStopsDuringTheSettleThrowsInsteadOfGivingUnchanged() = runBlocking<Unit> {
        val store = FrameStore()
        val (server, client) = start(store)
        publish(store, 1)
        val settle = async(Dispatchers.IO) { runCatching { client.settle(after = 1, bound = 10.seconds) } }
        assertTrue(eventually { store.status().clients == 1 })
        server.stop()
        assertIs<IOException>(settle.await().exceptionOrNull())
    }

    @Test
    fun theStreamYieldsEachFrameWhenItIsPublished() {
        val store = FrameStore()
        withServer(store) { _, client ->
            val log = StreamLog(this, client.stream(fps = 30))
            assertTrue(eventually { store.status().clients == 1 })
            val frames = listOf(ByteArray(600) { 1 }, ByteArray(600) { 2 })
            store.publish(FrameMeta(590, 1280)) { frames[0] }
            // Frame 1 must arrive while it is the newest frame, not when frame 2 follows it.
            assertTrue(eventually { log.received.size == 1 })
            assertContentEquals(frames[0], log.received[0])
            store.publish(FrameMeta(590, 1280)) { frames[1] }
            assertTrue(eventually { log.received.size == 2 })
            assertContentEquals(frames[1], log.received[1])
            log.job.cancel()
        }
    }

    @Test
    fun aStreamWithAWrongTokenThrows401() = withServer { server, _ ->
        val log = StreamLog(this, FrameClient(port = server.port!!, token = "wrong").stream())
        assertTrue(eventually { log.ended })
        assertEquals(FrameApiError(401, "missing or wrong token"), log.failure)
    }

    @Test
    fun theStreamEndsWhenTheServerStops() = runBlocking<Unit> {
        val store = FrameStore()
        val (server, client) = start(store)
        val log = StreamLog(this, client.stream())
        assertTrue(eventually { store.status().clients == 1 })
        server.stop()
        assertTrue(eventually { log.ended })
    }

    @Test
    fun theConnectionClosesWhenTheCollectorStops() {
        val store = FrameStore()
        withServer(store) { _, client ->
            val reader = launch(Dispatchers.IO) { client.stream().collect {} }
            assertTrue(eventually { store.status().clients == 1 })
            reader.cancel()
            assertTrue(eventually { store.status().clients == 0 })
        }
    }
}
