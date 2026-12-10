package com.leonardocascianelli.hidphone.framekit

import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.test.runTest
import java.util.concurrent.atomic.AtomicInteger
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TestTimeSource

class FrameStoreTest {
    @Test
    fun noClientMeansNoEncoding() = runTest {
        val store = FrameStore()
        val counters = List(5) { AtomicInteger() }
        counters.forEachIndexed { n, counter -> publish(store, n + 1, counter = counter) }
        val status = makeService(store).respond(get("/status")).jsonBody!!
        assertEquals("5", status.literal("seq"))
        assertEquals(listOf(0, 0, 0, 0, 0), counters.map { it.get() })
    }

    @Test
    fun encodesOncePerSeqWithManyClients() = runTest {
        val store = FrameStore()
        val service = makeService(store)
        val first = AtomicInteger()
        publish(store, 1, counter = first)

        val replies = List(8) { async { service.respond(get("/frame.jpg")) } }.awaitAll()
        assertEquals(List(8) { 200 }, replies.map { it.status })
        replies.forEach { assertContentEquals(fakeJpeg(1), it.response!!.body) }
        assertEquals(1, first.get())

        val second = AtomicInteger()
        publish(store, 2, counter = second)
        repeat(3) { assertEquals("2", service.respond(get("/frame.jpg")).response!!.header("X-Frame-Seq")) }
        assertEquals(1, second.get())
        assertEquals(1, first.get())
    }

    @Test
    fun skippedFramesAreNeverEncoded() = runTest {
        val store = FrameStore()
        val counters = List(3) { AtomicInteger() }
        counters.forEachIndexed { n, counter -> publish(store, n + 1, counter = counter) }
        assertEquals(3, store.latestJpeg()!!.seq)
        assertEquals(listOf(0, 0, 1), counters.map { it.get() })
    }

    @Test
    fun aFailedEncodingIsTriedAgainOnTheNextRequest() = runTest {
        val store = FrameStore()
        val attempts = AtomicInteger()
        store.publish(FrameMeta(1, 1)) {
            if (attempts.incrementAndGet() == 1) throw IllegalStateException("encoder failed")
            fakeJpeg(1)
        }
        assertFailsWith<IllegalStateException> { store.latestJpeg() }
        assertContentEquals(fakeJpeg(1), store.latestJpeg()!!.jpeg)
        assertEquals(2, attempts.get())
    }

    @Test
    fun fpsOutCountsSentFrames() {
        val clock = TestTimeSource()
        val store = FrameStore(clock::markNow)
        repeat(6) {
            store.noteFrameSent()
            clock += 100.milliseconds
        }
        assertEquals(3.0, store.status().fpsOut)
        clock += 2.seconds
        assertEquals(0.0, store.status().fpsOut)
    }
}
