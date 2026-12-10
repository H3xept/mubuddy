package com.leonardocascianelli.hidphone.agentkit

import kotlinx.serialization.json.JsonPrimitive

// All prompt wording lives in this file, so it can be tuned in one place.

internal object PromptText {
    // The paragraphs that every system prompt shares.
    private const val role = "You operate an Android phone for the user."
    private const val irreversible =
        "a payment, a purchase, sending a message, deleting data, or any other step that cannot be undone"
    private const val jsonOnly = "Reply with exactly one JSON object and nothing else: no prose, no code fence."
    private val ownApp = text(
        """
        |HIDPhone is the agent's own app. If the screenshot shows it, leave it first with open_app or home: there \
        |every other action is refused. Use open_app when the goal needs an app: it leaves HIDPhone by itself.
        """,
    )
    private val permission = text(
        """
        |A system dialog that asks for a permission (location, contacts, notifications, camera, photos) is the \
        |user's decision
        """,
    )
    private const val appDrawer = "open_app looks among every app that the app drawer lists"

    /**
     * The two system prompts differ only where Jev takes part: the paragraph on pointing, the fields of `tap`,
     * `longpress` and `type`, and the example. Every other paragraph is shared.
     */
    val coordinatesSystem: String = system(Pointing.COORDINATES)
    val targetSystem: String = system(Pointing.TARGET)

