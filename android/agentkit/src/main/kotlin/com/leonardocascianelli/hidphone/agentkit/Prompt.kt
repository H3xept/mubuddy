package com.leonardocascianelli.hidphone.agentkit

/** The two texts of one chat request: the system message and the user message that goes with the screenshot. */
data class Prompt(val system: String, val user: String)
