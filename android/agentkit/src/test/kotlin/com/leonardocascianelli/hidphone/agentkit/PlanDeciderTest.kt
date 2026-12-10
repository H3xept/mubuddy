package com.leonardocascianelli.hidphone.agentkit

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertIs
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class PlanDeciderTest {
    // 472 x 1024 px already fits Jev's 1024 px, so the bytes go out as they are.
    private val input = StepInput("Open Settings and show the About page", Screenshot(byteArrayOf(1), 472, 1024), emptyList())

    private val general = """{"goal": "Open the General page", "done_when": "The General page is on the screen"}"""
    private val about = """{"goal": "Open the About page", "done_when": "The About page is on the screen"}"""
    private val twoSubgoals = """{"subgoals": [$general, $about]}"""

    private class Setup(val decider: PlanDecider, val chat: FakeHttp, val jev: FakeHttp)

    /** A decider over two fake servers: [plans] are the chat model's replies, [answers] Jev's. */
    private fun decider(plans: List<String>, answers: List<String>): Setup {
        val chat = FakeHttp(plans.map { FakeHttp.Reply.Http(200, chatBody(it)) })
        val jev = FakeHttp(answers.ifEmpty { listOf("{}") }.map { FakeHttp.Reply.Http(200, it) })
        val decider = PlanDecider(
            ModelClient(ModelRole.CHAT.defaultEndpoint, transport = chat),
            JevClient(ModelRole.JEV.defaultEndpoint, transport = jev),
            AwtImageCodec,
        )
        return Setup(decider, chat, jev)
    }

    /** Jev's answers to one step. The box is (0.1, 0.2) to (0.3, 0.4), so its centre is (200, 300). */
    private fun jevBody(done: Double, operation: PlanOperation = PlanOperation.ScrollDown, visible: Double = 0.9): String =
        """
        {"answers": {
          "done": {"type": "noul", "noul": $done},
          "operation": {"type": "choice", "choice": ${JsonPrimitive(operation.option)}, "confidence": 0.8},
          "box": {"type": "box", "box": {"left": 0.1, "top": 0.2, "right": 0.3, "bottom": 0.4}, "confidence": 0.8},
          "visible": {"type": "noul", "noul": $visible}
        }}
        """

    private val scrollDown = AgentAction.Swipe(SwipeDirection.UP)

    private fun state(request: HttpRequest): Map<String, String> =
        request.jsonBody.getValue("state").jsonObject.mapValues { it.value.jsonPrimitive.content }

    /** The text of the user message of the newest plan request. */
    private fun newestPlanRequest(chat: FakeHttp): String {
        val messages = chat.requests.last().jsonBody["messages"] as JsonArray
        val content = (messages.last() as JsonObject)["content"] as JsonArray
        return ((content.first() as JsonObject)["text"] as JsonPrimitive).content
    }

    @Test
    fun writesThePlanOnceForSeveralSteps() = runTest {
        val s = decider(listOf(twoSubgoals), listOf(jevBody(0.1)))

        val first = s.decider.decide(input)
        val second = s.decider.decide(input)

        val action = StepDecision.Act(AgentDecision(scrollDown, reason = """subgoal 1 of 2, "Open the General page""""))
        assertEquals(action, first)
        assertEquals(action, second)
        assertEquals(1, s.chat.requests.size)
    }

    @Test
    fun aDoneSubgoalHandsOverToTheNextInTheSameStep() = runTest {
        val s = decider(listOf(twoSubgoals), listOf(jevBody(0.9), jevBody(0.2, PlanOperation.ScrollUp)))

        val decision = s.decider.decide(input)

        assertEquals(
            StepDecision.Act(AgentDecision(AgentAction.Swipe(SwipeDirection.DOWN), reason = """subgoal 2 of 2, "Open the About page"""")),
            decision,
        )
        val states = s.jev.requests.map(::state)
        assertEquals(listOf("Open the General page", "Open the About page"), states.map { it["task"] })
        assertEquals(listOf("The General page is on the screen", "The About page is on the screen"), states.map { it["check"] })
    }

    /** An app resumes on the page the user left, so `done_when` holds only before the open. */
    @Test
    fun anOpenedAppIsDoneOnceAnyPageOfItHasLoaded() = runTest {
        val clock = """{"goal": "Open the Clock app", "done_when": "The title is World Clock", "app": "Clock"}"""
        val s = decider(listOf("""{"subgoals": [$clock, $general]}"""), listOf(jevBody(0.1), jevBody(0.9), jevBody(0.2)))

        val opened = s.decider.decide(input)
        val next = s.decider.decide(input)

        assertEquals(
            StepDecision.Act(AgentDecision(AgentAction.OpenApp("Clock"), reason = """subgoal 1 of 2, "Open the Clock app"""")),
            opened,
        )
        assertEquals(StepDecision.Act(AgentDecision(scrollDown, reason = """subgoal 2 of 2, "Open the General page"""")), next)
        assertEquals(
            listOf("The title is World Clock", PlanDecider.APP_LOADED, "The General page is on the screen"),
            s.jev.requests.map { state(it)["check"] },
        )
    }

    @Test
    fun whenEverySubgoalIsDoneTheChatModelJudgesTheGoal() = runTest {
        val s = decider(listOf(twoSubgoals, """{"done": "The About page is open."}"""), listOf(jevBody(0.1), jevBody(0.9)))
        s.decider.decide(input)

        val decision = s.decider.decide(input)

        assertEquals(StepDecision.Act(AgentDecision(AgentAction.Done("The About page is open."))), decision)
        assertTrue(
            newestPlanRequest(s.chat).contains("""The plan ended at subgoal 2 of 2, "Open the About page": every subgoal is done."""),
        )
    }

    @Test
    fun aGoalThatTheFirstScreenShowsReachedNeedsNoPlan() = runTest {
        val s = decider(listOf("""{"done": "Dark Mode is on already."}"""), emptyList())
        assertEquals(StepDecision.Act(AgentDecision(AgentAction.Done("Dark Mode is on already."))), s.decider.decide(input))
        assertTrue(s.jev.requests.isEmpty())
    }

    @Test
    fun theChatModelGivesUpInsteadOfANewPlan() = runTest {
        val s = decider(
            listOf(twoSubgoals, """{"give_up": "This phone has no Camera app."}"""),
            listOf(jevBody(0.1), jevBody(0.1, PlanOperation.NoWay)),
        )
        s.decider.decide(input)
        assertEquals(StepDecision.Act(AgentDecision(AgentAction.GiveUp("This phone has no Camera app."))), s.decider.decide(input))
    }

    /** One step asks the chat model once: a plan that ends on the screen it was written from waits for the next step. */
    @Test
    fun aNewPlanThatEndsAtOnceIsASkip() = runTest {
        val s = decider(listOf(twoSubgoals), listOf(jevBody(0.9)))
        val decision = s.decider.decide(input)
        assertEquals(
            StepDecision.Skip(HistoryEntry("""subgoal 2 of 2, "Open the About page"""", "stalled: every subgoal is done")),
            decision,
        )
        assertEquals(1, s.chat.requests.size)
    }

    @Test
    fun aTapGoesToTheCentreOfTheBoxWithItsGrounding() = runTest {
        val s = decider(listOf(twoSubgoals), listOf(jevBody(0.1, PlanOperation.Tap)))
        assertEquals(
            StepDecision.Act(
                AgentDecision(
                    AgentAction.Tap(200, 300), reason = """subgoal 1 of 2, "Open the General page"""",
                    grounding = Grounding("Open the General page", 0.9, listOf(100, 200, 300, 400)),
                ),
            ),
            s.decider.decide(input),
        )
    }

    @Test
    fun anInvisibleTargetIsNoTapButANewPlan() = runTest {
        val s = decider(listOf(twoSubgoals), listOf(jevBody(0.1), jevBody(0.1, PlanOperation.Tap, 0.3)))
        s.decider.decide(input)

        val decision = s.decider.decide(input)

        assertEquals(
            StepDecision.Skip(
                HistoryEntry("""subgoal 1 of 2, "Open the General page"""", "stalled: the element to tap is not on the screen"),
            ),
            decision,
        )
        assertEquals(2, s.chat.requests.size)
        assertTrue(
            newestPlanRequest(s.chat).contains(
                """The plan ended at subgoal 1 of 2, "Open the General page": the element to tap is not on the screen.""",
            ),
        )
    }

    @Test
    fun aSubgoalStallsAfterItsLastAction() = runTest {
        val s = decider(listOf(twoSubgoals), listOf(jevBody(0.1)))
        repeat(PlanDecider.MAX_STEPS_PER_SUBGOAL) {
            assertEquals(
                StepDecision.Act(AgentDecision(scrollDown, reason = """subgoal 1 of 2, "Open the General page"""")),
                s.decider.decide(input),
            )
        }
        assertEquals(1, s.chat.requests.size)

        s.decider.decide(input)

        assertEquals(2, s.chat.requests.size)
    }

    @Test
    fun aPlanBeyondTheLastAllowedOneGivesUp() = runTest {
        val s = decider(listOf(twoSubgoals), listOf(jevBody(0.1, PlanOperation.NoWay)))
        val stalled = StepDecision.Skip(
            HistoryEntry("""subgoal 1 of 2, "Open the General page"""", "stalled: Jev sees no way to do it from this screen"),
        )

        repeat(PlanDecider.MAX_REPLANS + 1) { assertEquals(stalled, s.decider.decide(input)) }
        val last = s.decider.decide(input)

        assertEquals(
            StepDecision.Act(
                AgentDecision(
                    AgentAction.GiveUp(
                        """3 plans did not reach the goal; the last one ended at subgoal 1 of 2, "Open the General page": """ +
                            "Jev sees no way to do it from this screen",
                    ),
                ),
            ),
            last,
        )
        assertEquals(2 + PlanDecider.MAX_REPLANS, s.chat.requests.size)
    }

    /** Jev's choice, here `noWay`, does not count for a subgoal with an app. */
    @Test
    fun aSubgoalWithAnAppOpensItThenWaitsWhateverJevChose() = runTest {
        val plan = """{"subgoals": [{"goal": "Open the Clock app", "done_when": "The Clock app is open", "app": "Clock"}]}"""
        val s = decider(listOf(plan), listOf(jevBody(0.1, PlanOperation.NoWay)))
        val reason = """subgoal 1 of 1, "Open the Clock app""""

        val actions = List(PlanDecider.MAX_STEPS_PER_SUBGOAL) { s.decider.decide(input) }
        assertEquals(1, s.chat.requests.size)
        s.decider.decide(input)

        val wait = StepDecision.Act(AgentDecision(AgentAction.Wait(1000), reason = reason))
        assertEquals(listOf(StepDecision.Act(AgentDecision(AgentAction.OpenApp("Clock"), reason = reason)), wait, wait, wait), actions)
        assertEquals(2, s.chat.requests.size)
    }

    /** Waiting cannot open an app that the launcher does not have, so the chat model hears of it at once. */
    @Test
    fun aFailedOpenAppEndsThePlanWithItsResult() = runTest {
        val plan = """{"subgoals": [{"goal": "Open the Spotify app", "done_when": "Spotify is open", "app": "Spotify"}]}"""
        val s = decider(listOf(plan, """{"give_up": "This phone has no Spotify app."}"""), listOf(jevBody(0.1)))
        val opened = assertIs<StepDecision.Act>(s.decider.decide(input)).decision
        val failed = ActionResult.Failed("no app named \"Spotify\" is installed")
        val next = input.copy(history = listOf(HistoryEntry(opened, failed.text, failed)))

        val decision = s.decider.decide(next)

        assertEquals(StepDecision.Act(AgentDecision(AgentAction.GiveUp("This phone has no Spotify app."))), decision)
        assertEquals(1, s.jev.requests.size)
        assertTrue(
            newestPlanRequest(s.chat).contains(
                """The plan ended at subgoal 1 of 1, "Open the Spotify app": failed: no app named "Spotify" is installed.""",
            ),
        )
    }

    @Test
    fun typesThePlansTextOnce() = runTest {
        val plan = """
            {"subgoals": [{"goal": "Search for cats", "done_when": "Results for cats are on the screen", "text": "cats\n",
              "app": ""}]}
        """
        val s = decider(listOf(plan), listOf(jevBody(0.1, PlanOperation.Type("cats\n")), jevBody(0.1)))

        val decision = s.decider.decide(input)
        s.decider.decide(input)

        assertEquals(StepDecision.Act(AgentDecision(AgentAction.Type("cats\n"), reason = """subgoal 1 of 1, "Search for cats"""")), decision)
        val offersType = s.jev.requests.map { request ->
            val criteria = request.jsonBody.getValue("questions").jsonObject.getValue("operation").jsonObject.getValue("criteria").jsonObject
            PlanOperation.Type("").option in criteria
        }
        assertEquals(listOf(true, false), offersType)
    }

    @Test
    fun aReplyThatIsNoPlanIsASkip() = runTest {
        val reply = "First I will open Settings."
        val s = decider(listOf(reply), listOf(jevBody(0.1)))

        val entry = assertIs<StepDecision.Skip>(s.decider.decide(input)).entry

        assertEquals(reply, entry.action)
        assertTrue(entry.result.startsWith("plan error: no JSON object"), entry.result)
        assertTrue(s.jev.requests.isEmpty())
    }

    @Test
    fun aQuestionInsteadOfAPlanGoesToTheUser() = runTest {
        val s = decider(listOf("""{"question": "Which contact?"}""", twoSubgoals), listOf(jevBody(0.1)))

        assertEquals(StepDecision.Act(AgentDecision(AgentAction.AskUser("Which contact?"))), s.decider.decide(input))
        s.decider.decide(input)

        assertEquals(2, s.chat.requests.size)
    }

    @Test
    fun anEmptyPlanReplyIsASkip() = runTest {
        val s = decider(listOf(""), listOf(jevBody(0.1)))
        val entry = assertIs<StepDecision.Skip>(s.decider.decide(input)).entry
        assertTrue(entry.result.contains("the assistant message has no text"), entry.result)
        assertTrue(s.jev.requests.isEmpty())
    }

    @Test
    fun aJevAnswerWithAMissingFieldIsASkipAndThePlanStays() = runTest {
        val s = decider(listOf(twoSubgoals), listOf("""{"answers": {}}""", jevBody(0.1)))

        val first = s.decider.decide(input)
        val second = s.decider.decide(input)

        val entry = assertIs<StepDecision.Skip>(first).entry
        assertEquals("""subgoal 1 of 2, "Open the General page"""", entry.action)
        assertTrue(entry.result.contains("no answer to the done or operation question"), entry.result)
        assertEquals(StepDecision.Act(AgentDecision(scrollDown, reason = """subgoal 1 of 2, "Open the General page"""")), second)
        assertEquals(1, s.chat.requests.size)
    }

    @Test
    fun aJevServerErrorEndsTheStepWithAnError() = runTest {
        val chat = FakeHttp(200, chatBody(twoSubgoals))
        val jev = FakeHttp(401, "bad key")
        val decider = PlanDecider(
            ModelClient(ModelRole.CHAT.defaultEndpoint, transport = chat),
            JevClient(ModelRole.JEV.defaultEndpoint, transport = jev),
            AwtImageCodec,
        )
        val error = assertFailsWith<ModelClientError> { decider.decide(input) }
        assertEquals(ModelClientError.Http(401, "bad key"), error)
    }

    /** The prompt teaches the shape that the parser takes. */
    @Test
    fun thePlanPromptsExampleIsAPlan() {
        assertTrue(assertIs<PlanReply.Plan>(PlanReply.parse(PromptText.planExample)).subgoals.isNotEmpty())
    }

    /** A text of only Return submits the field that the subgoal before it tapped. */
    @Test
    fun aPlanKeepsATextOfOnlyAReturn() {
        val reply = """{"subgoals": [{"goal": "Submit the search", "done_when": "Results are shown", "text": "\n"}]}"""
        assertEquals(PlanReply.Plan(listOf(Subgoal("Submit the search", "Results are shown", "\n", null))), PlanReply.parse(reply))
    }
}
