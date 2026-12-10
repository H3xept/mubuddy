package com.leonardocascianelli.hidphone.framekit

import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject

/** A complete response. Every one closes the connection, so the head always carries `Connection: close`. */
internal class HttpResponse(
    val status: Int,
    val headers: List<Pair<String, String>> = emptyList(),
    val body: ByteArray = ByteArray(0),
) {
    fun header(name: String): String? = headers.firstOrNull { it.first.equals(name, ignoreCase = true) }?.second

    /**
     * Status line and headers, ending with the blank line. Adds `Content-Length` (except for `204`),
     * `Cache-Control: no-store` and `Connection: close`.
     */
    val head: ByteArray
        get() = buildString {
            append("HTTP/1.1 $status ${reason(status)}\r\n")
            for ((name, value) in headers) append("$name: $value\r\n")
            if (status != 204) append("Content-Length: ${body.size}\r\n")
            append("Cache-Control: no-store\r\nConnection: close\r\n\r\n")
        }.encodeToByteArray()

    /** Head and body as separate buffers, so the body is never copied. */
    val wireParts: List<ByteArray>
        get() = if (body.isEmpty()) listOf(head) else listOf(head, body)

    companion object {
        /** A JSON response; [json] is the encoded body. */
        fun json(status: Int, json: String, headers: List<Pair<String, String>> = emptyList()) =
            HttpResponse(status, listOf("Content-Type" to "application/json") + headers, json.encodeToByteArray())

        /** `{"error": message}`. */
        fun error(status: Int, message: String, headers: List<Pair<String, String>> = emptyList()) =
            json(status, buildJsonObject { put("error", JsonPrimitive(message)) }.toString(), headers)

        /** The head of an MJPEG stream. The body runs until the connection closes, so it has no `Content-Length`. */
        val streamHead: ByteArray = (
            "HTTP/1.1 200 OK\r\n" +
                "Content-Type: multipart/x-mixed-replace; boundary=frame\r\n" +
                "Cache-Control: no-store\r\n" +
                "Connection: close\r\n\r\n"
            ).encodeToByteArray()

        fun reason(status: Int): String = when (status) {
            200 -> "OK"
            204 -> "No Content"
            400 -> "Bad Request"
            401 -> "Unauthorized"
            403 -> "Forbidden"
            404 -> "Not Found"
            405 -> "Method Not Allowed"
            413 -> "Content Too Large"
            431 -> "Request Header Fields Too Large"
            500 -> "Internal Server Error"
            501 -> "Not Implemented"
            503 -> "Service Unavailable"
            505 -> "HTTP Version Not Supported"
            else -> "Status $status"
        }
    }
}
