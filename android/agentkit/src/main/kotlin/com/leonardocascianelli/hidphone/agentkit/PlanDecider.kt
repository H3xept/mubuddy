package com.leonardocascianelli.hidphone.agentkit

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * The [Decider] of `jevWithPlan`: the chat model writes a plan, and Jev carries it out.
 *
 * The chat model is slow (4 to 10 s a step) and Jev is fast (about 0.4 s) but writes no text. So the chat model
 * writes the plan from the first screenshot: the subgoals in order, each with a check that tells when it is done
 * (`done_when`), the text it types and the app it opens. Each step is then one Jev request on the screenshot: is the
 * subgoal done, which operation comes next, and, as [JevLocator] asks it, where the element to tap is. A done
 * subgoal hands over to the next one in the same step.
 *
 * A plan ends when its last subgoal is done, when Jev finds no way on, when the element to tap is not visible, when
 * the `open_app` of a subgoal failed (the launcher has no such app), or after [MAX_STEPS_PER_SUBGOAL] actions on one
 * subgoal. Then the chat model gets the screen now and the history, and replies that the goal is reached, or writes
 * a new plan, or gives up. It, not Jev, judges the goal: for "add a reminder called Buy bread" Jev saw the goal done
 * on a list that held "Buy milk", and not done after it was. A run has at most `1 + MAX_REPLANS` plans: the decider
 * gives up when the chat model writes one more.
 *
 * An answer of either model that holds nothing usable ([ModelClientError.MalformedResponse]) is a skip.
 * The decider holds a [JevLocator] rather than any [Locator], because it adds its own questions to the request that
 * locates the element. One instance serves one run, and the loop's coroutine owns it.
 */
class PlanDecider(val client: ModelClient, jev: JevClient, codec: ImageCodec) : Decider {
    private val locator = JevLocator(jev, codec)

    /** The subgoals of the current plan; empty before the first plan and after a reply that was no plan. */
    internal var plan: List<Subgoal> = emptyList()
        private set
    private var index = 0

    /** The actions taken on the current subgoal. */
    private var steps = 0

    /** The current subgoal typed its text: typing it again would double it. */
    private var typed = false

    /** The plans written in this run. */
    private var plans = 0

    override suspend fun decide(input: StepInput): StepDecision = try {
        step(input)
    } catch (error: ModelClientError.MalformedResponse) {
        // `writePlan` empties the plan before it asks the chat model: an empty plan means the chat model answered.
        if (plan.isEmpty()) {
            StepDecision.Skip(HistoryEntry("no reply", "no usable answer from the chat model: ${error.detail}"))
        } else {
            StepDecision.Skip(HistoryEntry(label, "no usable answer from Jev: ${error.detail}"))
        }
    }

    private suspend fun step(input: StepInput): StepDecision {
        var ended: String? = null
        if (plan.isNotEmpty()) {
            when (val outcome = follow(input)) {
                is Outcome.Decided -> return outcome.decision
                is Outcome.Ended -> ended = "$label: ${outcome.why}"
            }
        }
        writePlan(input, ended)?.let { return it }
        // A new plan that ends on the screen it was written from is a skip, so that one step asks the chat model
        // once. The loop stops a run whose steps keep skipping.
        return when (val outcome = follow(input)) {
            is Outcome.Decided -> outcome.decision
            is Outcome.Ended -> StepDecision.Skip(HistoryEntry(label, "stalled: ${outcome.why}"))
        }
    }

    private sealed interface Outcome {
        data class Decided(val decision: StepDecision) : Outcome

        /** The plan ended at the current subgoal, and why. */
        data class Ended(val why: String) : Outcome
    }

    /** The current subgoal for the history and the UI, e.g. `subgoal 2 of 4, "Open the General page"`. */
    private val label: String
        get() = "subgoal ${index + 1} of ${plan.size}, ${PromptText.jsonString(plan[index].goal)}"

    /**
     * Asks the chat model what comes next from the screen now. [ended] tells where and why the plan before ended; it
     * is null for the first plan. Returns null when the reply is a plan to follow. Else returns the step's decision:
     * the goal is reached, a question for the user (the next step plans again, with the answer in the history),
     * giving up, or a skip.
     */
    private suspend fun writePlan(input: StepInput, ended: String?): StepDecision? {
        plan = emptyList()
        index = 0
        steps = 0
        typed = false
        val note = ended?.let { "The plan ended at $it. ${PromptText.planEnded}" }
        val prompt = Prompt(PromptText.planSystem, PromptText.user(input.goal, input.history, note = note))
        val reply = client.complete(prompt, input.screen.jpeg)
        val action = try {
            when (val parsed = PlanReply.parse(reply)) {
                is PlanReply.Plan -> {
                    if (plans <= MAX_REPLANS) {
                        plans += 1
                        plan = parsed.subgoals
                        return null
                    }
                    val last = ended?.let { "; the last one ended at $it" }.orEmpty()
                    AgentAction.GiveUp("$plans plans did not reach the goal$last")
                }
                is PlanReply.Done -> AgentAction.Done(parsed.summary)
                is PlanReply.Question -> AgentAction.AskUser(parsed.question)
                is PlanReply.GiveUp -> AgentAction.GiveUp(parsed.reason)
            }
        } catch (error: PlanReply.Error) {
            return StepDecision.Skip(HistoryEntry(reply, "plan error: ${error.message}"))
        }
        return StepDecision.Act(AgentDecision(action))
    }

