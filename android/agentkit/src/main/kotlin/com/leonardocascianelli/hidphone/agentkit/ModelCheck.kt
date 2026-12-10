package com.leonardocascianelli.hidphone.agentkit

import java.util.Base64
import kotlinx.serialization.json.JsonPrimitive

/**
 * Sends one request that proves [endpoint] can fill this role: the server answers, it accepts the key, it knows the
 * model, and the model sees the image. The image is plain red, and the check passes only when the answer names red:
 * a server that drops the image cannot know it. Throws a [ModelClientError] whose message says what is wrong.
 * A chat endpoint sends its options; with JSON replies the answer must be a JSON object whose `colour` names red,
 * so a model that answers in prose fails as it would fail each step of a run.
 *
 * The request is not retried, so the check takes at most the client's timeout: 60 s for chat, 30 s for Jev.
 */
suspend fun ModelRole.check(endpoint: Endpoint, transport: HttpTransport = UrlConnectionTransport()) {
    val answer: String
    when (this) {
        ModelRole.CHAT -> {
            val client = ModelClient(endpoint, transport = transport).apply { retries = false }
            // A server that takes `json_object` requires the word JSON in the messages.
            val ask = if (endpoint.jsonMode) {
                """What colour is this image? Reply with a JSON object: {"colour": "<one word>"}"""
            } else {
                "What colour is this image? Reply with one word."
            }
            val reply = client.complete(Prompt("You check that a server works.", ask), ModelCheck.redImage.jpeg)
            answer = if (endpoint.jsonMode) {
                val colour = runCatching { ActionParser.firstJsonObject(reply)["colour"] }.getOrNull() as? JsonPrimitive
                if (colour == null || !colour.isString) {
                    throw ModelClientError.MalformedResponse(
                        "the model answered ${JsonPrimitive(reply)}, not a JSON object with a \"colour\" text",
                    )
                }
                colour.content
            } else {
                reply
            }
            if (ModelCheck.namesRed(answer)) return
        }
        ModelRole.JEV -> {
            val client = JevClient(endpoint, transport = transport).apply { retries = false }
            // Red is not the first option, because Jev leans toward the first one.
            val question = JevQuestion.Choice(
                "Which colour fills the image `screen`?", listOf("blue", "green", "red", "yellow"),
            )
            answer = client.ask(emptyMap(), ModelCheck.redImage, mapOf("colour" to question)).choice("colour")
                ?: throw ModelClientError.MalformedResponse("no answer to the question")
            if (answer == "red") return
        }
    }
    throw ModelClientError.MalformedResponse(
        "the model answered ${JsonPrimitive(answer)} about a red image, so it does not see images",
    )
}

internal object ModelCheck {
    /** A 320 x 320 red JPEG at quality 0.6: within Jev's image limits (280 to 1568 px per side), and 2 KB. */
    val redImage = Screenshot(
        Base64.getDecoder().decode(
            "/9j/4AAQSkZJRgABAgAAAQABAAD/2wBDAA0JCgsKCA0LCgsODg0PEyAVExISEyccHhcgLikxMC4pLSwzOko+MzZGNywtQFdBRkxOUlNS" +
            "Mj5aYVpQYEpRUk//2wBDAQ4ODhMREyYVFSZPNS01T09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09P" +
            "T0//wAARCAFAAUADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQID" +
            "AAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlq" +
            "c3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3" +
            "+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEI" +
            "FEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImK" +
            "kpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDn" +
            "6KKK8Y/SQooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiig" +
            "AooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKK" +
            "KKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiig" +
            "AooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKK" +
            "KKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiig" +
            "AooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKK" +
            "KKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiig" +
            "AooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKK" +
            "KKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiig" +
            "AooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKK" +
            "KKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiig" +
            "AooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKK" +
            "KKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiig" +
            "AooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKK" +
            "KKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiig" +
            "AooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKK" +
            "KKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiig" +
            "AooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKK" +
            "KKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiig" +
            "AooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKK" +
            "KKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigD//Z"
        ),
        320,
        320,
    )

    /** Whether [text] holds the word red, in any case. */
    fun namesRed(text: String): Boolean = text.lowercase().split(Regex("[^\\p{L}]+")).contains("red")
}
