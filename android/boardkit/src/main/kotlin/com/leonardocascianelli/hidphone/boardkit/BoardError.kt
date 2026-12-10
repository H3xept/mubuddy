package com.leonardocascianelli.hidphone.boardkit

/**
 * Why [BoardSession.send] failed. Each case says what the caller knows about the command. Its [message] says the
 * same in words, for a log or a model; a [Board] error reads as the board wrote it, e.g. `typed 3 of 5: bad argument`.
 */
sealed class BoardError : Exception() {
    /** Nothing was written: the command is empty, holds `\n` or `\r`, or is longer than
     * [BoardSession.MAX_COMMAND_BYTES]. */
    data object InvalidCommand : BoardError()

    /** Nothing was written: the link was not ready. */
    data object NotConnected : BoardError()

    /** The board did not run the command. */
    data class NotRun(val reason: NotRunReason) : BoardError()

    /** The board ran or refused the command and said why. */
    data class Board(val reason: BoardReason, val detail: String?) : BoardError()

    /** The board may have run the command, or may still run it. */
    data class OutcomeUnknown(val reason: UnknownReason) : BoardError()

    /** The board answered `? err <reason>` while the command was in flight: the byte stream to the board is
     * damaged. The board may have run the command. */
    data class ProtocolError(val reason: String) : BoardError()

    /** [BoardSession.abort]. A queued command was not written; for a command in flight the outcome is unknown. */
    data object Cancelled : BoardError()

    /** What happened to the command, in words for a log or a model. */
    override val message: String
        get() = when (this) {
            InvalidCommand ->
                "not sent: the command is empty, holds a line break, or is longer than ${BoardSession.MAX_COMMAND_BYTES} bytes"
            NotConnected -> "not sent: the board is not connected"
            is NotRun -> when (val r = reason) {
                NotRunReason.Busy -> "not run: the board stayed busy"
                NotRunReason.LinkLost -> "not run: the Bluetooth link went down"
                is NotRunReason.WriteFailed ->
                    r.attCode?.let { "not run: the board refused the write with ATT error $it" } ?: "not run: the write failed"
            }
            is Board -> detail?.let { "$it: ${reason.text}" } ?: reason.text
            is OutcomeUnknown -> when (reason) {
                UnknownReason.NoReply -> "outcome unknown: no reply before the deadline, and the board may still run it"
                UnknownReason.Disconnected -> "outcome unknown: the link went down after the board took the command"
            }
            is ProtocolError -> "outcome unknown: the reply stream is damaged ($reason)"
            Cancelled -> "cancelled"
        }
}

sealed interface NotRunReason {
    /** The board's queue stayed full through every retry. */
    data object Busy : NotRunReason

    /** The link went down before the board took the whole line. */
    data object LinkLost : NotRunReason

    /** The board refused a chunk of the line with this ATT error code (null: a Bluetooth error without one).
     * The line never completed. */
    data class WriteFailed(val attCode: Int?) : NotRunReason
}

sealed interface UnknownReason {
    /** No reply came before the deadline, with the link up. */
    data object NoReply : UnknownReason

    /** The link went down after the board took the line, and `result` could not tell. */
    data object Disconnected : UnknownReason
}

/** The reasons of the error table in docs/protocol.md section 1. */
sealed interface BoardReason {
    /** The form shows the right arguments. */
    data class Usage(val form: String) : BoardReason
    data object UnknownCommand : BoardReason

    /** No phone is connected and subscribed to mouse reports. */
    data object NotReady : BoardReason
    data object NotInThisPointerBuild : BoardReason
    data object BadArgument : BoardReason

    /** Bluetooth refused a report for 1 s, with this errno. */
    data class ReportFailed(val errno: Int) : BoardReason
    data object Busy : BoardReason
    data object UnknownId : BoardReason

    /** A reason the contract does not list. */
    data class Unlisted(override val text: String) : BoardReason

    /** The reason as the board writes it. */
    val text: String
        get() = when (this) {
            is Usage -> "usage: $form"
            UnknownCommand -> "unknown command"
            NotReady -> "not ready: pair the board, turn on AssistiveTouch"
            NotInThisPointerBuild -> "not in this pointer build"
            BadArgument -> "bad argument"
            is ReportFailed -> "report failed ($errno)"
            Busy -> "busy"
            UnknownId -> "unknown id"
            is Unlisted -> text
        }

    companion object {
        /** The reasons whose text has no argument. Lazy: the interface's static init must not reach its own
         * objects, which may be initializing it. */
        private val fixed by lazy { listOf(UnknownCommand, NotReady, NotInThisPointerBuild, BadArgument, Busy, UnknownId) }

        /** Parses a listed reason; null for any other text. */
        internal fun listed(text: String): BoardReason? {
            fixed.firstOrNull { it.text == text }?.let { return it }
            if (text.startsWith("usage: ")) return Usage(text.substring(7))
            if (text.startsWith("report failed (") && text.endsWith(")")) {
                text.substring(15, text.length - 1).toIntOrNull()?.let { return ReportFailed(it) }
            }
            return null
        }
    }
}

/** The text of a reply after its id: `ok [detail]` or `err [detail: ]reason`. Returns the detail on `ok` (empty
 * when there is none). */
internal fun parseReply(text: String): Result<String> {
    if (text == "ok") return Result.success("")
    if (text.startsWith("ok ")) return Result.success(text.substring(3))
    if (!text.startsWith("err ")) return Result.failure(BoardError.ProtocolError(text))
    val failure = text.substring(4)
    BoardReason.listed(failure)?.let { return Result.failure(BoardError.Board(it, null)) }
    // `typed 3 of 5: bad argument`: a detail, a colon, then the reason.
    var colon = failure.indexOf(": ")
    while (colon >= 0) {
        BoardReason.listed(failure.substring(colon + 2))?.let {
            return Result.failure(BoardError.Board(it, failure.substring(0, colon)))
        }
        colon = failure.indexOf(": ", colon + 2)
    }
    return Result.failure(BoardError.Board(BoardReason.Unlisted(failure), null))
}
