package com.leonardocascianelli.hidphone.agentkit

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class RunStatusTest {
    private fun record(action: AgentAction, result: ActionResult, index: Int = 3) = StepRecord(
        index, testScreen, StepDecision.Act(AgentDecision(action)), result.text, decideSeconds = 1.0, actSeconds = 1.0,
    )

    @Test
    fun aStepThatWorkedKeepsThinkingOnTheNextStep() {
        val status = RunStatus.after(record(AgentAction.Home, ActionResult.Ok))
        assertEquals(RunStatus.Kind.THINKING, status.kind)
        assertEquals(4, status.step)
        assertEquals("Go home", status.detail)
        assertEquals("Go back", RunStatus.after(record(AgentAction.Back, ActionResult.Ok)).detail)
    }

    @Test
    fun anActionThatChangedNothingIsTrouble() {
        val status = RunStatus.after(record(AgentAction.Tap(100, 200), ActionResult.Unchanged))
        assertEquals(RunStatus.Kind.TROUBLE, status.kind)
        assertEquals("No change", status.title)
        assertEquals("Tap at 100, 200: the screen did not change", status.detail)
    }

    @Test
    fun aFailedActionIsTroubleWithItsReason() {
        val status = RunStatus.after(record(AgentAction.Key("ctrl+v"), ActionResult.Failed("ERR busy")))
        assertEquals(RunStatus.Kind.TROUBLE, status.kind)
        assertEquals("Action failed", status.title)
        assertTrue(status.detail.endsWith("failed: ERR busy"))
    }

    /** A wait on a still screen is normal: the loop does not count it toward a stuck end either. */
    @Test
    fun aWaitOnAStillScreenIsNoTrouble() {
        assertEquals(RunStatus.Kind.THINKING, RunStatus.after(record(AgentAction.Wait(1000), ActionResult.Unchanged)).kind)
    }

    @Test
    fun aStepWithoutActionIsTroubleWithItsCause() {
        val skip = StepRecord(
            2, testScreen, StepDecision.Skip(HistoryEntry("nonsense", "parse error: No JSON object found.")),
            "parse error: No JSON object found.", decideSeconds = 1.0, actSeconds = 0.0,
        )
        val status = RunStatus.after(skip)
        assertEquals(RunStatus.Kind.TROUBLE, status.kind)
        assertEquals("Parse error: No JSON object found.", status.detail)
    }

    @Test
    fun aStuckEndIsAFailureThatNeedsTheUser() {
        val status = RunStatus.ended(RunEnd.Stopped(StopReason.Stuck("the same action changed nothing 3 times")), 7)
        assertEquals(RunStatus.Kind.FAILED, status.kind)
        assertEquals("Stuck", status.title)
        assertEquals("The same action changed nothing 3 times", status.detail)
        assertEquals(7, status.step)
        assertTrue(status.needsUser)
    }

    @Test
    fun aRunTheUserStoppedNeedsNoAlert() {
        val status = RunStatus.ended(RunEnd.Stopped(StopReason.Cancelled), 2)
        assertEquals(RunStatus.Kind.STOPPED, status.kind)
        assertFalse(status.needsUser)
    }

    @Test
    fun aQuestionAndADoneNeedTheUser() {
        assertTrue(RunStatus.asking("Which account?", 3).needsUser)
        assertTrue(RunStatus.ended(RunEnd.Done("Wi-Fi is on"), 4).needsUser)
        assertFalse(RunStatus.after(record(AgentAction.Home, ActionResult.Unchanged)).needsUser)
    }

    /** A notification has about 2 lines: a long summary is cut to one line. */
    @Test
    fun aLongDetailIsCutToOneShortLine() {
        val summary = "First line\n" + "word ".repeat(200)
        val detail = RunStatus.ended(RunEnd.Done(summary), 1).detail
        assertEquals(RunStatus.DETAIL_LIMIT, detail.length)
        assertTrue(detail.startsWith("First line word"))
        assertTrue(detail.endsWith("…"))
    }

    /** The run log and the user read these: each reason keeps its sentence and its stable code. */
    @Test
    fun eachStopReasonHasItsTextAndCode() {
        val cases = listOf(
            StopReason.Cancelled to ("Stopped." to "cancelled"),
            StopReason.StepLimit(30) to ("Stopped after 30 steps without reaching the goal." to "step_limit"),
            StopReason.Stuck("why") to ("Stuck: why" to "stuck"),
            StopReason.Unanswered("Which?") to ("No answer to the question: Which?" to "unanswered"),
            StopReason.GaveUp("No app") to ("Gave up: No app" to "gave_up"),
            StopReason.Phone("no frames") to ("The phone cannot go on: no frames" to "phone"),
            StopReason.Model("401") to ("The model cannot go on: 401" to "model"),
        )
        for ((reason, expected) in cases) assertEquals(expected, reason.text to reason.code)
        assertEquals("Out of steps", RunStatus.ended(RunEnd.Stopped(StopReason.StepLimit(30)), 30).title)
    }

    @Test
    fun theRunInfoHoldsTheModelsAndTheChatOptionsButNoKey() {
        val jev = Endpoint("https://api.typesafe.ai/v1", "jev-test", apiKey = "ts-secret")
        val chat = Endpoint(
            "https://openrouter.ai/api/v1", "z-ai/glm-5.4", apiKey = "sk-secret",
            reasoningEffort = ReasoningEffort.LOW, maxTokens = 900, jsonMode = true,
        )
        val models = ModelSettings().with(ModelRole.CHAT, chat).with(ModelRole.JEV, jev)
        assertEquals(
            mapOf(
                "method" to "modelWithJev", "chat" to "z-ai/glm-5.4", "jev" to "jev-test", "chat_effort" to "low",
                "chat_max_tokens" to "900", "chat_json" to "true",
            ),
            ControlMethod.MODEL_WITH_JEV.runInfo(models),
        )
        val local = ModelSettings().with(ModelRole.CHAT, Endpoint("http://localhost:1234/v1", "local-vl"))
            .with(ModelRole.JEV, jev)
        assertEquals(
            mapOf(
                "method" to "model", "chat" to "local-vl", "chat_effort" to "default", "chat_max_tokens" to "default",
                "chat_json" to "false",
            ),
            ControlMethod.MODEL.runInfo(local),
        )
    }
}
