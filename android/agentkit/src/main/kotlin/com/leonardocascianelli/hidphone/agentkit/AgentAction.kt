package com.leonardocascianelli.hidphone.agentkit

import java.text.BreakIterator
import java.util.Locale
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * One action from the model, as defined in docs/protocol.md section 3.
 * Coordinates are integers from 0 to 1000 on the screenshot, top-left origin.
 */
sealed interface AgentAction {
    data class Tap(val x: Int, val y: Int) : AgentAction
    data class Longpress(val x: Int, val y: Int, val ms: Int) : AgentAction
    data class Drag(val x1: Int, val y1: Int, val x2: Int, val y2: Int, val ms: Int) : AgentAction

    /** One finger across the middle of the screen; [ActionPlanner.drag] gives the drag. */
    data class Swipe(val direction: SwipeDirection) : AgentAction

    /**
     * Swipes in [direction] until a line of the screen shows [text], at most [ActionLimits.findSwipes] times. The
     * decider expands it into swipes, so the phone never gets it.
     */
    data class Find(val text: String, val direction: SwipeDirection) : AgentAction
    data class Type(val text: String) : AgentAction
    data class Key(val combo: String) : AgentAction
    data object Home : AgentAction

    /** The system's Back: Android only (docs/protocol.md section 3, "On Android"). */
    data object Back : AgentAction
    /** [appName] is the contract field `name`; `name` of an action is its `action` value. */
    data class OpenApp(val appName: String) : AgentAction
    data class Wait(val ms: Int) : AgentAction
    data class Done(val summary: String) : AgentAction
    data class AskUser(val question: String) : AgentAction
    data class GiveUp(val reason: String) : AgentAction

    /** The `action` value in the JSON object. */
    val name: String get() = kind.wire

    /**
     * An action without its fields. [wire] is the contract's `action` name, and [ActionParser] switches over the
     * entries, so a new action cannot get a name without a parser for it.
     */
    enum class Kind(val wire: String) {
        TAP("tap"), LONGPRESS("longpress"), DRAG("drag"), SWIPE("swipe"), FIND("find"), TYPE("type"), KEY("key"),
        HOME("home"), BACK("back"), OPEN_APP("open_app"), WAIT("wait"), DONE("done"), ASK_USER("ask_user"),
        GIVE_UP("give_up");

        companion object {
            fun ofWire(wire: String): Kind? = entries.firstOrNull { it.wire == wire }
        }
    }

    val kind: Kind
        get() = when (this) {
            is Tap -> Kind.TAP
            is Longpress -> Kind.LONGPRESS
            is Drag -> Kind.DRAG
            is Swipe -> Kind.SWIPE
            is Find -> Kind.FIND
            is Type -> Kind.TYPE
            is Key -> Kind.KEY
            Home -> Kind.HOME
            Back -> Kind.BACK
            is OpenApp -> Kind.OPEN_APP
            is Wait -> Kind.WAIT
            is Done -> Kind.DONE
            is AskUser -> Kind.ASK_USER
            is GiveUp -> Kind.GIVE_UP
        }

    companion object {
        /** Every `action` value the contract defines, in contract order. */
        val names: List<String> = Kind.entries.map { it.wire }
    }
}

/** The direction of the finger in a `swipe`: `up` shows what is below. */
enum class SwipeDirection(val wire: String) {
    UP("up"), DOWN("down"), LEFT("left"), RIGHT("right");

    companion object {
        fun ofWire(wire: String): SwipeDirection? = entries.firstOrNull { it.wire == wire }
    }
}

/**
 * A parsed model reply: the action plus the optional `reason` the run log stores, and the `plan` and `note` that
 * `AgentLoop` keeps in its [RunMemory].
 */