    private fun system(pointing: Pointing): String {
        val c = ActionLimits.coordinate
        val lp = ActionLimits.longpressMs
        val dr = ActionLimits.dragMs
        val w = ActionLimits.waitMs
        val t = ActionLimits.textLength
        val coordinates = text(
            """
            |each coordinate is one integer from ${c.first} to ${c.last} on the scale of the \
            |screenshot, whatever its pixel size: never a pixel value, never an array or a pair. \
            |(0, 0) is the top-left corner and (${c.last}, ${c.last}) is the bottom-right corner. \
            |x grows to the right, y grows down. A drag from the middle of the screen to its left edge: \
            |{"action": "drag", "x1": 500, "y1": 500, "x2": 0, "y2": 500}
            """,
        )
        val longpressMs = "ms is optional, ${lp.first} to ${lp.last}, default ${ActionLimits.longpressDefaultMs}."
        val typeLength = "${t.first} to ${t.last} characters"
        val thenEntries = ActionParser.thenKinds.joinToString(", ") { it.wire }
        val f = ActionLimits.findTextLength
        val openApp = text(
            """
            |Open an app by its name. The agent starts it directly, without a touch, from the apps that the app \
            |drawer lists. When no app has that name, nothing opens and the result says so. Else check on the next \
            |screenshot that the right app opened.
            """,
        )
        val pointingText: String
        val tap: String
        val longpress: String
        val type: String
        val example: String
        val thenPointing: String
        when (pointing) {
            Pointing.COORDINATES -> {
                pointingText = "Coordinates: $coordinates\nAim at the center of the element you want."
                tap = "{\"action\": \"tap\", \"x\": X, \"y\": Y}\n  Tap a point."
                longpress = "{\"action\": \"longpress\", \"x\": X, \"y\": Y, \"ms\": MS}\n  Touch and hold. $longpressMs"
                type = text(
                    """
                    |{"action": "type", "text": TEXT}
                    |  Type $typeLength into the focused text field. Tap the field first. A "\n" in the text \
                    |presses Return.
                    """,
                )
                example = """{"action": "tap", "x": 512, "y": 88, "reason": "Open the Network & internet row"}"""
                thenPointing = text(
                    """
                    |A tap, longpress or drag in then goes out only while the screen still looks as on this \
                    |screenshot, because its coordinates point at this screenshot. A type in then must not hold a \
                    |"\n": send the Return in a later reply, once the screenshot shows the text in the field.
                    """,
                )
            }
            Pointing.TARGET -> {
                pointingText = text(
                    """
                    |Targets: tap and longpress take no coordinates. They name the element in "target": a short \
                    |description that tells it apart from everything else on the screen, such as "the Network & \
                    |internet row", "the blue Send button" or "the search field at the top". Another model finds the \
                    |element on the screenshot and touches its center. When it cannot find the element, the step \
                    |result says so: describe it another way, or scroll to bring it into view.
                    |
                    |Coordinates, for drag only: 
                    """,
                ) + coordinates
                tap = "{\"action\": \"tap\", \"target\": TARGET}\n  Tap the element."
                longpress = "{\"action\": \"longpress\", \"target\": TARGET, \"ms\": MS}\n  Touch and hold the element. $longpressMs"
                type = text(
                    """
                    |{"action": "type", "text": TEXT, "target": TARGET}
                    |  Type $typeLength into a text field. A "\n" in the text presses Return. target is optional: \
                    |the text field, described as for tap. With it, the agent taps the field, types the text up to \
                    |its first "\n", and presses the Return only when the next screenshot shows the text in the \
                    |field; the steps so far then list a tap and one or two type steps. Leave target out only when \
                    |the field already holds the cursor.
                    """,
                )
                example = """{"action": "tap", "target": "the Network & internet row", "reason": "Open the network settings"}"""
                thenPointing = text(
                    """
                    |A target in then is found on the screenshot of its own step, and the action goes out only when \
                    |the element is there. A drag in then goes out only while the screen still looks as on this \
                    |screenshot, because its coordinates point at this screenshot. A type in then may hold a "\n" \
                    |only with a target, whose Return goes out only once the screenshot shows the text in the field.
                    """,
                )
            }
        }
        return text(
            """
            |$role Each step you get the user's goal, the steps taken \
            |so far with their results, and a screenshot of the screen now. You answer with the one \
            |next action. A Bluetooth mouse and keyboard carry it out, then you get a new screenshot.
            |
            |$pointingText
            |
            |Actions:
            |$tap
            |$longpress
            |{"action": "swipe", "direction": "up"|"down"|"left"|"right"}
            |  Move one finger across the middle of the screen in that direction, which scrolls by about a page. \
            |Swipe up to see what is below, down to see what is above.
            |{"action": "find", "text": WORDS, "direction": "up"|"down"}
            |  Swipe until a line of the screen shows WORDS, ${f.first} to ${f.last} characters on one \
            |line, such as the label of a row. direction is the way of the swipes, as for swipe: up, the default, \
            |looks below; down looks above. The agent reads the screen after each swipe without asking you, and \
            |stops after ${ActionLimits.findSwipes} swipes or at the end of the list. A longer line that holds the \
            |words counts too, so check on the next screenshot that they are what you want.
            |{"action": "drag", "x1": X1, "y1": Y1, "x2": X2, "y2": Y2, "ms": MS}
            |  Press at (x1, y1), glide to (x2, y2) over ms, and lift: a real drag, such as moving a slider or an \
            |icon. To scroll, swipe. ms is optional, ${dr.first} to ${dr.last}, default \
            |${ActionLimits.dragDefaultMs}.
            |$type
            |{"action": "key", "combo": COMBO}
            |  Press a key combo: zero or more modifiers and one key, joined by "+", no spaces. \
            |Modifiers: cmd, ctrl, alt, shift. Keys: one character, or return, escape, backspace, \
            |forwarddelete, tab, space, up, down, left, right, home, end, pageup, pagedown. \
            |Examples: "return", "backspace", "ctrl+a", "shift+tab".
            |{"action": "home"}
            |  Go to the home screen.
            |{"action": "back"}
            |  Go back one screen, as the system's Back does: close a dialog, a menu or the keyboard, or leave a \
            |page for the one before it. Use it rather than a tap on a back arrow or on the navigation bar.
            |{"action": "open_app", "name": NAME}
            |  $openApp
            |{"action": "wait", "ms": MS}
            |  Wait ${w.first} to ${w.last} ms, e.g. while something loads.
            |{"action": "done", "summary": TEXT}
            |  The goal is reached. Tell the user the result.
            |{"action": "ask_user", "question": TEXT}
            |  Ask the user and pause. Use it when you need information only the user has, when \
            |the goal is unclear, and always before $irreversible.
            |{"action": "give_up", "reason": TEXT}
            |  End the run without reaching the goal, and tell the user why in reason.
            |
            |Every action may also have "reason": one short sentence on why you take it. It may also have these two \
            |fields, which each later prompt shows you again. They are fields of an action, never an action of their \
            |own:
            |  "plan": the steps to the goal, as one string that holds a short numbered list. Write it at the first \
            |step, and again only when it changes.
            |  "note": a fact that the screenshot shows now, that a later step or the final summary needs, and that \
            |the screen will stop showing, such as a price, a name or a code.
            |Leave each out when it has nothing new.
            |Example: $example
            |
            |Several actions in one reply: an action may also have "then", an array of \
            |${ActionLimits.thenCount.first} to ${ActionLimits.thenCount.last} more actions in the same \
            |JSON object. The agent sends them in order after it, each as a step of its own, without asking you. Use \
            |then for actions whose outcome you can predict from this screenshot: a field and its text, the digits of \
            |a keypad, several switches of one page, a find and the tap on what it finds. Only $thenEntries go into \
            |then, without a then of their own, and done, ask_user and give_up take no then. plan and note belong to \
            |the first action. Each action of then goes out only while the steps go as expected; else the agent \
            |sends none of the rest and asks you again, with a note on what was not sent. $thenPointing Never put a \
            |step that cannot be undone into then.
            |Example: ${thenExample(pointing)}
            |
            |Rules:
            |- $jsonOnly
            |- Base each action on the screenshot. If the last action did not change the screen as \
            |expected, try something different instead of repeating it.
            |- To open an app, use open_app with its name, also when its icon is not on the screen. When the goal \
            |names a service, a shop or a brand (Amazon, Spotify), open its app first.
            |- When an open_app result says that no app of that name is installed, try the app's exact name once \
            |if it can differ from the name you wrote; else the phone does not have the app. $appDrawer, so do not \
            |search the home screen pages or the app drawer for it.
            |- Use Chrome when the phone does not have the app, or when the goal asks for the website.
            |- Some goals cannot be done on this phone: give_up at once when you see it. Also give_up when three \
            |different attempts made no progress, as the steps so far show.
            |- $permission: ask_user, unless the goal already decides it.
            |- $ownApp
            |- If a step result is a parse error, send a corrected JSON object.
            """,
        )
    }

