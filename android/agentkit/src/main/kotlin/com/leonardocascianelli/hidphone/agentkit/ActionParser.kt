package com.leonardocascianelli.hidphone.agentkit

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * Why a model reply is not a valid action. [message] is written for the model: the loop puts it in the next prompt
 * and asks again.
 */
sealed class ActionParseError : Exception() {
    /** The reply has no `{`. */
    data object NoJsonObject : ActionParseError()

    /**
     * The reply has `{` but no balanced `{...}` that is valid JSON. In the strict scan also: a `{` before the first
     * valid object is never closed, as in a reply that was cut off.
     */
    data object InvalidJson : ActionParseError()

    /** A required field is absent. [action] is null when `action` itself is missing. */
    data class MissingField(val field: String, val action: String?) : ActionParseError()

    /** A field holds the wrong JSON type, e.g. a string where an integer belongs. */
    data class WrongType(val field: String, val expected: String, val got: String) : ActionParseError()

    /** A field holds a value outside its contract range. */
    data class OutOfRange(val field: String, val allowed: String, val got: String) : ActionParseError()

    /** `action` names no contract action. */
    data class UnknownAction(val name: String) : ActionParseError()

    /** A `tap`, a `longpress`, or a `type` with `target` gave `x` or `y` where the control method asks for `target`. */
    data class CoordinatesInsteadOfTarget(val action: String) : ActionParseError()

    /** A coordinate of [action] is not one integer from 0 to 1000, e.g. an array or a pixel value. */
    data class BadCoordinate(val field: String, val action: String, val got: String) : ActionParseError()

    /**
     * A `type` with `target` whose text starts with a line break: no text comes before the Return, so nothing can
     * show that the typing reached the element before the Return goes out.
     */
    data object LineBreakBeforeTargetText : ActionParseError()

    /** [action], which ends the run or waits for the user, carries `then`. */
    data class ThenAfterEnd(val action: String) : ActionParseError()

    /** An entry of `then` is an action that `then` does not allow. */
    data class NotAllowedInThen(val action: String) : ActionParseError()

    /** An entry of `then` carries its own `then`. */
    data object NestedThen : ActionParseError()

    /** A `type` in `then` without `target` holds a line break: a Return that nothing checked before it submits. */
    data object ReturnInThen : ActionParseError()

    /** Entry [entry] (1-based) of `then` is not valid for [cause]. */
    data class InThen(val entry: Int, override val cause: ActionParseError) : ActionParseError()

    // A function, not a getter: in a getter `field` would name the backing field.
    override val message: String get() = text()

    private fun text(): String {
        val actions = AgentAction.names.joinToString(", ")
        return when (this) {
            NoJsonObject -> """No JSON object found. Reply with exactly one JSON object, like {"action": "home"}."""
            InvalidJson -> "The reply has no valid JSON object. Check the quotes, commas and braces, " +
                "and reply with exactly one JSON object."
            is MissingField ->
                if (action != null) "Missing field \"$field\" for action \"$action\"."
                else "Missing field \"$field\". Use one of: $actions."
            is WrongType -> "Field \"$field\" must be $expected, got $got."
            is OutOfRange -> "Field \"$field\" must be $allowed, got $got."
            is UnknownAction -> "Unknown action \"$name\". Use one of: $actions."
            is CoordinatesInsteadOfTarget -> {
                val example = if (action == "type") """{"action": "type", "target": "the search field", "text": "milk"}"""
                else """{"action": "$action", "target": "the Wi-Fi row"}"""
                "Action \"$action\" takes \"target\", not \"x\" and \"y\". Describe the element, like $example."
            }
            LineBreakBeforeTargetText ->
                """A "type" with "target" must not start its text with a line break: the text before the """ +
                    "line break is what shows that the typing reached the element. To press Return in the field " +
                    """that holds the cursor, leave "target" out, like {"action": "type", "text": "\n"}."""
            is ThenAfterEnd ->
                """Action "$action" takes no "then": no action follows it in the same reply. Leave "then" out."""
            is NotAllowedInThen -> {
                val allowed = ActionParser.thenKinds.joinToString(", ") { it.wire }
                """Action "$action" cannot go into "then", which takes only $allowed. Send "$action" """ +
                    "as the first action of a later reply."
            }
            NestedThen ->
                """An action inside "then" cannot have its own "then". Put every further action into the one """ +
                    """"then" of the reply, at most ${ActionLimits.thenCount.last}."""
            ReturnInThen ->
                """A "type" inside "then" may hold a line break only with "target": nothing would check that the """ +
                    "text went into the right field before the Return submits it. Type the text without the line " +
                    "break, and send the Return in a later reply, once the screenshot shows the text in the field."
            is InThen -> """Entry $entry of "then": ${cause.message}"""
            is BadCoordinate -> {
                val c = ActionLimits.coordinate
                val example = if (action == "drag") """{"action": "drag", "x1": 500, "y1": 800, "x2": 500, "y2": 300}"""
                else """{"action": "$action", "x": 336, "y": 599}"""
                "Field \"$field\" must be one integer from ${c.first} to ${c.last}, got $got. " +
                    "Coordinates are on the ${c.first} to ${c.last} scale of the screenshot, never pixels, " +
                    "and each one is its own field, like $example."
            }
        }
    }
}

