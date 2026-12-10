package com.leonardocascianelli.hidphone.framekit

import java.io.ByteArrayOutputStream

internal class HttpRequest(
    val method: String,
    /** The request target as sent, for example `/frame.jpg?after=3&wait=2000`. */
    val target: String,
    /** The percent-decoded path, without the query. */
    val path: String,
    /** Decoded query parameters. For a repeated name the first value wins. */
    val query: Map<String, String>,
    /** Header values by lowercased name. Repeated headers are joined with `", "`. */
    val headers: Map<String, String>,
    val body: ByteArray = ByteArray(0),
) {
    fun header(name: String): String? = headers[name.lowercase()]
}

/**
 * Incremental HTTP/1.x request parser. Feed it bytes as they arrive until it returns something other than [Outcome.NeedMore];
 * after that, stop feeding it.
 *
 * Limits: the head (request line and headers, including the blank line) may be 8 KB, else `431`; the body 4 KB by
 * `Content-Length`, else `413`. Malformed requests get `400`, a `Transfer-Encoding` `501`, and an HTTP version other
 * than 1.0 or 1.1 `505`.
 */
internal class HttpRequestParser {
    sealed interface Outcome {
        data object NeedMore : Outcome
        class Request(val request: HttpRequest) : Outcome
        data class Failure(val status: Int) : Outcome
    }

    private class Head(val request: HttpRequest, val bodyStart: Int, val bodyLength: Int)

    private class Failure(val status: Int) : Exception()

    private val buffer = Buffer()

    /** Bytes already searched for the head terminator, so each search only covers new bytes. */
    private var scanned = 0
    private var head: Head? = null

    fun feed(bytes: ByteArray): Outcome {
        buffer.write(bytes)
        if (head == null) {
            val end = buffer.indexOfHeadEnd(maxOf(0, scanned - 3))
            if (end < 0) {
                if (buffer.size() >= MAX_HEAD_BYTES) return Outcome.Failure(431)
                scanned = buffer.size()
                return Outcome.NeedMore
            }
            if (end + 4 > MAX_HEAD_BYTES) return Outcome.Failure(431)
            try {
                val (request, bodyLength) = parseHead(buffer.bytes(0, end))
                if (bodyLength > MAX_BODY_BYTES) return Outcome.Failure(413)
                head = Head(request, end + 4, bodyLength)
            } catch (failure: Failure) {
                return Outcome.Failure(failure.status)
            }
        }
        val head = head!!
        if (buffer.size() - head.bodyStart < head.bodyLength) return Outcome.NeedMore
        val request = head.request
        return Outcome.Request(
            HttpRequest(
                request.method, request.target, request.path, request.query, request.headers,
                buffer.bytes(head.bodyStart, head.bodyStart + head.bodyLength),
            ),
        )
    }

    /** A byte buffer that exposes its array, so the terminator search reads it without a copy. */
    private class Buffer : ByteArrayOutputStream() {
        fun indexOfHeadEnd(from: Int): Int {
            for (i in from..count - 4) {
                if (buf[i] == CR && buf[i + 1] == LF && buf[i + 2] == CR && buf[i + 3] == LF) return i
            }
            return -1
        }

        fun bytes(from: Int, to: Int): ByteArray = buf.copyOfRange(from, to)
    }

