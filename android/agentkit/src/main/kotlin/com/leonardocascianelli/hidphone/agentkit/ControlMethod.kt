package com.leonardocascianelli.hidphone.agentkit

/**
 * How the agent turns a screenshot into an action. Each entry is one [Decider] adapter; the loop, the phone and the
 * settings screen need no change for a new one. [wire] is the stored name and the run log's `method`.
 */
enum class ControlMethod(val wire: String) {
    /** The chat model chooses the action and gives the tap point as coordinates. */
    MODEL("model"),

    /** The chat model chooses the action and describes the element; Jev finds the element on the screenshot. */
    MODEL_WITH_JEV("modelWithJev"),

    /** The chat model writes a plan once; Jev chooses each action and finds the element. Experimental. */
    JEV_WITH_PLAN("jevWithPlan");

    val title: String
        get() = when (this) {
            MODEL -> "Model alone"
            MODEL_WITH_JEV -> "Model + Jev"
            JEV_WITH_PLAN -> "Jev with a plan"
        }

    /** One line for the settings screen. */
    val summary: String
        get() = when (this) {
            MODEL -> "The chat model chooses each action and where to tap."
            MODEL_WITH_JEV -> "The chat model chooses each action. Jev finds where to tap."
            JEV_WITH_PLAN -> "Experimental. The chat model writes a plan once; Jev carries it out, fast."
        }

    /** The models this method calls, in the order the settings screen shows them. */
    val needs: List<ModelRole>
        get() = when (this) {
            MODEL -> listOf(ModelRole.CHAT)
            MODEL_WITH_JEV, JEV_WITH_PLAN -> listOf(ModelRole.CHAT, ModelRole.JEV)
        }

    /**
     * What a run log keeps about this method and its models: `method`, the model name of each role it needs, and
     * the chat options that change the model's time and reply (`chat_effort`, `chat_max_tokens`, `chat_json`;
     * `default` for an option that the endpoint leaves to the server). Never a key.
     */
    fun runInfo(models: ModelSettings): Map<String, String> {
        val chat = models[ModelRole.CHAT]
        return mapOf("method" to wire) + needs.associate { it.wire to models[it].model } + mapOf(
            "chat_effort" to (chat.reasoningEffort?.wire ?: "default"),
            "chat_max_tokens" to (chat.maxTokens?.toString() ?: "default"),
            "chat_json" to chat.jsonMode.toString(),
        )
    }

    companion object {
        val DEFAULT = MODEL_WITH_JEV

        fun ofWire(wire: String): ControlMethod? = entries.firstOrNull { it.wire == wire }
    }
}
