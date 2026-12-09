import Foundation
import Testing

@testable import AgentKit

struct RunStatusTests {
    let screen = Screenshot(jpeg: Data([1]), width: 590, height: 1280)

    func record(_ action: AgentAction, _ result: ActionResult, index: Int = 3) -> StepRecord {
        StepRecord(
            index: index, screen: screen, decision: .act(AgentDecision(action: action)), result: result.text,
            decideSeconds: 1, actSeconds: 1)
    }

    @Test func aStepThatWorkedKeepsThinkingOnTheNextStep() {
        let status = RunStatus.after(record(.home, .ok))
        #expect(status.kind == .thinking)
        #expect(status.step == 4)
        #expect(status.detail == "Go home")
    }

    @Test func anActionThatChangedNothingIsTrouble() {
        let status = RunStatus.after(record(.tap(x: 100, y: 200), .unchanged))
        #expect(status.kind == .trouble)
        #expect(status.title == "No change")
    }

    @Test func aFailedActionIsTroubleWithItsReason() {
        let status = RunStatus.after(record(.key(combo: "cmd+v"), .failed("ERR busy")))
        #expect(status.kind == .trouble)
        #expect(status.detail.hasSuffix("failed: ERR busy"))
    }

    /// A wait on a still screen is normal: the loop does not count it toward a stuck end either.
    @Test func aWaitOnAStillScreenIsNoTrouble() {
        #expect(RunStatus.after(record(.wait(ms: 1000), .unchanged)).kind == .thinking)
    }

    @Test func aStepWithoutActionIsTroubleWithItsCause() {
        let skip = StepRecord(
            index: 2, screen: screen,
            decision: .skip(HistoryEntry(action: "nonsense", result: "parse error: No JSON object found.")),
            result: "parse error: No JSON object found.", decideSeconds: 1, actSeconds: 0)
        let status = RunStatus.after(skip)
        #expect(status.kind == .trouble)
        #expect(status.detail == "Parse error: No JSON object found.")
    }

    @Test func aStuckEndIsAFailureThatNeedsTheUser() {
        let status = RunStatus.ended(.stopped(.stuck("the same action changed nothing 3 times")), steps: 7)
        #expect(status.kind == .failed)
        #expect(status.title == "Stuck")
        #expect(status.detail == "The same action changed nothing 3 times")
        #expect(status.step == 7)
        #expect(status.needsUser)
    }

    @Test func aRunTheUserStoppedNeedsNoAlert() {
        let status = RunStatus.ended(.stopped(.cancelled), steps: 2)
        #expect(status.kind == .stopped)
        #expect(!status.needsUser)
    }

    @Test func aQuestionAndADoneNeedTheUser() {
        #expect(RunStatus.asking("Which account?", step: 3).needsUser)
        #expect(RunStatus.ended(.done(summary: "Wi-Fi is on"), steps: 4).needsUser)
        #expect(!RunStatus.after(record(.home, .unchanged)).needsUser)
    }

    /// ActivityKit refuses a state above 4 KB, and the Lock Screen has 2 lines: a long summary is cut to one line.
    @Test func aLongDetailIsCutToOneShortLine() {
        let summary = "First line\n" + String(repeating: "word ", count: 200)
        let detail = RunStatus.ended(.done(summary: summary), steps: 1).detail
        #expect(detail.count == RunStatus.detailLimit)
        #expect(detail.hasPrefix("First line word"))
        #expect(detail.hasSuffix("…"))
    }
}