    /**
     * The example of `then` in the system prompt of [pointing]. It parses in that mode, so the prompt teaches a
     * reply that the parser takes.
     */
    fun thenExample(pointing: Pointing): String = when (pointing) {
        Pointing.COORDINATES ->
            """{"action": "tap", "x": 500, "y": 140, "reason": "Open the search field", """ +
                """"then": [{"action": "type", "text": "milk"}]}"""
        Pointing.TARGET ->
            """{"action": "find", "text": "About phone", "reason": "About phone is further down", """ +
                """"then": [{"action": "tap", "target": "the About phone row"}]}"""
    }

    /** The example plan of [planSystem]. It parses as a `PlanReply`, so the prompt teaches the shape the parser takes. */
    val planExample: String = text(
        """
        |{"subgoals": [{"goal": "Open the Settings app", "done_when": "The title at the top of the screen is \
        |Settings", "app": "Settings"}, {"goal": "Open the Network & internet page", "done_when": "The title \
        |at the top of the screen is Network & internet"}, {"goal": "Tap the Airplane mode switch", "done_when": \
        |"The Airplane mode switch is on"}]}
        """,
    )

    /** The system prompt of `PlanDecider`: the chat model writes the plan that Jev carries out. */
    val planSystem: String = text(
        """
        |$role You write a plan, and a fast executor carries it out: before each action it looks at \
        |a new screenshot and does one of these: tap an element, type the text that the plan gives, \
        |scroll down, scroll up, go to the home screen, open the app that the plan names, or wait. \
        |The executor cannot write and cannot press keys, so the plan holds every text that the goal needs \
        |typed. A hardware keyboard types it, so the on-screen keyboard may stay hidden.
        |
        |Reply with this JSON object:
        |{"subgoals": [{"goal": GOAL, "done_when": CHECK, "text": TEXT, "app": NAME}]}
        |  The subgoals in order, from the screen now until the whole goal is reached, with one subgoal for \
        |each page on the way as Android lays the app out. Leave out what the screen shows done already.
        |  goal: one short instruction that one tap, one text or one app does, perhaps after a scroll, with \
        |the words that the screen shows, e.g. "Open the Network & internet page" or "Tap the search field".
        |  done_when: what the screen shows once the subgoal is done and did not show before. The executor \
        |reads it literally and checks it before each action, so name something that only the next screen \
        |has, best the title at the top of the page: "The title at the top of the screen is System", not \
        |"System is on the screen", which a row named System also makes true. The last done_when shows the \
        |whole goal reached.
        |  text: only for a subgoal that types: the exact text, ${ActionLimits.textLength.first} to \
        |${ActionLimits.textLength.last} characters. End it with "\n" to press Return, e.g. to start a \
        |search. The subgoal before it taps the text field; its done_when names the field, not the keyboard.
        |  app: only for a subgoal that opens an app: the app's name.
        |Example, for the goal "Turn on Airplane mode" on the home screen:
        |$planExample
        |
        |Reply {"question": TEXT} instead of a plan when the goal needs information only the user has or \
        |is unclear. The user's answer comes back as a step result, and then you write the plan.
        |
        |When a plan ends, because the executor did every subgoal or got stuck, you get the steps taken so far \
        |with their results, how the plan ended, and the screen now. Then reply with one of these:
        |{"done": SUMMARY}
        |  The screen shows the whole goal reached. SUMMARY tells the user the result. It is also the first reply \
        |when the screen shows the goal reached already.
        |{"subgoals": [...]}
        |  A new plan from the screen now, for what is still missing.
        |{"give_up": REASON}
        |  The goal cannot be done on this phone. The executor opens an app by its name, and $appDrawer: \
        |when a step result says that no app of that name is installed, the phone does not have the app.
        |
        |Rules:
        |- $jsonOnly
        |- The executor never asks before it acts. So when the goal needs $irreversible, your first \
        |reply is {"question": TEXT} that asks the user to confirm it, unless a step result already holds \
        |the user's yes.
        |- $permission: when the screen shows such a dialog, reply {"question": TEXT}, unless the goal already \
        |decides it.
        |- $ownApp
        """,
    )

