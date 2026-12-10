package com.leonardocascianelli.hidphone.framekit

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertTrue

class HttpParserTest {
    private fun feed(vararg chunks: String): HttpRequestParser.Outcome {
        val parser = HttpRequestParser()
        var outcome: HttpRequestParser.Outcome = HttpRequestParser.Outcome.NeedMore
        for (chunk in chunks) outcome = parser.feed(chunk.encodeToByteArray())
        return outcome
    }

    private fun status(raw: String): Int? = (feed(raw) as? HttpRequestParser.Outcome.Failure)?.status

    /** A head of exactly [size] bytes, padded with an `X-Pad` header. */
    private fun head(size: Int): String {
        val start = "GET /status HTTP/1.1\r\nX-Pad: "
        val end = "\r\n\r\n"
        return start + "a".repeat(size - start.length - end.length) + end
    }

    @Test
    fun parsesARequestFedOneByteAtATime() {
        val raw = "POST /config?t=a%2Bb+c&after=3&after=9 HTTP/1.1\r\nHost: x\r\nX-Two: 1\r\nx-two: 2\r\n" +
            "Content-Length: 13\r\n\r\n{\"lan\": true}"
        val parser = HttpRequestParser()
        val outcomes = raw.encodeToByteArray().map { parser.feed(byteArrayOf(it)) }
        assertTrue(outcomes.dropLast(1).all { it == HttpRequestParser.Outcome.NeedMore })
        val request = assertIs<HttpRequestParser.Outcome.Request>(outcomes.last()).request
        assertEquals("POST", request.method)
        assertEquals("/config", request.path)
        assertEquals("a+b c", request.query["t"])
        assertEquals("3", request.query["after"])
        assertEquals("1, 2", request.header("X-TWO"))
        assertEquals("{\"lan\": true}", request.body.decodeToString())
    }

    @Test
    fun waitsForTheWholeBody() {
        val parser = HttpRequestParser()
        assertEquals(
            HttpRequestParser.Outcome.NeedMore,
            parser.feed("POST /config HTTP/1.1\r\nContent-Length: 4\r\n\r\nab".encodeToByteArray()),
        )
        val request = assertIs<HttpRequestParser.Outcome.Request>(parser.feed("cdEXTRA".encodeToByteArray())).request
        assertEquals("abcd", request.body.decodeToString())
    }

    @Test
    fun aHeadUpTo8KbIsAccepted() {
        assertIs<HttpRequestParser.Outcome.Request>(feed(head(8192)))
    }

    @Test
    fun aHeadOver8KbGets431() {
        assertEquals(431, status(head(8193)))
    }

    @Test
    fun anEndlessHeadGets431WithoutWaitingForTheEnd() {
        assertEquals(431, status("GET / HTTP/1.1\r\n" + "X-A: b\r\n".repeat(1100)))
    }

    @Test
    fun aBodyUpTo4KbIsAccepted() {
        val outcome = feed("POST /config HTTP/1.1\r\nContent-Length: 4096\r\n\r\n" + "x".repeat(4096))
        assertEquals(4096, assertIs<HttpRequestParser.Outcome.Request>(outcome).request.body.size)
    }

    @Test
    fun aBodyOver4KbGets413BeforeTheBodyArrives() {
        assertEquals(413, status("POST /config HTTP/1.1\r\nContent-Length: 4097\r\n\r\n"))
        assertEquals(413, status("POST /config HTTP/1.1\r\nContent-Length: 99999999999999999999999\r\n\r\n"))
    }

    @Test
    fun malformedRequestsGet400() {
        val malformed = listOf(
            "GET /status\r\n\r\n",
            "GET  /status HTTP/1.1\r\n\r\n",
            "GET status HTTP/1.1\r\n\r\n",
            "G(T /status HTTP/1.1\r\n\r\n",
            "GET /status HTTP/1.1\r\nNoColon\r\n\r\n",
            "GET /status HTTP/1.1\r\nBad Name: x\r\n\r\n",
            "GET /status HTTP/1.1\r\nA: b\r\n folded\r\n\r\n",
            "GET /status HTTP/1.1\r\nContent-Length: 1x\r\n\r\n",
            "GET /status HTTP/1.1\r\nContent-Length: -1\r\n\r\n",
            "GET /status HTTP/1.1\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\n",
            "GET /status?t=%zz HTTP/1.1\r\n\r\n",
            "GET /status FTP/1.1\r\n\r\n",
        )
        for (raw in malformed) assertEquals(400, status(raw), raw)
    }

    @Test
    fun anUnsupportedVersionGets505() {
        assertEquals(505, status("GET /status HTTP/2.0\r\n\r\n"))
    }

    @Test
    fun transferEncodingGets501() {
        assertEquals(501, status("POST /config HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"))
    }
}
