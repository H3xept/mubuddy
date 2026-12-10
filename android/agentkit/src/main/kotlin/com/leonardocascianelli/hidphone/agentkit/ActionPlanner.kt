package com.leonardocascianelli.hidphone.agentkit

import com.leonardocascianelli.hidphone.framekit.FrameOrientation

/** One step that carries out part of an action on the phone, in order. */
sealed interface PlanStep {
    /** A board command line without the id and without `\n`, e.g. `tap 16384 2883`. The runner sends it and waits
     * for the reply. */
    data class Command(val line: String) : PlanStep

    /** The runner sleeps this long before the next step. */
    data class Pause(val milliseconds: Int) : PlanStep

    /** The runner writes this text to the clipboard. It does not send anything to the board: the planner always
     * follows it with [ActionPlanner.paste]. */
    data class Paste(val text: String) : PlanStep
}

/**
 * Expands an [AgentAction] into board commands per docs/protocol.md sections 1 and 3, "On Android".
 * `done`, `ask_user` and `give_up` expand to no step: the agent loop handles them and the phone never sees them.
 * `find` expands to no step either: `ChatDecider` turns it into swipes. `open_app` expands to no step: the phone
 * starts the app through its [AppLauncher], without the board.
 */
object ActionPlanner {
    /** The most text bytes one `type` command carries. */
    const val maxTypeChunkBytes = 200

    /** The largest board unit, on each axis. */
    const val maxUnit = 32767

    /**
     * The board's key that leaves the app in front. Android's key character map turns Alt+Escape into HOME, only as
     * a fallback, so a focused text field that consumes Escape keeps it; `cmd+h` and `cmd+return` do nothing on the
     * API 35 emulator. So `FramePhone` starts the home screen through its launcher first and sends this key as the
     * fallback of its check after `home`, or on each try when it has no launcher.
     */
    val home: PlanStep = PlanStep.Command("key alt+escape")

    /** The system's Back: Meta+Escape is Android's Back shortcut. */
    val back: PlanStep = PlanStep.Command("key cmd+escape")

    /** Android's paste shortcut, after a [PlanStep.Paste]. */
    val paste: PlanStep = PlanStep.Command("key ctrl+v")

    /**
     * A swipe is a drag across the middle of the screen over this length, 0..1000 on the screenshot, and time. On
     * the rig a drag of 500 up (`drag 16384 26214 16384 9830 400`) scrolled a list by about a page.
     */
    internal const val swipeLength = 500
    internal const val swipeMs = 400

    /** The drag of a swipe: centred on the screen, in the finger's direction. */
    fun drag(direction: SwipeDirection): AgentAction {
        val near = 500 - swipeLength / 2
        val far = 500 + swipeLength / 2
        return when (direction) {
            SwipeDirection.UP -> AgentAction.Drag(500, far, 500, near, swipeMs)
            SwipeDirection.DOWN -> AgentAction.Drag(500, near, 500, far, swipeMs)
            SwipeDirection.LEFT -> AgentAction.Drag(far, 500, near, 500, swipeMs)
            SwipeDirection.RIGHT -> AgentAction.Drag(near, 500, far, 500, swipeMs)
        }
    }

    /**
     * The steps of [action] on a screen shown in [orientation], the orientation of the screenshot the model saw. The
     * touch build's units follow the phone's natural (portrait) frame, so each point turns from the screen as shown
     * into natural units (docs/protocol.md section 3, "On Android").
     */
    fun steps(action: AgentAction, orientation: FrameOrientation = FrameOrientation.UP): List<PlanStep> =
        when (action) {
            is AgentAction.Tap -> listOf(PlanStep.Command("tap ${point(action.x, action.y, orientation)}"))
            is AgentAction.Longpress ->
                listOf(PlanStep.Command("longpress ${point(action.x, action.y, orientation)} ${action.ms}"))
            is AgentAction.Drag -> listOf(
                PlanStep.Command(
                    "drag ${point(action.x1, action.y1, orientation)} ${point(action.x2, action.y2, orientation)} " +
                        "${action.ms}",
                ),
            )
            is AgentAction.Swipe -> steps(drag(action.direction), orientation)
            is AgentAction.Type -> typingSteps(action.text)
            is AgentAction.Key -> listOf(PlanStep.Command("key ${action.combo}"))
            AgentAction.Home -> listOf(home)
            AgentAction.Back -> listOf(back)
            is AgentAction.Wait -> listOf(PlanStep.Pause(action.ms))
            is AgentAction.OpenApp, is AgentAction.Find, is AgentAction.Done, is AgentAction.AskUser,
            is AgentAction.GiveUp -> emptyList()
        }

    /** The board's units of a screenshot point (0..1000 each) shown in [orientation], as `X Y` in natural units. */
    private fun point(x: Int, y: Int, orientation: FrameOrientation): String {
        val (naturalX, naturalY) = orientation.toNatural(boardUnits(x), boardUnits(y), maxUnit)
        return "$naturalX $naturalY"
    }

    /**
     * Maps a screenshot coordinate (0..1000) to board units (0..32767): `round(v * 32767 / 1000)`, halves rounded
     * up, in exact integer math.
     */
    fun boardUnits(v: Int): Int = (v * maxUnit + 500) / 1000

    /**
     * Typing rules from docs/protocol.md section 3.
     * - Only printable ASCII, tab and `\n`: each line goes out as `type` commands of at most 200 bytes; each `\n`
     *   becomes `key return`. Every leading space of a chunk becomes `key space`, because the board drops spaces
     *   after `type `.
     * - Any other character (including `\r`): the whole text goes through the clipboard and `key ctrl+v`.
     */
    fun typingSteps(text: String): List<PlanStep> {
        val typeable = text.all { it == '\n' || it == '\t' || it in ' '..'~' }
        if (!typeable) return listOf(PlanStep.Paste(text), paste)
        val steps = mutableListOf<PlanStep>()
        text.split('\n').forEachIndexed { index, line ->
            if (index > 0) steps += PlanStep.Command("key return")
            // Every character is ASCII here, so a character is a byte.
            for (chunk in line.chunked(maxTypeChunkBytes)) {
                val words = chunk.trimStart(' ')
                repeat(chunk.length - words.length) { steps += PlanStep.Command("key space") }
                if (words.isNotEmpty()) steps += PlanStep.Command("type $words")
            }
        }
        return steps
    }
}
