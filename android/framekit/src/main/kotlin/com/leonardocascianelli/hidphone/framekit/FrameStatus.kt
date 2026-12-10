package com.leonardocascianelli.hidphone.framekit

import kotlinx.serialization.Serializable

/** The `/status` body (`docs/protocol.md` section 2). The server encodes it and [FrameClient] decodes it. */
@Serializable
data class FrameStatus(
    val live: Boolean,
    val seq: Long,
    val ageMs: Int,
    val width: Int,
    val height: Int,
    val orientation: FrameOrientation,
    val fpsIn: Double,
    val fpsOut: Double,
    val clients: Int,
    val lan: Boolean,
)
