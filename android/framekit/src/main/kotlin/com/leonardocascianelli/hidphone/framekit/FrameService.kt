package com.leonardocascianelli.hidphone.framekit

import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlin.coroutines.cancellation.CancellationException
import kotlin.time.Duration.Companion.milliseconds

internal enum class Route(val path: String, val method: String) {
    STATUS("/status", "GET"),
    FRAME("/frame.jpg", "GET"),
    STREAM("/stream", "GET"),
    CONFIG("/config", "POST"),
    CLAIM("/claim", "POST"),
}

/** What the connection should do with a request. */
internal sealed interface Reply {
    /** Send it and close. */
    class Response(val response: HttpResponse) : Reply

    /** A JPEG response: send it, count it for `fpsOut`, and close. */
    class Frame(val response: HttpResponse) : Reply

    /** Run an MJPEG stream at no more than [fps] parts per second until the client goes away. */
    data class Stream(val fps: Int) : Reply
}

/**
 * Maps a parsed request to a reply: routing, auth, and every route except the MJPEG loop itself.
 * Holds no socket state, so tests drive it directly.
 */
internal class FrameService(
    val store: FrameStore,
    val auth: TokenAuthority,
    val config: ConfigController,
    /** Turns the LAN listener on or off for `POST /config` `{"lan": ...}`. */
    val switchLan: suspend (Boolean) -> Unit,
) {
    suspend fun respond(request: HttpRequest): Reply {
        val route = Route.entries.firstOrNull { it.path == request.path }
            ?: return Reply.Response(HttpResponse.error(404, "not found"))
        if (request.method != route.method) {
            return Reply.Response(HttpResponse.error(405, "method not allowed", listOf("Allow" to route.method)))
        }
        if (route != Route.CLAIM && !auth.authorizes(request)) {
            return Reply.Response(
                HttpResponse.error(401, "missing or wrong token", listOf("WWW-Authenticate" to "Bearer")),
            )
        }
        return when (route) {
            Route.STATUS -> Reply.Response(status())
            Route.FRAME -> frame(request.query)
            Route.STREAM -> stream(request.query)
            Route.CONFIG -> Reply.Response(updateConfig(request.body))
            Route.CLAIM -> Reply.Response(claim())
        }
    }

    private fun status(): HttpResponse =
        HttpResponse.json(200, FrameJson.encodeToString(FrameStatus.serializer(), store.status(lan = config.current.lan)))

    /** Plain `/frame.jpg`, or a long poll when `after` or `wait` is present (`after` defaults to 0, `wait` to 0 ms). */
    private suspend fun frame(query: Map<String, String>): Reply {
        if ("after" in query || "wait" in query) {
            val after = (query["after"] ?: "0").toLongOrNull()?.takeIf { it >= 0 }
                ?: return Reply.Response(HttpResponse.error(400, "after must be a frame seq"))
            val wait = (query["wait"] ?: "0").toIntOrNull()?.takeIf { it in 0..MAX_WAIT_MS }
                ?: return Reply.Response(HttpResponse.error(400, "wait must be 0 to 30000"))
            store.clientBegan()
            val arrived = try {
                store.waitForFrame(after, wait.milliseconds)
            } finally {
                store.clientEnded()
            }
            if (!arrived) return Reply.Response(HttpResponse(204))
        }
        val encoded = try {
            store.latestJpeg()
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            return Reply.Response(HttpResponse.error(500, "JPEG encoding failed"))
        } ?: return Reply.Response(HttpResponse.error(503, "no frame yet"))
        return Reply.Frame(
            HttpResponse(
                200,
                listOf(
                    "Content-Type" to "image/jpeg",
                    "X-Frame-Seq" to "${encoded.seq}",
                    "X-Frame-Age-Ms" to "${store.ageMs(encoded)}",
                    "X-Frame-Width" to "${encoded.width}",
                    "X-Frame-Height" to "${encoded.height}",
                    "X-Frame-Orientation" to encoded.orientation.wire,
                ),
                encoded.jpeg,
            ),
        )
    }

    private fun stream(query: Map<String, String>): Reply {
        val raw = query["fps"] ?: return Reply.Stream(DEFAULT_STREAM_FPS)
        val fps = raw.toIntOrNull()?.takeIf { it in STREAM_FPS_RANGE }
            ?: return Reply.Response(HttpResponse.error(400, "fps must be 1 to 30"))
        return Reply.Stream(fps)
    }

    private suspend fun updateConfig(body: ByteArray): HttpResponse =
        config.apply(body, switchLan).fold(
            onSuccess = { HttpResponse.json(200, FrameJson.encodeToString(FrameConfig.serializer(), it)) },
            onFailure = { HttpResponse.error(400, it.message.orEmpty()) },
        )

    private fun claim(): HttpResponse {
        val token = auth.claim() ?: return HttpResponse.error(403, "claim window closed")
        return HttpResponse.json(200, buildJsonObject { put("token", JsonPrimitive(token)) }.toString())
    }

    companion object {
        const val MAX_WAIT_MS = 30_000
        val STREAM_FPS_RANGE = 1..30
        const val DEFAULT_STREAM_FPS = 5
    }
}
