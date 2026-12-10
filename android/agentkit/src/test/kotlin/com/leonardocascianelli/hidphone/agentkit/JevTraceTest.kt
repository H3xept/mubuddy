package com.leonardocascianelli.hidphone.agentkit

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlinx.coroutines.test.runTest

class JevTraceTest {
    /** Every Jev request goes to one path, so only `op` tells a locate from a check in the trace. */
    @Test
    fun aJevRequestAddsAJevEventThatNamesItsUse() = runTest {
        val transport = FakeHttp(
            200,
            """{"answers": {"box": {"type": "box", "box": {"left": 0.1, "top": 0.2, "right": 0.3, "bottom": 0.45},
             "confidence": 0.8}, "visible": {"type": "noul", "noul": 0.9}}}""",
        )
        val trace = StepTrace()
        val client = JevClient(ModelRole.JEV.defaultEndpoint, transport = transport, trace = trace)

        JevLocator(client, AwtImageCodec).locate("the Wi-Fi row", makeScreenshot(590, 1280))

        val sent = transport.requests.single().body!!.size.toDouble()
        val event = trace.drain().single()
        assertEquals("jev", event.name)
        assertEquals(mapOf("op" to "locate"), event.labels)
        assertEquals(mapOf("request_bytes" to sent), event.numbers)
    }
}