    /** One Jev request per subgoal on the screenshot, from the current subgoal on, until one is not done. */
    private suspend fun follow(input: StepInput): Outcome {
        // The phone refused this subgoal's `open_app` (the launcher has no such app): waiting cannot open it.
        val last = input.history.lastOrNull()
        if (plan[index].app != null && steps > 0 && last != null && last.outcome is ActionResult.Failed) {
            return Outcome.Ended(last.result)
        }
        while (true) {
            val subgoal = plan[index]
            val operations = PlanOperation.offered(subgoal, typed)
            // An app that was opened resumes on the page the user left, which `done_when` cannot know: Jev waited 3
            // times for the app's first page. Nor can Jev name the app in front from a page without its name. So
            // after the open, the subgoal is done once an app's page has loaded, whichever it is; the next subgoal
            // or the chat model finds out when it is the wrong one.
            val opened = subgoal.app != null && steps > 0
            val state = buildMap {
                put("check", if (opened) APP_LOADED else subgoal.doneWhen)
                subgoal.text?.let { put("text", it) }
            }
            val answers = locator.ask(subgoal.goal, input.screen, PlanOperation.questions(operations), state, op = "plan")
            val done = answers.noul("done")
            val choice = answers.choice("operation")
            val chosen = operations.firstOrNull { it.option == choice }
            if (done == null || chosen == null) {
                throw ModelClientError.MalformedResponse("no answer to the done or operation question")
            }

            if (done >= MIN_DONE) {
                if (index + 1 >= plan.size) return Outcome.Ended("every subgoal is done")
                index += 1
                steps = 0
                typed = false
                continue
            }
            if (steps >= MAX_STEPS_PER_SUBGOAL) return Outcome.Ended("$steps actions did not get it done")

            // A subgoal with an app is the decider's own, whatever Jev chose: it opens the app by name, which works
            // from any screen, then waits until the app is in front. Jev judges by what it sees: it answered "nothing
            // leads there" about half the time when the app's icon was not on the screen, and "go to the home screen"
            // to the blank screen of an app that was still starting, which closed the app.
            subgoal.app?.let { app ->
                steps += 1
                val action = if (steps == 1) AgentAction.OpenApp(app) else AgentAction.Wait(1000)
                return Outcome.Decided(StepDecision.Act(AgentDecision(action, reason = label)))
            }
            var grounding: Grounding? = null
            val action: AgentAction = when (chosen) {
                PlanOperation.Tap -> when (val location = locator.location(subgoal.goal, answers)) {
                    is Location.NotVisible -> return Outcome.Ended("the element to tap is not on the screen")
                    is Location.Found -> {
                        grounding = location.grounding
                        AgentAction.Tap(location.x, location.y)
                    }
                }
                is PlanOperation.Type -> {
                    typed = true
                    AgentAction.Type(chosen.text)
                }
                PlanOperation.ScrollDown -> AgentAction.Swipe(SwipeDirection.UP)
                PlanOperation.ScrollUp -> AgentAction.Swipe(SwipeDirection.DOWN)
                PlanOperation.Home -> AgentAction.Home
                PlanOperation.Wait -> AgentAction.Wait(1000)
                PlanOperation.NoWay -> return Outcome.Ended("Jev sees no way to do it from this screen")
            }
            steps += 1
            return Outcome.Decided(StepDecision.Act(AgentDecision(action, reason = label, grounding = grounding)))
        }
    }

    companion object {
        /** Jev's `done` score from which a subgoal counts as done. */
        const val MIN_DONE = 0.7
        const val MAX_STEPS_PER_SUBGOAL = 4

        /** New plans per run after the first one. */
        const val MAX_REPLANS = 2

        /** The `check` of a subgoal that opened its app. It does not exclude a search: Jev took Google's result page
         * in a browser for one. */
        const val APP_LOADED = "The screen shows a page of an app with its content: it is not blank, and it is not " +
            "the home screen with its app icons"
    }
}

/** One step of a plan, as the chat model wrote it. */
internal data class Subgoal(
    /** An instruction, e.g. `Open the General page`. Jev's `task`: the operation and the element to tap serve it. */
    val goal: String,
    /** What the screen shows once the subgoal is done, e.g. `The General page is on the screen`. */
    val doneWhen: String,
    /** The text the subgoal types, if it types. */
    val text: String? = null,
    /** The app the subgoal opens, if it opens one. */
    val app: String? = null,
)