/** How the model points at the element of a `tap` or `longpress`. */
enum class Pointing {
    /** `x`, `y` from 0 to 1000 on the screenshot. */
    COORDINATES,

    /** `target`: a sentence that a `Locator` turns into a point. */
    TARGET,
}

/** Turns model text into an [AgentDecision]. */
object ActionParser {
    /**
     * The actions that `then` takes: each one's outcome can be foreseen from the screenshot, and none ends the run,
     * waits for the user, or leaves the app. `home` and `back` leave the screen, so neither goes in.
     */
    internal val thenKinds: List<AgentAction.Kind> = listOf(
        AgentAction.Kind.TAP, AgentAction.Kind.LONGPRESS, AgentAction.Kind.DRAG, AgentAction.Kind.SWIPE,
        AgentAction.Kind.TYPE, AgentAction.Kind.WAIT, AgentAction.Kind.FIND,
    )

    /**
     * Parses the first action of a reply in coordinate pointing, after the checks of the whole reply ([reply]).
     * The text may be a bare object, a ```json fence, or prose around the object.
     * Unknown extra fields are ignored. A `null` optional field (`ms`, `reason`, `plan`, `note`, `then`) counts as
     * absent.
     */
    fun parse(text: String): AgentDecision = reply(text, Pointing.COORDINATES).first.decision

    /**
     * A reply: its first action and the entries of its `then`, each checked with the rules of [pointing] before any
     * of them goes anywhere. One bad entry makes the whole reply an error that names the entry. An entry's `plan`
     * and `note` are ignored: the reply's own come from its first action.
     */
    fun reply(text: String, pointing: Pointing): Reply {
        val obj = firstJsonObject(text, strict = true)
        val first = action(obj, pointing)
        val then = obj["then"]
        if (then == null || then is JsonNull) return Reply(first, emptyList())
        when (first.decision.action) {
            is AgentAction.Done, is AgentAction.AskUser, is AgentAction.GiveUp ->
                throw ActionParseError.ThenAfterEnd(first.decision.action.name)
            else -> Unit
        }
        val count = ActionLimits.thenCount
        val expected = "an array of ${count.first} to ${count.last} action objects"
        if (then !is JsonArray) throw ActionParseError.WrongType("then", expected, then.kind)
        then.firstOrNull { it !is JsonObject }?.let {
            throw ActionParseError.WrongType("then", expected, "an array that holds ${it.kind}")
        }
        if (then.size !in count) {
            throw ActionParseError.OutOfRange("then", "${count.first} to ${count.last} actions", "${then.size} actions")
        }
        val planned = then.mapIndexed { index, entry ->
            try {
                thenEntry(entry as JsonObject, pointing)
            } catch (error: ActionParseError) {
                throw ActionParseError.InThen(index + 1, error)
            }
        }
        return Reply(first, planned)
    }

    /** One entry of `then`. */
    private fun thenEntry(obj: JsonObject, pointing: Pointing): Planned {
        obj["then"]?.let { if (it !is JsonNull) throw ActionParseError.NestedThen }
        val name = obj["action"].stringOrNull
        if (name != null) {
            val kind = AgentAction.Kind.ofWire(name)
            if (kind != null && kind !in thenKinds) throw ActionParseError.NotAllowedInThen(name)
        }
        val entry = action(JsonObject(obj - setOf("plan", "note")), pointing)
        val action = entry.decision.action
        if (action is AgentAction.Type && entry.target == null && action.text.any(Graphemes::isNewline)) {
            throw ActionParseError.ReturnInThen
        }
        return entry
    }

