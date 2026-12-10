package com.leonardocascianelli.hidphone.agentkit

import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.JsonPrimitive

/**
 * A [Decider] over a chat model that chooses each action from the screenshot.
 *
 * Without a locator the model points by coordinates: `tap` and `longpress` carry `x`, `y`.
 * With a locator the model points by target: `tap` and `longpress` carry `"target": "<the element>"` and no `x`, `y`,
 * so a model that sends coordinates cannot get past the locator. The decider checks the whole reply with the parser
 * of its mode, then locates the target and puts its point into the action. `drag` keeps its coordinates in both
 * modes: it scrolls, and a scroll needs no precision.
 *
 * With a locator, `type` may carry a `target` too. The decider then splits the reply into up to three steps, each a
 * step of the loop, so Stop, the run record and the stuck rule see each one: the tap on the element; the text up to
 * its first line break, without asking the chat model; and the rest, which starts with the Return, only once the
 * locator sees the typed text in the element. A tap that lands on another element (a row instead of the field)
 * thus never submits anything. Jev cannot tell whether the cursor is in an element, so the typed text is the proof.
 *
 * A reply may carry up to three further actions in `then`. Each one is a step of its own, sent without a chat
 * request only while the steps go as the model foresaw them ([resume]); else the chat model decides again in the
 * same [decide] call and hears what was not sent. `find` swipes until [reader] sees its words.
 *
 * One instance serves one run, and the loop's coroutine owns it: [decide] is never called twice at once.
 * [codec] compares screenshots for the coordinates of an entry of `then` and the end of a list.
 */