data class AgentDecision(
    val action: AgentAction,
    val reason: String? = null,
    /** Set when the model named a `target` and a `Locator` found the tap point. */
    val grounding: Grounding? = null,
    /** The model's plan for the rest of the run; null keeps the plan it wrote before. */
    val plan: String? = null,
    /** A fact for a later step. */
    val note: String? = null,
) {
    /**
     * A short sentence for the UI, e.g. `Tap "the Wi-Fi row"`, `Open Settings`, `Swipe up`, `Wait 1.5 s`.
     * Targets and texts stay whole, so the UI limits the lines; a line break shows as `⏎`, so the title is one line.
     */
    val title: String
        get() = when (val a = action) {
            is AgentAction.Tap -> grounding?.let { "Tap ${q(it.target)}" } ?: "Tap at ${a.x}, ${a.y}"
            is AgentAction.Longpress -> grounding?.let { "Long press ${q(it.target)}" } ?: "Long press at ${a.x}, ${a.y}"
            is AgentAction.Drag -> {
                val dx = a.x2 - a.x1
                val dy = a.y2 - a.y1
                if (Math.abs(dy) >= Math.abs(dx)) if (dy < 0) "Drag up" else "Drag down"
                else if (dx < 0) "Drag left" else "Drag right"
            }
            is AgentAction.Swipe -> "Swipe ${a.direction.wire}"
            is AgentAction.Find -> "Find ${q(a.text)}"
            is AgentAction.Type -> "Type ${q(a.text)}"
            is AgentAction.Key -> "Press ${a.combo}"
            AgentAction.Home -> "Go home"
            AgentAction.Back -> "Go back"
            is AgentAction.OpenApp -> "Open ${a.appName}"
            is AgentAction.Wait -> "Wait ${seconds(a.ms)} s"
            is AgentAction.Done -> "Done"
            is AgentAction.AskUser -> "Ask ${q(a.question)}"
            is AgentAction.GiveUp -> "Give up"
        }

    /**
     * The decision as a compact contract JSON object with sorted keys, so `action` comes first.
     * Defaults are written out (`ms` is always present). With a grounding it writes `target` instead of `x` and `y`,
     * as the model wrote it. Used for history lines and the stuck rule, so it leaves out `plan` and `note`: the
     * prompt shows them on their own, and a new note does not make an action another one.
     */
    val jsonText: String
        get() {
            val drop = if (grounding != null) setOf("x", "y", "plan", "note") else setOf("plan", "note")
            return compactJson(fields - drop)
        }

    /**
     * Every field of the decision: the contract fields, `target` when grounded, `reason`, `plan` and `note`. The
     * `reason` of `give_up` is its contract field, which replaces the decision's own.
     */
    internal val fields: Map<String, JsonElement>
        get() {
            val o = linkedMapOf<String, JsonElement>("action" to JsonPrimitive(action.name))
            grounding?.let { o["target"] = JsonPrimitive(it.target) }
            reason?.let { o["reason"] = JsonPrimitive(it) }
            plan?.let { o["plan"] = JsonPrimitive(it) }
            note?.let { o["note"] = JsonPrimitive(it) }
            fun put(vararg pairs: Pair<String, Any>) = pairs.forEach { (k, v) ->
                o[k] = if (v is Int) JsonPrimitive(v) else JsonPrimitive(v.toString())
            }
            when (val a = action) {
                is AgentAction.Tap -> put("x" to a.x, "y" to a.y)
                is AgentAction.Longpress -> put("x" to a.x, "y" to a.y, "ms" to a.ms)
                is AgentAction.Drag -> put("x1" to a.x1, "y1" to a.y1, "x2" to a.x2, "y2" to a.y2, "ms" to a.ms)
                is AgentAction.Swipe -> put("direction" to a.direction.wire)
                is AgentAction.Find -> put("text" to a.text, "direction" to a.direction.wire)
                is AgentAction.Type -> put("text" to a.text)
                is AgentAction.Key -> put("combo" to a.combo)
                AgentAction.Home, AgentAction.Back -> Unit
                is AgentAction.OpenApp -> put("name" to a.appName)
                is AgentAction.Wait -> put("ms" to a.ms)
                is AgentAction.Done -> put("summary" to a.summary)
                is AgentAction.AskUser -> put("question" to a.question)
                is AgentAction.GiveUp -> put("reason" to a.reason)
            }
            return o
        }

    private companion object {
        fun q(s: String): String = "\"" + s.split("\r\n", "\n", "\r", "\u000B", "\u000C", "\u0085", "\u2028", "\u2029")
            .joinToString("⏎") + "\""

        /** `%g` of Swift: 1.5, 0.1, 10, without trailing zeros. */
        fun seconds(ms: Int): String =
            if (ms % 1000 == 0) (ms / 1000).toString()
            else java.math.BigDecimal(ms).movePointLeft(3).stripTrailingZeros().toPlainString()
    }
}

/** [fields] as compact JSON with sorted keys. It holds only strings, numbers, arrays and objects. */
internal fun compactJson(fields: Map<String, JsonElement>): String = JsonObject(fields.toSortedMap()).toString()

/** Value ranges from docs/protocol.md section 3. The parser and the prompt both read these. */
object ActionLimits {
    val coordinate = 0..1000
    val longpressMs = 300..5000
    const val longpressDefaultMs = 800
    val dragMs = 100..5000
    const val dragDefaultMs = 400
    val waitMs = 100..10000

    /** `type.text` length in user-perceived characters (grapheme clusters), as Swift counts a `String`. */
    val textLength = 1..500

    /** `find.text` length in characters: one line of the screen. */
    val findTextLength = 1..80

    /** The most swipes of one `find`. */
    const val findSwipes = 6

    /** How many further actions a reply's `then` holds. */
    val thenCount = 1..3

    /** A board line holds at most 255 bytes; `key ` takes 4 of them. */
    const val maxComboBytes = 251
}

/**
 * Text measured in user-perceived characters (extended grapheme clusters), as Swift's `String.count` and
 * `prefix` measure it: an emoji with its modifiers or a letter with a combining accent is one character.
 */
internal object Graphemes {
    fun count(text: String): Int {
        if (text.all { it.code < 0x80 } && '\r' !in text) return text.length
        val breaks = BreakIterator.getCharacterInstance(Locale.ROOT).apply { setText(text) }
        var n = 0
        while (breaks.next() != BreakIterator.DONE) n++
        return n
    }

    /** The first [n] characters of [text]. */
    fun prefix(text: String, n: Int): String {
        val breaks = BreakIterator.getCharacterInstance(Locale.ROOT).apply { setText(text) }
        var end = 0
        repeat(n) {
            val next = breaks.next()
            if (next == BreakIterator.DONE) return text
            end = next
        }
        return text.substring(0, end)
    }

    /** True for each character that Swift's `Character.isNewline` accepts. */
    fun isNewline(c: Char): Boolean = c in "\n\r\u000B\u000C\u0085\u2028\u2029"
}
