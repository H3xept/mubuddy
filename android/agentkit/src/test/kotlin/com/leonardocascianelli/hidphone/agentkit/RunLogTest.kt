package com.leonardocascianelli.hidphone.agentkit

import java.io.File
import java.nio.file.Files
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.zip.ZipFile
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class RunLogTest {
    /** A run directory in a temporary root, deleted after each test. */
    private val root: File = Files.createTempDirectory("RunLogTest").toFile()
    private val directory = File(root, "20261209-101500-000")
    private val screen = Screenshot(byteArrayOf(0xFF.toByte(), 0xD8.toByte()), 590, 1280)

    @AfterTest
    fun remove() {
        root.deleteRecursively()
    }

    private fun act(action: AgentAction, grounding: Grounding? = null): StepDecision =
        StepDecision.Act(AgentDecision(action, reason = "because", grounding = grounding))

    private fun record(
        index: Int,
        decision: StepDecision,
        result: String,
        screen: Screenshot = this.screen,
        trace: List<TraceEvent> = emptyList(),
    ) = StepRecord(index, screen, decision, result, 1.0, 0.5, trace)

    @Test
    fun aRecordedRunReadsBackWithTheOutcomeOfEachStep() {
        val recorder = RunRecorder(directory, mapOf("goal" to "Turn on Wi-Fi", "method" to "modelWithJev"))
        val grounding = Grounding("the Wi-Fi row", 0.93, listOf(40, 280, 960, 320))
        recorder.record(record(1, act(AgentAction.Tap(500, 300), grounding), "ok"))
        recorder.record(record(2, act(AgentAction.Swipe(SwipeDirection.UP)), ActionResult.Unchanged.text))
        recorder.record(record(3, act(AgentAction.Wait(1000)), ActionResult.Unchanged.text))
        recorder.record(record(4, StepDecision.Skip(HistoryEntry("I think {tap", "parse error: x")), "parse error: x"))
        recorder.record(record(5, act(AgentAction.Tap(1, 2)), ActionResult.Failed("not ready").text))
        recorder.finish(RunEnd.Stopped(StopReason.Stuck("the same action changed nothing 3 times")))

        val log = RunLog(directory)
        assertEquals(mapOf("goal" to "Turn on Wi-Fi", "method" to "modelWithJev"), log.info)
        assertEquals(
            RunLog.End(false, "stuck", StopReason.Stuck("the same action changed nothing 3 times").text),
            log.end,
        )
        assertEquals(
            listOf(StepOutcome.OK, StepOutcome.UNCHANGED, StepOutcome.OK, StepOutcome.SKIPPED, StepOutcome.FAILED),
            log.steps.map { it.outcome },
        )
        assertEquals(listOf("001.jpg", "002.jpg", "003.jpg", "004.jpg", "005.jpg"), log.steps.map { it.screen })
        assertEquals(
            LocalDateTime.of(2026, 12, 9, 10, 15, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli(),
            log.started,
        )

        val tap = log.steps[0]
        assertEquals("Tap \"the Wi-Fi row\"", tap.title)
        assertEquals("the Wi-Fi row", tap.target)
        assertEquals(0.93, tap.confidence)
        assertEquals(listOf(40, 280, 960, 320), tap.box)
        assertNull(tap.touchStart)
        assertEquals(ScreenPoint(500, 300), tap.touchEnd)
        assertEquals("because", tap.reason)

        val drag = ActionPlanner.drag(SwipeDirection.UP) as AgentAction.Drag
        assertEquals(ScreenPoint(drag.x1, drag.y1), log.steps[1].touchStart)
        assertEquals(ScreenPoint(drag.x2, drag.y2), log.steps[1].touchEnd)

        val skip = log.steps[3]
        assertNull(skip.action)
        assertNull(skip.title)
        assertEquals("I think {tap", skip.actionText)
        assertEquals("parse error: x", skip.result)
    }

    @Test
    fun aRunThatNeverFinishedHasNoEndAndKeepsItsWholeSteps() {
        val recorder = RunRecorder(directory, mapOf("goal" to "Open Notes"))
        recorder.record(record(1, act(AgentAction.Home), "ok"))
        // The app ended in the middle of the second line.
        File(directory, "steps.jsonl").appendText("""{"step":2,"scr""")

        val log = RunLog(directory)
        assertNull(log.end)
        assertEquals(listOf(1), log.steps.map { it.index })
    }

    @Test
    fun theOutcomeOfAStepFollowsItsActionAndResult() {
        assertEquals(StepOutcome.DONE, StepOutcome.of("done", "Wi-Fi is on"))
        assertEquals(StepOutcome.FAILED, StepOutcome.of("give_up", "no Wi-Fi row"))
        assertEquals(StepOutcome.FAILED, StepOutcome.of("ask_user", AgentLoop.NO_ANSWER))
        assertEquals(StepOutcome.OK, StepOutcome.of("ask_user", "the user answered: yes"))
        assertEquals(StepOutcome.FAILED, StepOutcome.of("tap", ActionResult.Unknown("the run was stopped").text))
        assertEquals(StepOutcome.UNCHANGED, StepOutcome.of("type", ActionResult.Unchanged.text))
        assertEquals(StepOutcome.SKIPPED, StepOutcome.of(null, "the target is not on the screen: x"))
    }

    @Test
    fun aStepsTraceReadsBackAndAStepWithoutOneReadsAsBefore() {
        val recorder = RunRecorder(directory, mapOf("goal" to "Turn on Wi-Fi"))
        val trace = listOf(
            TraceEvent(
                "http", 5.2104, mapOf("wait_s" to 4.80049, "sent_bytes" to 1234.0),
                mapOf("connection" to "new", "status" to "200"),
            ),
            TraceEvent("chat", 5.3, mapOf("prompt_tokens" to 1200.5)),
        )
        recorder.record(record(1, act(AgentAction.Tap(500, 300)), "ok", trace = trace))
        recorder.record(record(2, act(AgentAction.Done("Wi-Fi is on")), "Wi-Fi is on"))

        assertEquals(
            listOf(
                listOf(
                    TraceEvent(
                        "http", 5.21, mapOf("wait_s" to 4.8, "sent_bytes" to 1234.0),
                        mapOf("connection" to "new", "status" to "200"),
                    ),
                    TraceEvent("chat", 5.3, mapOf("prompt_tokens" to 1200.5)),
                ),
                emptyList(),
            ),
            RunLog(directory).steps.map { it.trace },
        )
    }

    /** A log from before the end trace has no such line, and reads as a run whose steps took every event. */
    @Test
    fun theEventsThatNoStepTookReadBackAfterTheSteps() {
        for (trace in listOf(emptyList(), listOf(TraceEvent("chat", 30.5, mapOf("request_bytes" to 4096.0))))) {
            directory.deleteRecursively()
            val recorder = RunRecorder(directory, mapOf("goal" to "Turn on Wi-Fi"))
            recorder.record(record(1, act(AgentAction.Tap(500, 300)), "ok"))
            recorder.finish(RunEnd.Stopped(StopReason.Cancelled), trace)

            val log = RunLog(directory)
            assertEquals(listOf(1), log.steps.map { it.index })
            assertEquals(trace, log.endTrace)
            assertEquals("cancelled", log.end?.reason)
        }
    }

    @Test
    fun theReportShowsEachTraceEventOnItsOwnLine() {
        val recorder = RunRecorder(directory, mapOf("goal" to "Turn on Wi-Fi"))
        val trace = listOf(
            TraceEvent(
                "http", 5.2104, mapOf("wait_s" to 4.8, "sent_bytes" to 1234.0),
                mapOf("status" to "200", "connection" to "new"),
            ),
            TraceEvent("settle", 0.4, labels = mapOf("end" to "<settled>")),
        )
        recorder.record(record(1, act(AgentAction.Tap(500, 300)), "ok", trace = trace))

        val html = RunReport.html(RunLog(directory))
        assertTrue(
            html.contains("http 5.21 s: connection=new status=200 sent_bytes=1234 wait_s=4.80\nsettle 0.40 s: end=&lt;settled&gt;"),
        )
    }

    @Test
    fun theReportShowsEachStepWithTheScreenAfterIt() {
        val screen = makeScreenshot(590, 1280)
        val recorder = RunRecorder(directory, mapOf("goal" to "Turn on Wi-Fi"))
        recorder.record(record(1, act(AgentAction.Tap(500, 300)), "ok", screen))
        recorder.record(record(2, act(AgentAction.Done("Wi-Fi is on")), "Wi-Fi is on", screen))
        recorder.finish(RunEnd.Done("Wi-Fi is on"))

        val html = RunReport.html(RunLog(directory))
        assertTrue(html.contains("""<img src="002.jpg" alt="After the action: the screen of step 2">"""))
        // The tap at 500, 300 of 1000 lands at 295, 384 px of the 590 x 1280 px screenshot.
        assertTrue(html.contains("""cx="295.0" cy="384.0""""))
        assertEquals(2, html.split("no later screenshot").size)
    }

    @Test
    fun theReportEscapesTheTextOfTheUserAndTheModel() {
        val recorder = RunRecorder(directory, mapOf("goal" to "Type <b>&</b>"))
        recorder.record(record(1, StepDecision.Skip(HistoryEntry("<script>alert(1)</script>", "parse error: x")), "parse error: x"))

        val html = RunReport.html(RunLog(directory))
        assertFalse(html.contains("<script>"))
        assertTrue(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        assertTrue(html.contains("Type &lt;b&gt;&amp;&lt;/b&gt;"))
    }

    /** The zip goes into a directory under the runs, as the app's export may, and leaves that directory out. */
    @Test
    fun theExportOfAllRunsUnpacksIntoTheRunsWithTheirReportsAndAnIndex() {
        val recorder = RunRecorder(directory, mapOf("goal" to "Open Notes"))
        recorder.record(record(1, act(AgentAction.Home), "ok"))
        recorder.finish(RunEnd.Stopped(StopReason.Cancelled))
        val exports = File(root, "exports")
        exports.mkdirs()
        File(exports, "old.zip").writeText("an earlier export")

        val zip = RunExport.archive(root, "runs", exports)

        assertEquals(listOf("runs.zip"), exports.list()?.toList())
        ZipFile(zip).use { file ->
            val names = file.entries().asSequence().map { it.name }.toList()
            assertTrue(names.none { it.startsWith("runs/exports") }, names.toString())
            val index = file.getInputStream(file.getEntry("runs/${RunReport.INDEX_NAME}")).readBytes().decodeToString()
            assertTrue(index.contains("""<a href="20261209-101500-000/report.html">Open Notes</a>"""), index)
            assertTrue("runs/20261209-101500-000/${RunReport.FILE_NAME}" in names)
            assertContentEquals(screen.jpeg, file.getInputStream(file.getEntry("runs/20261209-101500-000/001.jpg")).readBytes())
        }
    }

    @Test
    fun theExportOfOneRunHoldsItsDirectoryWithItsReport() {
        val recorder = RunRecorder(directory, mapOf("goal" to "Open Notes"))
        recorder.record(record(1, act(AgentAction.Home), "ok"))
        val exports = Files.createTempDirectory("RunExport").toFile()
        try {
            val zip = RunExport.archive(directory, exports)
            assertEquals("${directory.name}.zip", zip.name)
            ZipFile(zip).use { file ->
                val names = file.entries().asSequence().map { it.name }.toSet()
                assertTrue("${directory.name}/${RunReport.FILE_NAME}" in names, names.toString())
                assertTrue("${directory.name}/run.json" in names, names.toString())
            }
        } finally {
            exports.deleteRecursively()
        }
    }
}