    /**
     * One action object with the rules of [pointing]. In target pointing a `tap`, a `longpress` and a `type` with
     * `target` get placeholder coordinates: every other field is checked before a locator spends a request on it.
     */
    private fun action(obj: JsonObject, pointing: Pointing): Planned {
        val target = if (pointing == Pointing.TARGET) target(obj) else null
        if (target == null) return Planned(decision(obj))
        val placed = JsonObject(obj + mapOf("x" to JsonPrimitive(0), "y" to JsonPrimitive(0)))
        return Planned(decision(placed), target)
    }

    // Object extraction

    /**
     * Scans for `{`, follows nesting outside JSON strings, and decodes each balanced span until one is a valid JSON
     * object. A balanced span that is not JSON (e.g. `{this}` in prose) is skipped as a whole.
     *
     * The lenient scan also skips a `{` that is never closed and goes on inside it. The strict scan, for the reply
     * of `ChatDecider`, throws [ActionParseError.InvalidJson] there instead: in a reply that was cut off after a
     * complete entry of `then`, that entry would otherwise run as the whole reply.
     */
    internal fun firstJsonObject(text: String, strict: Boolean = false): JsonObject {
        if ('{' !in text) throw ActionParseError.NoJsonObject
        var start = 0
        while (true) {
            val begin = text.indexOf('{', start)
            if (begin < 0) break
            var depth = 0
            var inString = false
            var escaped = false
            var end = -1
            for (i in begin until text.length) {
                val c = text[i]
                if (inString) {
                    when {
                        escaped -> escaped = false
                        c == '\\' -> escaped = true
                        c == '"' -> inString = false
                    }
                } else if (c == '"') {
                    inString = true
                } else if (c == '{') {
                    depth++
                } else if (c == '}') {
                    depth--
                    if (depth == 0) {
                        end = i
                        break
                    }
                }
            }
            if (end < 0) {
                if (strict) throw ActionParseError.InvalidJson
                start = begin + 1
                continue
            }
            val parsed = try {
                Json.parseToJsonElement(text.substring(begin, end + 1))
            } catch (_: IllegalArgumentException) {
                null
            }
            if (parsed is JsonObject && parsed.isStrictJson) return parsed
            start = end + 1
        }
        throw ActionParseError.InvalidJson
    }

    /**
     * The `target` of a `tap`, a `longpress` or a `type`, for a control method where a `Locator` finds the tap
     * point; null for every other action and for a `type` without one. It rejects `x` and `y`: a model that sends
     * coordinates must not get past the locator.
     */
    internal fun target(obj: JsonObject): String? {
        val name = obj["action"].stringOrNull ?: return null
        when (name) {
            "tap", "longpress" -> Unit
            "type" -> {
                val target = obj["target"]
                if (target == null || target is JsonNull) return null
                val text = obj["text"].stringOrNull
                if (text != null && text.isNotEmpty() && Graphemes.isNewline(text[0])) {
                    throw ActionParseError.LineBreakBeforeTargetText
                }
            }
            else -> return null
        }
        if ("x" in obj || "y" in obj) throw ActionParseError.CoordinatesInsteadOfTarget(name)
        return Fields(obj, name).nonEmpty("target")
    }

    // Field validation