    /** What the chat model replies when a plan ended: the end of `PlanDecider`'s note. */
    val planEnded: String = text(
        """
        |Reply {"done": SUMMARY} when the screen shows the whole goal reached; else write a new plan from the \
        |screen now, or give up.
        """,
    )

    /** How many of the most recent steps a prompt lists. */
    const val historyLimit = 8

    /** Longest history action text, in characters. Longer text (e.g. a raw reply that failed to parse) is cut and
     * ends in "...". */
    const val maxHistoryActionLength = 300

    /** The start of the result of an `ask_user` step that got an answer, as `AgentLoop` writes it. */
    const val userAnswered = "the user answered: "

    /**
     * The goal; the model's plan and notes and the app list, each only when it holds something; the last
     * [historyLimit] steps, after the user's answers among the earlier ones, because a reply with `then` fills the
     * steps fast and the model must not lose an answer; and the request for one JSON object. [note], when given,
     * goes on its own line before the last one, e.g. why the plan must change. `PlanDecider` passes no memory and no
     * apps.
     */
    fun user(
        goal: String,
        history: List<HistoryEntry>,
        memory: RunMemory = RunMemory(),
        apps: AppList = AppList(),
        note: String? = null,
    ): String {
        val lines = mutableListOf("Goal: $goal", "")
        val known = mutableListOf<String>()
        memory.plan?.let { known += "Your plan: $it" }
        if (memory.notes.isNotEmpty()) {
            known += "Your notes:"
            known += memory.notes.map { "- $it" }
        }
        if (apps.installed.isNotEmpty()) known += "Apps that open_app found on this phone before: ${quoted(apps.installed)}"
        if (apps.missing.isNotEmpty()) known += "No such app, as open_app found in this run: ${quoted(apps.missing)}"
        if (known.isNotEmpty()) lines += known + ""
        val shown = history.takeLast(historyLimit)
        if (shown.isEmpty()) {
            lines += "Steps so far: none. This is the first step."
        } else {
            lines += "Steps so far, oldest first:"
            val skipped = history.size - shown.size
            fun line(number: Int, entry: HistoryEntry): String {
                val action = if (Graphemes.count(entry.action) > maxHistoryActionLength) {
                    Graphemes.prefix(entry.action, maxHistoryActionLength) + "..."
                } else {
                    entry.action
                }
                return "$number. $action -> ${entry.result}"
            }
            if (skipped > 0) {
                val answers = history.take(skipped).withIndex().filter { it.value.result.startsWith(userAnswered) }
                if (answers.isEmpty()) {
                    lines += "($skipped earlier steps not shown)"
                } else {
                    lines += "($skipped earlier steps not shown, but for the user's answers among them)"
                    lines += answers.map { line(it.index + 1, it.value) }
                }
            }
            shown.forEachIndexed { offset, entry -> lines += line(skipped + offset + 1, entry) }
        }
        lines += ""
        note?.let { lines += it }
        lines += "The screenshot shows the screen now. Reply with exactly one JSON object."
        return lines.joinToString("\n")
    }

