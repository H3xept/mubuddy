package com.leonardocascianelli.hidphone.run

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.ProcessLifecycleOwner
import com.leonardocascianelli.hidphone.agentkit.ActionResult
import com.leonardocascianelli.hidphone.agentkit.PhoneError
import com.leonardocascianelli.hidphone.agentkit.PlanStep
import com.leonardocascianelli.hidphone.boardkit.BoardError
import com.leonardocascianelli.hidphone.boardkit.BoardReason
import com.leonardocascianelli.hidphone.boardkit.BoardSession
import com.leonardocascianelli.hidphone.model.Hint
import kotlinx.coroutines.delay
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

/**
 * Runs one step that `ActionPlanner.steps` makes of an agent action: the executor of the app's `FramePhone`.
 *
 * @param paste writes a text to the clipboard before the `key ctrl+v` that follows; false when Android refused.
 */
class ActionRunner(private val session: BoardSession, private val paste: (String) -> Boolean) {
    /**
     * Throws [PhoneError] when no later action can work either: the board is not connected, or the phone does not
     * take its reports. A cancelled pause throws the cancellation; the loop records the action as unknown.
     */
    suspend fun run(step: PlanStep): ActionResult = when (step) {
        is PlanStep.Command -> try {
            session.send(step.line)
            ActionResult.Ok
        } catch (error: BoardError) {
            result(error)
        }
        is PlanStep.Pause -> {
            delay(step.milliseconds.milliseconds)
            ActionResult.Ok
        }
        is PlanStep.Paste ->
            if (paste(step.text)) ActionResult.Ok else ActionResult.Failed("Android refused the clipboard write")
    }

    companion object {
        /**
         * The table "Errors" of the BoardKit README: an error that says what happened to the command is `failed`;
         * an error after which the command may have run is `unknown`. A `cancelled` command may have been in flight.
         * The two errors that end the run throw the user's hint, as the user reads them.
         */
        internal fun result(error: BoardError): ActionResult = when (error) {
            BoardError.NotConnected -> throw PhoneError("${Hint.NO_BOARD}. ${Hint.CONNECT_BOARD}")
            is BoardError.Board ->
                if (error.reason == BoardReason.NotReady) throw PhoneError("${Hint.BOARD_NOT_READY}. ${Hint.READY_BOARD}")
                else ActionResult.Failed(error.message)
            BoardError.InvalidCommand, is BoardError.NotRun -> ActionResult.Failed(error.message)
            is BoardError.OutcomeUnknown, is BoardError.ProtocolError, BoardError.Cancelled ->
                ActionResult.Unknown(error.message)
        }
    }
}

/**
 * The clipboard of the agent's paste. The text is marked sensitive, so the system hides it in its clipboard preview,
 * and it goes after [LIFETIME], so it does not stay in place of the user's own clipboard.
 *
 * Android lets only the app in front read the clipboard. A clip that cannot be read may be the user's newer copy, so
 * it stays; the check runs again a moment after the app comes back in front. Create it on the main thread.
 */
class AgentClipboard(context: Context) {
    private val clipboard = context.getSystemService(ClipboardManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private var clear: Runnable? = null

    /** The pasted text whose lifetime ran out while the clipboard could not be read. Main thread only. */
    private var expired: String? = null

    init {
        ProcessLifecycleOwner.get().lifecycle.addObserver(
            LifecycleEventObserver { _, event ->
                // The window gets its focus, and with it the clipboard, a moment after the resume.
                if (event == Lifecycle.Event.ON_RESUME && expired != null) {
                    main.postDelayed({ expired?.let(::clearIfOwn) }, FOCUS_DELAY_MS)
                }
            },
        )
    }

    /** False when Android refused the write. */
    fun put(text: String): Boolean {
        val clip = ClipData.newPlainText(LABEL, text)
        clip.description.extras = PersistableBundle().apply { putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true) }
        try {
            clipboard.setPrimaryClip(clip)
        } catch (_: RuntimeException) {
            return false
        }
        val later = Runnable { clearIfOwn(text) }
        main.post {
            expired = null
            clear?.let(main::removeCallbacks)
            clear = later
            main.postDelayed(later, LIFETIME.inWholeMilliseconds)
        }
        return true
    }

    /** Clears the clipboard if it holds this app's clip of [text]; keeps [text] for later when the clip cannot be read. */
    private fun clearIfOwn(text: String) {
        clear = null
        val current = try {
            clipboard.primaryClip
        } catch (_: RuntimeException) {
            null
        }
        if (current == null) {
            // Unreadable from the background (an empty clipboard reads the same): look again in front.
            expired = text
            return
        }
        expired = null
        val own = current.description.label?.toString() == LABEL && current.itemCount > 0 &&
            current.getItemAt(0).text?.toString() == text
        if (own) {
            try {
                clipboard.clearPrimaryClip()
            } catch (_: RuntimeException) {
            }
        }
    }

    companion object {
        /** How long a text that the agent pastes stays on the clipboard. */
        val LIFETIME = 60.seconds

        /** The clip's label, by which the app knows its own paste. */
        private const val LABEL = "HIDPhone"
        private const val FOCUS_DELAY_MS = 1_000L
    }
}