    internal fun decision(obj: JsonObject): AgentDecision {
        val actionValue = obj["action"]
        if (actionValue == null || actionValue is JsonNull) throw ActionParseError.MissingField("action", null)
        val name = actionValue.stringOrNull ?: throw ActionParseError.WrongType("action", "a string", actionValue.kind)
        val kind = AgentAction.Kind.ofWire(name) ?: throw ActionParseError.UnknownAction(name)
        val f = Fields(obj, name)
        val action = when (kind) {
            AgentAction.Kind.TAP -> AgentAction.Tap(f.coordinate("x"), f.coordinate("y"))
            AgentAction.Kind.LONGPRESS -> AgentAction.Longpress(
                f.coordinate("x"), f.coordinate("y"),
                f.optionalInt("ms", ActionLimits.longpressMs) ?: ActionLimits.longpressDefaultMs,
            )
            AgentAction.Kind.DRAG -> AgentAction.Drag(
                f.coordinate("x1"), f.coordinate("y1"), f.coordinate("x2"), f.coordinate("y2"),
                f.optionalInt("ms", ActionLimits.dragMs) ?: ActionLimits.dragDefaultMs,
            )
            AgentAction.Kind.SWIPE -> AgentAction.Swipe(f.direction(SwipeDirection.entries))
            AgentAction.Kind.FIND -> {
                val words = f.singleLine("text")
                val length = ActionLimits.findTextLength
                val count = Graphemes.count(words)
                if (count !in length) {
                    throw ActionParseError.OutOfRange(
                        "text", "${length.first} to ${length.last} characters", "$count characters",
                    )
                }
                val direction = obj["direction"]
                AgentAction.Find(
                    words,
                    if (direction == null || direction is JsonNull) SwipeDirection.UP
                    else f.direction(listOf(SwipeDirection.UP, SwipeDirection.DOWN)),
                )
            }
            AgentAction.Kind.TYPE -> AgentAction.Type(f.text("text"))
            AgentAction.Kind.KEY -> AgentAction.Key(f.combo())
            AgentAction.Kind.HOME -> AgentAction.Home
            AgentAction.Kind.BACK -> AgentAction.Back
            AgentAction.Kind.OPEN_APP -> AgentAction.OpenApp(f.singleLine("name"))
            AgentAction.Kind.WAIT -> AgentAction.Wait(f.int("ms", ActionLimits.waitMs))
            AgentAction.Kind.DONE -> AgentAction.Done(f.nonEmpty("summary"))
            AgentAction.Kind.ASK_USER -> AgentAction.AskUser(f.nonEmpty("question"))
            // `reason` is the action's own field here, not the optional one.
            AgentAction.Kind.GIVE_UP -> return AgentDecision(
                AgentAction.GiveUp(f.nonEmpty("reason")), plan = f.optionalLines("plan"),
                note = f.optionalString("note"),
            )
        }
        return AgentDecision(
            action, reason = f.optionalString("reason"), plan = f.optionalLines("plan"),
            note = f.optionalString("note"),
        )
    }

    /** A reply that passed every check: its first action and the entries of its `then`, in order. */
    data class Reply(val first: Planned, val then: List<Planned>)

    /**
     * One checked action of a reply. With [target], a `Locator` still has to find the point: the action's `x` and
     * `y` are placeholders until then.
     */
    data class Planned(val decision: AgentDecision, val target: String? = null) {
        /** The action as compact contract JSON, with `target` instead of the placeholders, as the model wrote it. */
        val jsonText: String
            get() = if (target == null) decision.jsonText
            else decision.copy(grounding = Grounding(target, 0.0, null)).jsonText
    }

    /** The checks of one object's fields; an error names [action]. `PlanReply` checks the plan's fields with them. */
    internal class Fields(private val obj: JsonObject, private val action: String) {
        fun value(field: String): JsonElement = obj[field] ?: throw ActionParseError.MissingField(field, action)

        fun coordinate(field: String): Int {
            val v = value(field)
            val d = v.numberOrNull
            if (d == null || d != Math.rint(d) || d < ActionLimits.coordinate.first || d > ActionLimits.coordinate.last) {
                throw ActionParseError.BadCoordinate(field, action, if (d != null) format(d) else v.kind)
            }
            return d.toInt()
        }

        fun int(field: String, range: IntRange): Int {
            val v = value(field)
            val d = v.numberOrNull
            if (d == null || d != Math.rint(d)) throw ActionParseError.WrongType(field, "an integer", v.kind)
            if (d < range.first || d > range.last) {
                throw ActionParseError.OutOfRange(field, "an integer from ${range.first} to ${range.last}", format(d))
            }
            return d.toInt()
        }

        fun optionalInt(field: String, range: IntRange): Int? =
            if (obj[field].isAbsent) null else int(field, range)

        fun string(field: String): String {
            val v = value(field)
            return v.stringOrNull ?: throw ActionParseError.WrongType(field, "a string", v.kind)
        }

        /** `direction`, one of [allowed]. */
        fun direction(allowed: List<SwipeDirection>): SwipeDirection {
            val name = string("direction")
            val direction = SwipeDirection.ofWire(name)
            if (direction == null || direction !in allowed) {
                throw ActionParseError.OutOfRange(
                    "direction", "one of " + allowed.joinToString(", ") { "\"${it.wire}\"" }, quote(name),
                )
            }
            return direction
        }

