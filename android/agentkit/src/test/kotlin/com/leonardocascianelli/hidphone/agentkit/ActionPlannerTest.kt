package com.leonardocascianelli.hidphone.agentkit

import com.leonardocascianelli.hidphone.agentkit.PlanStep.Command
import com.leonardocascianelli.hidphone.agentkit.PlanStep.Paste
import com.leonardocascianelli.hidphone.agentkit.PlanStep.Pause
import com.leonardocascianelli.hidphone.framekit.FrameOrientation
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class ActionPlannerTest {
    @Test
    fun mapsCoordinatesToBoardUnits() {
        for ((v, units) in listOf(0 to 0, 500 to 16384, 1000 to 32767, 1 to 33, 999 to 32734)) {
            assertEquals(units, ActionPlanner.boardUnits(v), "$v")
        }
    }

    @Test
    fun plansSingleStepActions() {
        val cases = listOf(
            AgentAction.Tap(0, 1000) to listOf(Command("tap 0 32767")),
            AgentAction.Tap(500, 500) to listOf(Command("tap 16384 16384")),
            AgentAction.Longpress(500, 0, 800) to listOf(Command("longpress 16384 0 800")),
            AgentAction.Drag(500, 800, 500, 200, 400) to listOf(Command("drag 16384 26214 16384 6553 400")),
            AgentAction.Key("cmd+space") to listOf(Command("key cmd+space")),
            AgentAction.Wait(1500) to listOf(Pause(1500)),
            AgentAction.Done("Wi-Fi is on.") to emptyList(),
            AgentAction.AskUser("Which network?") to emptyList(),
            AgentAction.GiveUp("No Camera app") to emptyList(),
            AgentAction.Find("About", SwipeDirection.UP) to emptyList(),
            AgentAction.Swipe(SwipeDirection.UP) to listOf(Command("drag 16384 24575 16384 8192 400")),
            AgentAction.Swipe(SwipeDirection.DOWN) to listOf(Command("drag 16384 8192 16384 24575 400")),
            AgentAction.Swipe(SwipeDirection.LEFT) to listOf(Command("drag 24575 16384 8192 16384 400")),
            AgentAction.Swipe(SwipeDirection.RIGHT) to listOf(Command("drag 8192 16384 24575 16384 400")),
        )
        for ((action, steps) in cases) assertEquals(steps, ActionPlanner.steps(action), "$action")
    }

    /**
     * The touch build's units follow the phone's natural (portrait) frame. In `right` the top of the phone points
     * left, so the shown top-left area is near the natural top-right corner.
     */
    @Test
    fun aTapInRightLandsInNaturalUnits() {
        assertEquals(
            listOf(Command("tap 26214 3277")),
            ActionPlanner.steps(AgentAction.Tap(100, 200), FrameOrientation.RIGHT),
        )
    }

    @Test
    fun everyPointActionTurnsWithTheOrientation() {
        assertEquals(
            listOf(Command("longpress 6553 29490 800")),
            ActionPlanner.steps(AgentAction.Longpress(100, 200, 800), FrameOrientation.LEFT),
        )
        assertEquals(
            listOf(Command("drag 16383 6553 16383 26214 400")),
            ActionPlanner.steps(AgentAction.Drag(500, 800, 500, 200, 400), FrameOrientation.DOWN),
        )
    }

    /** A swipe up on the screen as shown in `right` moves the finger toward the phone's right edge. */
    @Test
    fun aSwipeUpInRightIsADragAlongNaturalX() {
        assertEquals(
            listOf(Command("drag 8192 16384 24575 16384 400")),
            ActionPlanner.steps(AgentAction.Swipe(SwipeDirection.UP), FrameOrientation.RIGHT),
        )
    }

    /** Android's key character map turns Alt+Escape into HOME and Meta+Escape into BACK (docs/protocol.md, "On
     * Android"). The board's `home` verb is the iPhone's swipe. */
    @Test
    fun homeAndBackAreAndroidShortcuts() {
        assertEquals(listOf(Command("key alt+escape")), ActionPlanner.steps(AgentAction.Home))
        assertEquals(listOf(Command("key cmd+escape")), ActionPlanner.steps(AgentAction.Back))
        assertEquals(Command("key alt+escape"), ActionPlanner.home)
    }

    /** The phone starts the app through its launcher: no Spotlight, no board command. */
    @Test
    fun openAppSendsNoBoardCommand() {
        assertEquals(emptyList(), ActionPlanner.steps(AgentAction.OpenApp("App Store")))
        assertEquals(emptyList(), ActionPlanner.steps(AgentAction.OpenApp("微信")))
    }

    @Test
    fun typesShortAscii() {
        assertEquals(listOf(Command("type Hello, world! 42")), ActionPlanner.steps(AgentAction.Type("Hello, world! 42")))
    }

    @Test
    fun keepsTabsAndTrailingSpacesInType() {
        assertEquals(listOf(Command("type a\tb  ")), ActionPlanner.steps(AgentAction.Type("a\tb  ")))
    }

    @Test
    fun sendsLeadingSpacesAsKeySpace() {
        assertEquals(
            listOf(Command("key space"), Command("key space"), Command("type hi there")),
            ActionPlanner.steps(AgentAction.Type("  hi there")),
        )
        assertEquals(listOf(Command("key space")), ActionPlanner.steps(AgentAction.Type(" ")))
    }

    @Test
    fun chunksLongAsciiAt200BytesWithLeadingSpaceHandling() {
        val a = "a".repeat(200)
        val b = "b".repeat(199)
        val c = "c".repeat(50)
        val text = "$a $b$c"
        assertEquals(450, text.length)

        val steps = ActionPlanner.steps(AgentAction.Type(text))

        assertEquals(listOf(Command("type $a"), Command("key space"), Command("type $b"), Command("type $c")), steps)
        for (step in steps) assertTrue((step as Command).line.toByteArray().size <= 255)
    }

    @Test
    fun turnsNewlinesIntoReturn() {
        assertEquals(
            listOf(
                Command("key return"), Command("type first"), Command("key return"), Command("type second"),
                Command("key return"), Command("key return"), Command("key space"), Command("type third"),
                Command("key return"),
            ),
            ActionPlanner.steps(AgentAction.Type("\nfirst\nsecond\n\n third\n")),
        )
    }

    /** Android pastes with Ctrl+V; Cmd+V does nothing there. */
    @Test
    fun sendsNonAsciiThroughTheClipboard() {
        for (text in listOf("Café au lait\nplease", "On my way 🚗", "你好", "carriage\r\nreturn")) {
            assertEquals(listOf(Paste(text), Command("key ctrl+v")), ActionPlanner.steps(AgentAction.Type(text)), text)
        }
    }
}
