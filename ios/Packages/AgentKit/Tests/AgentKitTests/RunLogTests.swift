import Foundation
import Testing

@testable import AgentKit

/// A run directory in the temporary directory, deleted by `remove()`.
private struct TemporaryRun {
    let root = FileManager.default.temporaryDirectory.appending(path: "RunLogTests-\(UUID().uuidString)")
    var directory: URL { root.appending(path: "20261209-101500-000") }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

struct RunLogTests {
    func act(_ action: AgentAction, grounding: Grounding? = nil) -> StepDecision {
        .act(AgentDecision(action: action, reason: "because", grounding: grounding))
    }

    func record(_ index: Int, _ decision: StepDecision, _ result: String, screen: Screenshot) -> StepRecord {
        StepRecord(index: index, screen: screen, decision: decision, result: result, decideSeconds: 1, actSeconds: 0.5)
    }

    @Test func aRecordedRunReadsBackWithTheOutcomeOfEachStep() throws {
        let run = TemporaryRun()
        defer { run.remove() }
        let screen = Screenshot(jpeg: Data([0xFF, 0xD8]), width: 590, height: 1280)
        let recorder = try RunRecorder(directory: run.directory, info: ["goal": "Turn on Wi-Fi", "method": "modelWithJev"])
        let grounding = Grounding(target: "the Wi-Fi row", confidence: 0.93, box: [40, 280, 960, 320])
        try recorder.record(record(1, act(.tap(x: 500, y: 300), grounding: grounding), "ok", screen: screen))
        try recorder.record(record(2, act(.swipe(.up)), ActionResult.unchanged.text, screen: screen))
        try recorder.record(record(3, act(.wait(ms: 1000)), ActionResult.unchanged.text, screen: screen))
        try recorder.record(record(
            4, .skip(HistoryEntry(action: "I think {tap", result: "parse error: x")), "parse error: x", screen: screen))
        try recorder.record(record(5, act(.tap(x: 1, y: 2)), ActionResult.failed("not ready").text, screen: screen))
        try recorder.finish(.stopped(.stuck("the same action changed nothing 3 times")))

        let log = try RunLog(directory: run.directory)
        #expect(log.info == ["goal": "Turn on Wi-Fi", "method": "modelWithJev"])
        #expect(log.end == RunLog.End(
            isDone: false, reason: "stuck", text: StopReason.stuck("the same action changed nothing 3 times").text))
        #expect(log.steps.map(\.outcome) == [.ok, .unchanged, .ok, .skipped, .failed])
        #expect(log.steps.map(\.screen) == ["001.jpg", "002.jpg", "003.jpg", "004.jpg", "005.jpg"])

        let tap = log.steps[0]
        #expect(tap.title == #"Tap "the Wi-Fi row""#)
        #expect(tap.target == "the Wi-Fi row")
        #expect(tap.confidence == 0.93)
        #expect(tap.box == [40, 280, 960, 320])
        #expect(tap.touchStart == nil)
        #expect(tap.touchEnd == ScreenPoint(x: 500, y: 300))
        #expect(tap.reason == "because")

        guard case let .drag(x1, y1, x2, y2, _) = ActionPlanner.drag(for: .up) else {
            Issue.record("a swipe is a drag")
            return
        }
        #expect(log.steps[1].touchStart == ScreenPoint(x: x1, y: y1))
        #expect(log.steps[1].touchEnd == ScreenPoint(x: x2, y: y2))

