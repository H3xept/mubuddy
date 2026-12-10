package com.leonardocascianelli.hidphone.agentkit

/**
 * The phone as the agent loop uses it: it can be looked at and acted on. `FramePhone` reads frames from a frame
 * server and runs the steps of an action through an executor, the app's or the rig's. [Screenshot], [ActionResult]
 * and [PhoneError] live in Screenshot.kt.
 */
interface Phone {
    /** The newest frame of the screen. Throws [PhoneError] when there is none. */
    suspend fun screenshot(): Screenshot

    /**
     * Carries out one action, then waits until the screen is quiet. The loop never passes `done` or `ask_user`.
     * Throws [PhoneError] when no later action can work either.
     */
    suspend fun perform(action: AgentAction): ActionResult
}
