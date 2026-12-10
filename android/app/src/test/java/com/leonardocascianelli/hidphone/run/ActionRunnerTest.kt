package com.leonardocascianelli.hidphone.run

import com.leonardocascianelli.hidphone.agentkit.ActionResult
import com.leonardocascianelli.hidphone.agentkit.PhoneError
import com.leonardocascianelli.hidphone.agentkit.PlanStep
import com.leonardocascianelli.hidphone.boardkit.BoardError
import com.leonardocascianelli.hidphone.boardkit.BoardReason
import com.leonardocascianelli.hidphone.boardkit.BoardSession
import com.leonardocascianelli.hidphone.boardkit.BoardTransport
import com.leonardocascianelli.hidphone.boardkit.LinkEvent
import com.leonardocascianelli.hidphone.boardkit.LinkState
import com.leonardocascianelli.hidphone.boardkit.UnknownReason
import com.leonardocascianelli.hidphone.model.Hint
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith

class ActionRunnerTest {
    /** A board that answers each complete command line with [reply]. */
    private class FakeBoard(private val reply: String) : BoardTransport {
        private val input = Channel<LinkEvent>(Channel.UNLIMITED)
        override val events: Flow<LinkEvent> = input.receiveAsFlow()
        private var pending = ""

        override fun write(chunk: ByteArray) {
            input.trySend(LinkEvent.WriteAcknowledged)
            pending += chunk.decodeToString()
            while ('\n' in pending) {
                val line = pending.substringBefore('\n')
                pending = pending.substringAfter('\n')
                val id = line.substringBefore(' ').toIntOrNull() ?: continue
                input.trySend(LinkEvent.Reply("$id $reply\n".encodeToByteArray()))
            }
        }

        fun ready() = input.trySend(LinkEvent.State(LinkState.Ready(244)))
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    private fun TestScope.runner(reply: String, ready: Boolean = true, paste: (String) -> Boolean = { true }): ActionRunner {
        val board = FakeBoard(reply)
        val session = BoardSession(board, backgroundScope, firstId = 100)
        if (ready) board.ready()
        runCurrent()
        return ActionRunner(session, paste)
    }

    @Test
    fun okReplyIsOk() = runTest {
        assertEquals(ActionResult.Ok, runner("ok").run(PlanStep.Command("tap 500 500")))
    }

    @Test
    fun noBoardEndsTheRunWithTheHint() = runTest {
        val error = assertFailsWith<PhoneError> { runner("ok", ready = false).run(PlanStep.Command("tap 500 500")) }
        assertEquals("${Hint.NO_BOARD}. ${Hint.CONNECT_BOARD}", error.message)
    }

    @Test
    fun boardNotReadyEndsTheRunWithTheHint() = runTest {
        val error = assertFailsWith<PhoneError> {
            runner("err ${BoardReason.NotReady.text}").run(PlanStep.Command("tap 500 500"))
        }
        assertEquals("${Hint.BOARD_NOT_READY}. ${Hint.READY_BOARD}", error.message)
    }

    @Test
    fun otherBoardErrorsFailTheAction() = runTest {
        assertEquals(ActionResult.Failed("bad argument"), runner("err bad argument").run(PlanStep.Command("tap 9999 1")))
    }

    @Test
    fun errorsAfterWhichTheCommandMayHaveRunAreUnknown() {
        assertEquals(ActionResult.Unknown("cancelled"), ActionRunner.result(BoardError.Cancelled))
        assertEquals(
            ActionResult.Unknown(BoardError.OutcomeUnknown(UnknownReason.NoReply).message),
            ActionRunner.result(BoardError.OutcomeUnknown(UnknownReason.NoReply)),
        )
        assertEquals(ActionResult.Failed(BoardError.InvalidCommand.message), ActionRunner.result(BoardError.InvalidCommand))
    }

    @Test
    fun refusedClipboardWriteFailsThePaste() = runTest {
        assertEquals(
            ActionResult.Failed("Android refused the clipboard write"),
            runner("ok", paste = { false }).run(PlanStep.Paste("hello")),
        )
    }
}
