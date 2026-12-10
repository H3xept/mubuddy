package com.leonardocascianelli.hidphone.agentkit

import kotlinx.coroutines.awaitCancellation
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject

/** Records each request and answers from a script: one reply per request, the last one repeated. */
class FakeHttp(replies: List<Reply>) : HttpTransport {
    sealed interface Reply {
        data class Http(val status: Int, val body: String) : Reply

        data class Failure(val error: Exception) : Reply

        /** No answer until the coroutine is cancelled, like a server that keeps streaming. */
        data object Stall : Reply
    }

    constructor(vararg replies: Reply) : this(replies.toList())
    constructor(status: Int, body: String) : this(Reply.Http(status, body))
    constructor(error: Exception) : this(Reply.Failure(error))

    private val replies = replies.toMutableList()
    private val sent = mutableListOf<HttpRequest>()

    /** The requests so far, oldest first. */
    val requests: List<HttpRequest>
        get() = synchronized(this) { sent.toList() }

    override suspend fun data(request: HttpRequest): HttpResponse {
        val reply = synchronized(this) {
            sent += request
            if (replies.size > 1) replies.removeAt(0) else replies[0]
        }
        return when (reply) {
            is Reply.Http -> HttpResponse(reply.status, emptyMap(), reply.body.encodeToByteArray())
            is Reply.Failure -> throw reply.error
            Reply.Stall -> awaitCancellation()
        }
    }
}

/** The body as a JSON object. */
val HttpRequest.jsonBody: JsonObject
    get() = Json.parseToJsonElement(body!!.decodeToString()).jsonObject

/** A chat completion whose assistant text is [content]. */
fun chatBody(content: String): String = """{"choices": [{"message": {"content": ${JsonPrimitive(content)}}}]}"""