/** What Jev can do next on a subgoal: the options of the `operation` Choice. */
internal sealed interface PlanOperation {
    data object Tap : PlanOperation
    data class Type(val text: String) : PlanOperation
    data object ScrollDown : PlanOperation
    data object ScrollUp : PlanOperation
    data object Home : PlanOperation
    data object Wait : PlanOperation
    data object NoWay : PlanOperation

    val option: String
        get() = when (this) {
            Tap -> "tap the element that does `task`"
            is Type -> "type `text` into the text field"
            ScrollDown -> "scroll down to show more of the page"
            ScrollUp -> "scroll up to the top of the page"
            Home -> "go to the home screen"
            Wait -> "wait while the screen loads"
            NoWay -> "nothing on this screen leads to `task`"
        }

    companion object {
        /**
         * The options for [subgoal], in the order Jev gets them. Jev leans toward the first option of a Choice
         * (`docs/research/jev-system-one.md`), so `tap` comes first: it is the most common operation, and a wrong tap
         * costs least, because the `visible` gate of [JevLocator] refuses an element that is not there. The plan's own
         * text follows, then the moves that change no state, and last [NoWay], which costs a new plan.
         */
        fun offered(subgoal: Subgoal, typed: Boolean): List<PlanOperation> = buildList {
            add(Tap)
            if (subgoal.text != null && !typed) add(Type(subgoal.text))
            addAll(listOf(ScrollDown, ScrollUp, Home, Wait, NoWay))
        }

        /** The `done` and `operation` questions. The state holds `task` (the subgoal), `check` (its `done_when`), and
         * `text` when the subgoal has one. */
        fun questions(options: List<PlanOperation>): Map<String, JevQuestion> = mapOf(
            "done" to JevQuestion.Noul("Is `check` true of the phone screenshot `screen`?"),
            "operation" to JevQuestion.Choice(
                "Which operation on the phone screenshot `screen` brings the user closer to `task`?",
                options.map { it.option },
            ),
        )
    }
}

/** The chat model's reply to a plan request. */
internal sealed interface PlanReply {
    data class Plan(val subgoals: List<Subgoal>) : PlanReply

    /** The screen shows the goal reached; the summary for the user. */
    data class Done(val summary: String) : PlanReply
    data class Question(val question: String) : PlanReply
    data class GiveUp(val reason: String) : PlanReply

    /** Why a reply is no plan; [message] goes into the history, which the next plan request shows. */
    class Error(message: String) : Exception(message) {
        override val message: String get() = super.message.orEmpty()
    }

    companion object {
        /**
         * Takes the first JSON object of [reply] as [ActionParser] does, so a code fence or prose around it works, and
         * checks each field with [ActionParser]'s rules: `text` as the text of `type`, `app` as the name of `open_app`.
         */
        fun parse(reply: String): PlanReply {
            val obj = try {
                ActionParser.firstJsonObject(reply)
            } catch (_: ActionParseError) {
                throw Error(
                    """no JSON object; reply {"subgoals": [...]}, {"done": "..."}, {"question": "..."} or """ +
                        """{"give_up": "..."}""",
                )
            }
            field("done", obj)?.let { return Done(it) }
            field("question", obj)?.let { return Question(it) }
            field("give_up", obj)?.let { return GiveUp(it) }
            val items = obj["subgoals"] as? JsonArray
            if (items == null || items.isEmpty()) throw Error("""no "subgoals" list""")
            val subgoals = items.mapIndexed { offset, item ->
                val number = offset + 1
                val context = "subgoal $number: "
                val fields = item as? JsonObject
                val goal = fields?.let { field("goal", it, context) }
                val doneWhen = fields?.let { field("done_when", it, context) }
                if (fields == null || goal == null || doneWhen == null) {
                    throw Error("""subgoal $number needs "goal" and "done_when"""")
                }
                Subgoal(
                    goal, doneWhen,
                    field("text", fields, context) { text(it) },
                    field("app", fields, context) { singleLine(it) },
                )
            }
            return Plan(subgoals)
        }

        /**
         * The field [key] of [obj] as [check] returns it; by default a non-empty string without surrounding
         * whitespace. Null when the field is absent, null or empty: models fill every field of the example. A field
         * that fails its check is an error whose message starts with [context].
         */
        private fun field(
            key: String,
            obj: JsonObject,
            context: String = "",
            check: ActionParser.Fields.(String) -> String = { nonEmpty(it) },
        ): String? {
            val value: JsonElement? = obj[key]
            if (value == null || value is JsonNull || (value is JsonPrimitive && value.isString && value.content.isEmpty())) {
                return null
            }
            return try {
                ActionParser.Fields(obj, "plan").check(key)
            } catch (error: ActionParseError) {
                throw Error(context + error.message)
            }
        }
    }
}