        /** Text to type, kept as it is: whitespace counts, because a lone "\n" presses Return to submit a field. */
        fun text(field: String): String {
            val text = string(field)
            val length = ActionLimits.textLength
            val count = Graphemes.count(text)
            if (count !in length) {
                throw ActionParseError.OutOfRange(field, "${length.first} to ${length.last} characters", "$count characters")
            }
            return text
        }

        /** A string with surrounding whitespace removed that is not empty. */
        fun nonEmpty(field: String): String {
            val s = string(field).trim()
            if (s.isEmpty()) throw ActionParseError.OutOfRange(field, "a non-empty string", "an empty string")
            return s
        }

        /** A non-empty string without line breaks. An app name with a newline would press Return early. */
        fun singleLine(field: String): String {
            val s = nonEmpty(field)
            if (s.any(Graphemes::isNewline)) throw ActionParseError.OutOfRange(field, "a single line", "a line break")
            return s
        }

        /** A combo is one board word: printable ASCII without spaces, short enough for one line. */
        fun combo(): String {
            val s = nonEmpty("combo")
            if (!s.all { it.code in 0x21..0x7E } || s.length > ActionLimits.maxComboBytes) {
                throw ActionParseError.OutOfRange(
                    "combo", """one key combo without spaces, like "cmd+space" or "return"""", quote(s),
                )
            }
            return s
        }

        fun optionalString(field: String): String? = if (obj[field].isAbsent) null else string(field)

        /**
         * A string, or a list of strings as one line each. Models write a numbered list as a JSON list, however the
         * prompt asks: two of them answered the first step of a run so, and the step was lost.
         */
        fun optionalLines(field: String): String? {
            val items = obj[field] as? JsonArray ?: return optionalString(field)
            return items.joinToString("\n") { item ->
                item.stringOrNull ?: throw ActionParseError.WrongType(
                    field, "a string or a list of strings", "a list that holds ${item.kind}",
                )
            }
        }
    }

    /** A whole number without decimals; else the number as Kotlin prints it. */
    internal fun format(d: Double): String =
        if (d == Math.rint(d) && Math.abs(d) < 1e15) d.toLong().toString() else d.toString()

    /** Quotes [s] for a message, cut to 40 characters. */
    internal fun quote(s: String): String =
        if (Graphemes.count(s) > 40) "\"${Graphemes.prefix(s, 40)}...\"" else "\"$s\""
}

/** Absent or `null`: an optional field that counts as not given. */
private val JsonElement?.isAbsent: Boolean get() = this == null || this is JsonNull

/** The text of a JSON string; null for every other value. */
internal val JsonElement?.stringOrNull: String?
    get() = (this as? JsonPrimitive)?.takeIf { it.isString }?.content

/** The value of a JSON number; null for every other value. The parser checks integrality itself. */
internal val JsonElement?.numberOrNull: Double?
    get() {
        val p = this as? JsonPrimitive ?: return null
        if (p.isString || p is JsonNull || p.content == "true" || p.content == "false") return null
        return p.content.toDoubleOrNull()
    }

/** The value's kind as the error messages name it. */
internal val JsonElement.kind: String
    get() = when (this) {
        is JsonNull -> "null"
        is JsonObject -> "an object"
        is JsonArray -> "an array"
        is JsonPrimitive -> when {
            isString -> "the string ${ActionParser.quote(content)}"
            content == "true" || content == "false" -> "a boolean"
            else -> {
                val d = content.toDouble()
                if (d == Math.rint(d)) "an integer" else "the number ${ActionParser.format(d)}"
            }
        }
    }

private val jsonNumber = Regex("-?(0|[1-9][0-9]*)(\\.[0-9]+)?([eE][+-]?[0-9]+)?")

/**
 * False when a value without quotes is no JSON literal: the tree parser of kotlinx.serialization takes `tap` in
 * `{"action": tap}` as a bare word, where a JSON decoder refuses the whole object.
 */
private val JsonElement.isStrictJson: Boolean
    get() = when (this) {
        is JsonObject -> values.all { it.isStrictJson }
        is JsonArray -> all { it.isStrictJson }
        is JsonNull -> true
        is JsonPrimitive -> isString || content == "true" || content == "false" || jsonNumber.matches(content)
    }
