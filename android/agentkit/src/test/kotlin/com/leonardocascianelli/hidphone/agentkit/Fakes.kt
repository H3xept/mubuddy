package com.leonardocascianelli.hidphone.agentkit

import kotlin.test.assertEquals
import kotlin.test.assertFailsWith

/** A screenshot that no test decodes: the prompt and the status need only its presence. */
internal val testScreen = Screenshot(byteArrayOf(1), 590, 1280)

/** Asserts that [block] throws exactly [expected]. */
internal fun assertParseError(expected: ActionParseError, input: String = "", block: () -> Unit) {
    val error = assertFailsWith<ActionParseError>(input) { block() }
    assertEquals(expected, error, input)
}