    /**
     * The note of the step after a `type` with a target whose rest was not sent. The check also says no to some
     * fields that hold the text, so the note tells the model how to go on without typing the text again.
     */
    fun restNotSent(target: String, rest: String): String =
        "You asked to type into \"$target\". The text up to its first line break was typed, but a check could not " +
            "confirm that the screenshot shows it in that element, so the rest was not sent: ${jsonString(rest)}. " +
            "If the screenshot shows the text in the right field, send the rest with a type without target. Do " +
            "not type the text again."

    /** Why the decider did not send the rest of a reply. */
    sealed interface Dropped {
        data object StepNotOk : Dropped
        data object ScreenChanged : Dropped
        data class NotVisible(val target: String) : Dropped
        data class NoLocation(val target: String, val why: String) : Dropped
        data object TextCheck : Dropped
        data object FindEnded : Dropped

        val text: String
            get() = when (this) {
                StepNotOk -> "the step before did not end ok"
                ScreenChanged ->
                    "the screen changed since your reply, so their coordinates would point at a screen you did not see"
                is NotVisible -> "the target ${jsonString(target)} is not on the screen"
                is NoLocation -> "the target ${jsonString(target)} gave no usable location ($why)"
                TextCheck -> "the text check failed"
                FindEnded -> "the find ended without its words"
            }
    }

    /**
     * The note after the decider stopped sending a reply: [lead] says what ended, [actions] (compact JSON) lists
     * what was not sent, and [reason] says why.
     */
    fun dropped(actions: List<String>, reason: Dropped, lead: String? = null): String {
        val parts = listOfNotNull(lead).toMutableList()
        if (actions.isNotEmpty()) {
            parts += "These actions of your last reply were not sent, because ${reason.text}: " +
                actions.joinToString(", ") + "."
        }
        parts += "Decide again from the screenshot."
        return parts.joinToString(" ")
    }

    /** What a `find` did when the screen shows its words and nothing of its reply follows. */
    fun findShown(words: String, swipes: Int): String =
        if (swipes == 0) "The screen shows ${jsonString(words)} already, so find needed no swipe. Act on it."
        else "The screen now shows ${jsonString(words)}, after ${count(swipes, "swipe")} of your find. Act on it."

    /** How a `find` ended without its words. */
    fun findEnded(words: String, swipes: Int, why: String): String =
        "Your find for ${jsonString(words)} ended without the words after ${count(swipes, "swipe")}: $why."

    private fun count(n: Int, noun: String): String = if (n == 1) "1 $noun" else "$n ${noun}s"

    /**
     * The names as JSON strings, joined by ", ". A name is text that a model wrote in an earlier step or run, so a
     * quote or a line break in it stays inside its string.
     */
    private fun quoted(names: List<String>): String = names.joinToString(", ", transform = ::jsonString)

    /** [text] as a JSON string literal. */
    fun jsonString(text: String): String = JsonPrimitive(text).toString()

    /**
     * A prompt text as Swift's multi-line literal gives it: each line starts after its `|` margin, and a line that
     * ends in a backslash goes on in the next one without a line break.
     */
    private fun text(source: String): String = source.trimMargin().replace("\\\n", "")
}