        let skip = log.steps[3]
        #expect(skip.action == nil)
        #expect(skip.title == nil)
        #expect(skip.actionText == "I think {tap")
        #expect(skip.result == "parse error: x")
    }

    @Test func aRunThatNeverFinishedHasNoEndAndKeepsItsWholeSteps() throws {
        let run = TemporaryRun()
        defer { run.remove() }
        let screen = Screenshot(jpeg: Data([0xFF, 0xD8]), width: 590, height: 1280)
        let recorder = try RunRecorder(directory: run.directory, info: ["goal": "Open Notes"])
        try recorder.record(record(1, act(.home), "ok", screen: screen))
        // The app ended in the middle of the second line.
        let steps = try FileHandle(forWritingTo: run.directory.appending(path: "steps.jsonl"))
        try steps.seekToEnd()
        try steps.write(contentsOf: Data(#"{"step":2,"scr"#.utf8))
        try steps.close()

        let log = try RunLog(directory: run.directory)
        #expect(log.end == nil)
        #expect(log.steps.map(\.index) == [1])
    }

    @Test func theOutcomeOfAStepFollowsItsActionAndResult() {
        #expect(StepOutcome(action: "done", result: "Wi-Fi is on") == .done)
        #expect(StepOutcome(action: "give_up", result: "no Wi-Fi row") == .failed)
        #expect(StepOutcome(action: "ask_user", result: AgentLoop.noAnswer) == .failed)
        #expect(StepOutcome(action: "ask_user", result: "the user answered: yes") == .ok)
        #expect(StepOutcome(action: "tap", result: ActionResult.unknown("the run was stopped").text) == .failed)
        #expect(StepOutcome(action: "type", result: ActionResult.unchanged.text) == .unchanged)
        #expect(StepOutcome(action: nil, result: "the target is not on the screen: x") == .skipped)
    }

    @Test func aStepsTraceReadsBackAndAStepWithoutOneReadsAsBefore() throws {
        let run = TemporaryRun()
        defer { run.remove() }
        let screen = Screenshot(jpeg: Data([0xFF, 0xD8]), width: 590, height: 1280)
        let recorder = try RunRecorder(directory: run.directory, info: ["goal": "Turn on Wi-Fi"])
        var traced = record(1, act(.tap(x: 500, y: 300)), "ok", screen: screen)
        traced.trace = [
            TraceEvent(
                name: "http", seconds: 5.2104, numbers: ["wait_s": 4.80049, "sent_bytes": 1234],
                labels: ["connection": "new", "status": "200"]),
            TraceEvent(name: "chat", seconds: 5.3, numbers: ["prompt_tokens": 1200.5]),
        ]
        try recorder.record(traced)
        try recorder.record(record(2, act(.done(summary: "Wi-Fi is on")), "Wi-Fi is on", screen: screen))

        let steps = try RunLog(directory: run.directory).steps
        #expect(steps.map(\.trace) == [
            [
                TraceEvent(
                    name: "http", seconds: 5.21, numbers: ["wait_s": 4.8, "sent_bytes": 1234],
                    labels: ["connection": "new", "status": "200"]),
                TraceEvent(name: "chat", seconds: 5.3, numbers: ["prompt_tokens": 1200.5]),
            ],
            [],
        ])
    }

    /// A log from before the end trace has no such line, and reads as a run whose steps took every event.
    @Test(arguments: [[], [TraceEvent(name: "chat", seconds: 30.5, numbers: ["request_bytes": 4096])]])
    func theEventsThatNoStepTookReadBackAfterTheSteps(trace: [TraceEvent]) throws {
        let run = TemporaryRun()
        defer { run.remove() }
        let screen = Screenshot(jpeg: Data([0xFF, 0xD8]), width: 590, height: 1280)
        let recorder = try RunRecorder(directory: run.directory, info: ["goal": "Turn on Wi-Fi"])
        try recorder.record(record(1, act(.tap(x: 500, y: 300)), "ok", screen: screen))
        try recorder.finish(.stopped(.cancelled), trace: trace)

        let log = try RunLog(directory: run.directory)
        #expect(log.steps.map(\.index) == [1])
        #expect(log.endTrace == trace)
        #expect(log.end?.reason == "cancelled")
    }

    @Test func theReportShowsEachTraceEventOnItsOwnLine() throws {
        let run = TemporaryRun()
        defer { run.remove() }
        let screen = Screenshot(jpeg: Data([0xFF, 0xD8]), width: 590, height: 1280)
        let recorder = try RunRecorder(directory: run.directory, info: ["goal": "Turn on Wi-Fi"])
        var traced = record(1, act(.tap(x: 500, y: 300)), "ok", screen: screen)
        traced.trace = [
            TraceEvent(
                name: "http", seconds: 5.2104, numbers: ["wait_s": 4.8, "sent_bytes": 1234],
                labels: ["status": "200", "connection": "new"]),
            TraceEvent(name: "settle", seconds: 0.4, labels: ["end": "<settled>"]),
        ]
        try recorder.record(traced)

        let html = RunReport.html(try RunLog(directory: run.directory))
        #expect(html.contains(
            "http 5.21 s: connection=new status=200 sent_bytes=1234 wait_s=4.80\nsettle 0.40 s: end=&lt;settled&gt;"))
    }

    @Test func theReportShowsEachStepWithTheScreenAfterIt() throws {
        let run = TemporaryRun()
        defer { run.remove() }
        let screen = try makeScreenshot(width: 590, height: 1280)
        let recorder = try RunRecorder(directory: run.directory, info: ["goal": "Turn on Wi-Fi"])
        try recorder.record(record(1, act(.tap(x: 500, y: 300)), "ok", screen: screen))
        try recorder.record(record(2, act(.done(summary: "Wi-Fi is on")), "Wi-Fi is on", screen: screen))
        try recorder.finish(.done(summary: "Wi-Fi is on"))

        let html = RunReport.html(try RunLog(directory: run.directory))
        #expect(html.contains(#"<img src="002.jpg" alt="After the action: the screen of step 2">"#))
        // The tap at 500, 300 of 1000 lands at 295, 384 px of the 590 x 1280 px screenshot.
        #expect(html.contains(#"cx="295.0" cy="384.0""#))
        #expect(html.components(separatedBy: "no later screenshot").count == 2)
    }

    @Test func theReportEscapesTheTextOfTheUserAndTheModel() throws {
        let run = TemporaryRun()
        defer { run.remove() }
        let screen = Screenshot(jpeg: Data([0xFF, 0xD8]), width: 590, height: 1280)
        let recorder = try RunRecorder(directory: run.directory, info: ["goal": "Type <b>&</b>"])
        try recorder.record(record(
            1, .skip(HistoryEntry(action: "<script>alert(1)</script>", result: "parse error: x")), "parse error: x",
            screen: screen))

        let html = RunReport.html(try RunLog(directory: run.directory))
        #expect(!html.contains("<script>"))
        #expect(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        #expect(html.contains("Type &lt;b&gt;&amp;&lt;/b&gt;"))
    }

    @Test func theExportOfAllRunsUnpacksIntoTheRunsWithTheirReportsAndAnIndex() throws {
        let run = TemporaryRun()
        defer { run.remove() }
        let screen = Screenshot(jpeg: Data([0xFF, 0xD8]), width: 590, height: 1280)
        let recorder = try RunRecorder(directory: run.directory, info: ["goal": "Open Notes"])
        try recorder.record(record(1, act(.home), "ok", screen: screen))
        try recorder.finish(.stopped(.cancelled))

        let zip = try RunExport.archive(runs: run.root, as: "runs")
        let unpacked = run.root.appending(path: "unpacked")
        let ditto = try Process.run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-x", "-k", zip.path, unpacked.path])
        ditto.waitUntilExit()
        #expect(ditto.terminationStatus == 0)

        let folder = unpacked.appending(path: run.root.lastPathComponent)
        let index = try String(contentsOf: folder.appending(path: RunReport.indexName), encoding: .utf8)
        #expect(index.contains(#"<a href="20261209-101500-000/report.html">Open Notes</a>"#))
        let copy = folder.appending(path: run.directory.lastPathComponent)
        #expect(FileManager.default.fileExists(atPath: copy.appending(path: RunReport.fileName).path))
        #expect(try Data(contentsOf: copy.appending(path: "001.jpg")) == screen.jpeg)
    }
}