class ChatDecider(
    val client: ModelClient,
    val locator: Locator?,
    val reader: ScreenReader,
    private val codec: ImageCodec,
) : Decider {
    private val prompts = PromptBuilder(if (locator == null) Pointing.COORDINATES else Pointing.TARGET)

    /** What the last reply left to send. Taken at the start of each [decide], so that no path of a step can leave
     * it for a later one. */
    private var work: Work? = null

    /** The rest of a reply. */
    private data class Work(
        /** The action in progress, which goes on before any entry of [queue]. */
        val compound: Compound? = null,
        /** The entries of `then` that are not sent yet, in order. */
        val queue: List<ActionParser.Planned>,
        /** The screenshot that the model saw when it wrote the reply: the only screen its coordinates point at. */
        val screen: ByteArray,
    ) {
        val isEmpty: Boolean get() = compound == null && queue.isEmpty()
    }

    private sealed interface Compound {
        /** The tap on [target] went out; [text] follows. */
        data class Text(val text: String, val target: String) : Compound

        /** [head] went into [target]; [rest], which starts with a line break, follows once the screen shows [head]. */
        data class Rest(val rest: String, val head: String, val target: String) : Compound

        /** A `find` that swiped [swipes] times; [before] is the screenshot from before the last swipe. */
        class Find(val words: String, val direction: SwipeDirection, val swipes: Int, val before: ByteArray) : Compound
    }

    /** What one part of a step decided: a decision, or a chat request with a note on what the decider did. */
    private sealed interface Next {
        data class Decision(val decision: StepDecision) : Next
        data class Ask(val note: String) : Next
    }

    /**
     * A reply that does not parse, a target that is not visible, and an answer of the chat model or the locator that
     * holds nothing usable ([ModelClientError.MalformedResponse]) are skips. Any other error of either throws.
     */
    override suspend fun decide(input: StepInput): StepDecision {
        val waiting = work ?: return ask(input, null)
        work = null
        return when (val next = resume(waiting, input)) {
            is Next.Decision -> next.decision
            is Next.Ask -> ask(input, next.note)
        }
    }

    // The rest of a reply

    /**
     * Steps 1 and 2 of a [decide] with work left: the compound in progress goes on or ends; else the next entry goes
     * out when the step before ended ok. Anything that does not go as planned drops the whole rest.
     */
    private suspend fun resume(work: Work, input: StepInput): Next {
        val outcome = input.history.lastOrNull()?.outcome
        return when (val compound = work.compound) {
            is Compound.Text -> {
                // On the phone a tap on a field that holds the cursor already changes nothing: unchanged counts.
                if (outcome != ActionResult.Ok && outcome != ActionResult.Unchanged) {
                    val unsent = compactJson(
                        mapOf(
                            "action" to JsonPrimitive("type"),
                            "target" to JsonPrimitive(compound.target),
                            "text" to JsonPrimitive(compound.text),
                        ),
                    )
                    return Next.Ask(
                        PromptText.dropped(listOf(unsent) + work.queue.map { it.jsonText }, PromptText.Dropped.StepNotOk),
                    )
                }
                val cut = compound.text.indexOfFirst(Graphemes::isNewline).takeIf { it >= 0 } ?: compound.text.length
                val head = compound.text.substring(0, cut)
                val rest = if (cut < compound.text.length) {
                    Compound.Rest(compound.text.substring(cut), head, compound.target)
                } else {
                    null
                }
                keep(work.copy(compound = rest))
                Next.Decision(act(AgentDecision(AgentAction.Type(head), reason = "Type into ${compound.target}")))
            }
            is Compound.Rest -> {
                var shown = false
                if ((outcome == ActionResult.Ok || outcome == ActionResult.Unchanged) && locator != null) {
                    shown = try {
                        locator.holds(compound.head, compound.target, input.screen)
                    } catch (_: ModelClientError.MalformedResponse) {
                        false
                    }
                }
                if (!shown) {
                    return Next.Ask(
                        PromptText.dropped(
                            work.queue.map { it.jsonText }, PromptText.Dropped.TextCheck,
                            PromptText.restNotSent(compound.target, compound.rest),
                        ),
                    )
                }
                keep(work.copy(compound = null))
                Next.Decision(
                    act(AgentDecision(AgentAction.Type(compound.rest), reason = "The text shows in ${compound.target}")),
                )
            }
            is Compound.Find -> {
                if (outcome != ActionResult.Ok) {
                    findEnded(
                        compound.words, compound.swipes,
                        "the swipe ended with \"${outcome?.text ?: "no result"}\"", work,
                    )
                } else {
                    look(compound.words, compound.direction, compound.swipes, compound.before, work, input)
                }
            }
            null -> {
                if (outcome != ActionResult.Ok) {
                    Next.Ask(PromptText.dropped(work.queue.map { it.jsonText }, PromptText.Dropped.StepNotOk))
                } else {
                    send(work, input)
                }
            }
        }
    }

    /**
     * Sends the next entry of `work.queue`; the step before ended ok. An entry with coordinates goes out only on the
     * screen that the model saw, and an entry with a target only when the locator finds it on this screenshot.
     */
    private suspend fun send(work: Work, input: StepInput): Next {
        val entry = work.queue.first()
        val left = work.copy(queue = work.queue.drop(1))
        val unsent = work.queue.map { it.jsonText }
        val target = entry.target
        if (target != null && locator != null) {
            val location = try {
                locator.locate(target, input.screen)
            } catch (error: ModelClientError.MalformedResponse) {
                return Next.Ask(PromptText.dropped(unsent, PromptText.Dropped.NoLocation(target, error.detail)))
            }
            if (location !is Location.Found) {
                return Next.Ask(PromptText.dropped(unsent, PromptText.Dropped.NotVisible(target)))
            }
            val (decision, placed) = place(entry.decision, location, target, left)
            keep(placed)
            return Next.Decision(act(decision))
        }
        when (val action = entry.decision.action) {
            is AgentAction.Tap, is AgentAction.Longpress, is AgentAction.Drag ->
                if (!sameScreen(work.screen, input.screen.jpeg)) {
                    return Next.Ask(PromptText.dropped(unsent, PromptText.Dropped.ScreenChanged))
                }
            is AgentAction.Find -> return look(action.text, action.direction, 0, input.screen.jpeg, left, input)
            else -> Unit
        }
        keep(left)
        return Next.Decision(act(entry.decision))
    }

    /**
     * One step of a `find`: reads the screen for [words]. Shown: the next entry goes on in the same step, because no
     * step ran since the last check. Not shown: one more swipe, unless the list ended, the swipes ran out, or the
     * screen cannot be read.
     */
    private suspend fun look(
        words: String,
        direction: SwipeDirection,
        swipes: Int,
        before: ByteArray,
        work: Work,
        input: StepInput,
    ): Next {
        val rest = work.copy(compound = null)
        val shown = try {
            reader.lines(input.screen).any { line(it.text, words) }
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            return findEnded(words, swipes, "the screen could not be read (${error.message ?: error})", rest)
        }
        if (shown) {
            if (rest.queue.isEmpty()) return Next.Ask(PromptText.findShown(words, swipes))
            return send(rest, input)
        }
        if (swipes > 0 && sameScreen(before, input.screen.jpeg)) {
            val why = "the screen stayed the same after the last swipe, so the list ends there"
            return findEnded(words, swipes, why, rest)
        }
        if (swipes >= ActionLimits.findSwipes) {
            return findEnded(words, swipes, "one find takes at most ${ActionLimits.findSwipes} swipes", rest)
        }
        keep(rest.copy(compound = Compound.Find(words, direction, swipes + 1, input.screen.jpeg)))
        val title = AgentDecision(AgentAction.Find(words, direction)).title
        return Next.Decision(act(AgentDecision(AgentAction.Swipe(direction), reason = title)))
    }

    /** The chat request after a `find` that ended without its words; nothing of `work.queue` goes out. */
    private fun findEnded(words: String, swipes: Int, why: String, work: Work): Next = Next.Ask(
        PromptText.dropped(
            work.queue.map { it.jsonText }, PromptText.Dropped.FindEnded, PromptText.findEnded(words, swipes, why),
        ),
    )

    /** Keeps [work] for the next [decide], when anything is left. */
    private fun keep(work: Work) {
        this.work = if (work.isEmpty) null else work
    }

    /**
     * The decision for a located `tap`, `longpress` or `type`, and the work after it. A `type` becomes the tap on its
     * field and starts the compound that types the text.
     */
    private fun place(decision: AgentDecision, location: Location.Found, target: String, work: Work): Pair<AgentDecision, Work> {
        var next = work
        val action = when (val action = decision.action) {
            is AgentAction.Type -> {
                next = work.copy(compound = Compound.Text(action.text, target))
                AgentAction.Tap(location.x, location.y)
            }
            is AgentAction.Longpress -> AgentAction.Longpress(location.x, location.y, action.ms)
            else -> AgentAction.Tap(location.x, location.y)
        }
        return decision.copy(action = action, grounding = location.grounding) to next
    }

    /** Whether two screenshots show the same screen. Equal bytes need no decoding. */
    private fun sameScreen(a: ByteArray, b: ByteArray): Boolean = a.contentEquals(b) || SameScreen.holds(a, b, codec)

    // A new reply

    /**
     * One chat request, the checks of the whole reply, and its first action: the locator for a target, the compound
     * of a `type` with target or a `find`. The entries of `then` wait for the next steps. The reply's `plan` and
     * `note` go with the first decision that this step returns.
     */
    private suspend fun ask(input: StepInput, note: String?): StepDecision {
        val reply = try {
            client.complete(prompts.build(input, note), input.screen.jpeg)
        } catch (error: ModelClientError.MalformedResponse) {
            return StepDecision.Skip(HistoryEntry("no reply", "no usable answer from the chat model: ${error.detail}"))
        }
        try {
            val parsed = ActionParser.reply(reply, prompts.pointing)
            var work = Work(queue = parsed.then, screen = input.screen.jpeg)
            var decision = parsed.first.decision
            val target = parsed.first.target
            val action = decision.action
            if (target != null && locator != null) {
                when (val location = locator.locate(target, input.screen)) {
                    is Location.NotVisible ->
                        return StepDecision.Skip(HistoryEntry(reply, "the target is not on the screen: $target"))
                    is Location.Found -> {
                        val (placed, next) = place(decision, location, target, work)
                        decision = placed
                        work = next
                    }
                }
            } else if (action is AgentAction.Find) {
                return when (val next = look(action.text, action.direction, 0, input.screen.jpeg, work, input)) {
                    is Next.Decision -> when (val found = next.decision) {
                        is StepDecision.Act ->
                            StepDecision.Act(found.decision.copy(plan = decision.plan, note = decision.note))
                        is StepDecision.Skip -> found
                    }
                    // A second chat request in one step would leave this reply out of the history: the note is a skip.
                    is Next.Ask -> StepDecision.Skip(HistoryEntry(reply, next.note))
                }
            }
            keep(work)
            return StepDecision.Act(decision)
        } catch (error: ActionParseError) {
            return StepDecision.Skip(HistoryEntry(reply, "parse error: ${error.message}"))
        } catch (error: ModelClientError.MalformedResponse) {
            return StepDecision.Skip(HistoryEntry(reply, "no usable answer from the locator: ${error.detail}"))
        }
    }

    private fun act(decision: AgentDecision): StepDecision = StepDecision.Act(decision)

    internal companion object {
        /**
         * Whether a line of the screen shows [words]: the same words in the same order, as whole words, without case,
         * diacritics, or punctuation between them. A longer line counts: the model judges the screen after it.
         */
        fun line(line: String, words: String): Boolean {
            val wanted = tokens(words)
            val seen = tokens(line)
            if (wanted.isEmpty()) {
                // Words without a letter or a digit, such as "→": compare the text with its whitespace runs as one space.
                fun spaced(text: String): String = fold(text).split(whitespace).filter { it.isNotEmpty() }.joinToString(" ")
                return spaced(line).contains(spaced(words))
            }
            if (seen.size < wanted.size) return false
            return (0..seen.size - wanted.size).any { start -> seen.subList(start, start + wanted.size) == wanted }
        }

        private fun tokens(text: String): List<String> = fold(text).split(separators).filter { it.isNotEmpty() }

        private val separators = Regex("[^\\p{L}\\p{N}]+")
        private val whitespace = Regex("\\s+")
    }
}
