package com.leonardocascianelli.hidphone.agentkit

/**
 * The [Decider] of this method over the endpoints in [models]. Make one per run: a decider keeps the rest of a reply
 * or its plan from one step to the next.
 *
 * @param reader reads the screen for `find`; the app's reads it on the device.
 * @param codec fits a screenshot for Jev and compares two screenshots.
 * @param transport null sends through a [UrlConnectionTransport] that adds an `http` event to [trace] per attempt.
 * @param trace the run's trace; each client of the decider adds its events to it.
 */
fun ControlMethod.makeDecider(
    models: ModelSettings,
    reader: ScreenReader,
    codec: ImageCodec,
    transport: HttpTransport? = null,
    trace: StepTrace? = null,
): Decider {
    val http = transport ?: UrlConnectionTransport(trace)
    val chat = ModelClient(models[ModelRole.CHAT], transport = http, trace = trace)
    fun jev() = JevClient(models[ModelRole.JEV], transport = http, trace = trace)
    return when (this) {
        ControlMethod.MODEL -> ChatDecider(chat, null, reader, codec)
        ControlMethod.MODEL_WITH_JEV -> ChatDecider(chat, JevLocator(jev(), codec), reader, codec)
        ControlMethod.JEV_WITH_PLAN -> PlanDecider(chat, jev(), codec)
    }
}