    companion object {
        const val MAX_HEAD_BYTES = 8 * 1024
        const val MAX_BODY_BYTES = 4 * 1024
        private const val CR = '\r'.code.toByte()
        private const val LF = '\n'.code.toByte()

        private fun parseHead(bytes: ByteArray): Pair<HttpRequest, Int> {
            val text = utf8(bytes) ?: throw Failure(400)
            val lines = text.split("\r\n")

            val parts = lines[0].split(' ')
            if (parts.size != 3) throw Failure(400)
            val (method, target, version) = parts
            if (method.isEmpty() || !method.all(::isTokenCharacter) || !target.startsWith("/") ||
                !target.all { it.code > 0x20 && it.code != 0x7F }
            ) throw Failure(400)
            if (version != "HTTP/1.1" && version != "HTTP/1.0") {
                val isVersion = version.length == 8 && version.startsWith("HTTP/") &&
                    version[5].isAsciiDigit() && version[6] == '.' && version[7].isAsciiDigit()
                throw Failure(if (isVersion) 505 else 400)
            }

            val headers = mutableMapOf<String, String>()
            for (line in lines.drop(1)) {
                val colon = line.indexOf(':')
                if (colon < 0) throw Failure(400)
                val name = line.substring(0, colon)
                // An empty name or a name with spaces also rejects obsolete line folding (a line starting with SP or HTAB).
                if (name.isEmpty() || !name.all(::isTokenCharacter)) throw Failure(400)
                val value = line.substring(colon + 1).trim(' ', '\t')
                if (value.any { (it.code < 0x20 && it != '\t') || it.code == 0x7F }) throw Failure(400)
                val key = name.lowercase()
                headers[key] = headers[key]?.let { "$it, $value" } ?: value
            }

            if ("transfer-encoding" in headers) throw Failure(501)
            var bodyLength = 0
            headers["content-length"]?.let { raw ->
                // Repeated Content-Length headers arrive joined with ", " and must all agree.
                val values = raw.split(',').filter { it.isNotEmpty() }.map { it.trim(' ', '\t') }.toSet()
                val value = values.singleOrNull()
                if (value.isNullOrEmpty() || !value.all { it.isAsciiDigit() }) throw Failure(400)
                bodyLength = value.toIntOrNull() ?: Int.MAX_VALUE
            }

            val queryStart = target.indexOf('?')
            val path = percentDecode(if (queryStart < 0) target else target.substring(0, queryStart)) ?: throw Failure(400)
            val query = if (queryStart < 0) emptyMap() else parseQuery(target.substring(queryStart + 1)) ?: throw Failure(400)
            return HttpRequest(method, target, path, query, headers) to bodyLength
        }

        /** Parses `a=1&b=x%20y`, with `+` as a space. `null` on bad percent-encoding. */
        fun parseQuery(query: String): Map<String, String>? {
            val result = mutableMapOf<String, String>()
            for (pair in query.split('&')) {
                if (pair.isEmpty()) continue
                val equals = pair.indexOf('=')
                val name = decodeQueryComponent(if (equals < 0) pair else pair.substring(0, equals)) ?: return null
                val value = decodeQueryComponent(if (equals < 0) "" else pair.substring(equals + 1)) ?: return null
                result.putIfAbsent(name, value)
            }
            return result
        }

        private fun decodeQueryComponent(component: String): String? = percentDecode(component.replace('+', ' '))

        /** Decodes `%XX` escapes; `null` when an escape is broken or the bytes are not UTF-8. */
        private fun percentDecode(text: String): String? {
            if ('%' !in text) return text
            val source = text.encodeToByteArray()
            val out = ByteArrayOutputStream(source.size)
            var i = 0
            while (i < source.size) {
                val b = source[i]
                if (b == '%'.code.toByte()) {
                    if (i + 2 >= source.size) return null
                    val high = Character.digit(source[i + 1].toInt(), 16)
                    val low = Character.digit(source[i + 2].toInt(), 16)
                    if (high < 0 || low < 0) return null
                    out.write(high * 16 + low)
                    i += 3
                } else {
                    out.write(b.toInt())
                    i += 1
                }
            }
            return utf8(out.toByteArray())
        }

        private fun utf8(bytes: ByteArray): String? = try {
            bytes.decodeToString(throwOnInvalidSequence = true)
        } catch (_: CharacterCodingException) {
            null
        }

        private fun Char.isAsciiDigit() = this in '0'..'9'

        /** RFC 9110 `tchar`. */
        private fun isTokenCharacter(c: Char): Boolean =
            c in 'a'..'z' || c in 'A'..'Z' || c.isAsciiDigit() || c in "!#$%&'*+-.^_`|~"
    }
}
