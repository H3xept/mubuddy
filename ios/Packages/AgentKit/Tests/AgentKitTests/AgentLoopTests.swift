import Foundation
import Testing

@testable import AgentKit

/// Collects the events of a run.
actor EventLog {
    private(set) var events: [RunEvent] = []

    func add(_ event: RunEvent) {
        events.append(event)
    }

    var steps: [StepRecord] {
        events.compactMap { if case let .step(record) = $0 { record } else { nil } }
    }
}

struct AgentLoopTests {
    let tap = AgentAction.tap(x: 100, y: 200)
    let skip = StepDecision.skip(HistoryEntry(action: "nonsense", result: "parse error: No JSON object found."))

    func act(_ action: AgentAction) -> StepDecision {
        .act(AgentDecision(action: action))
    }

    /// Runs the loop in its own task, so a test can cancel it without cancelling the test.
    func run(
        _ phone: FakePhone, _ decider: FakeDecider, stepLimit: Int = 30, events: EventLog = EventLog(),
        ask: @escaping @Sendable (String) async -> String? = { _ in nil }, cancelFirst: Bool = false,
        apps: KnownApps? = nil
    ) async -> RunEnd {
        let loop = AgentLoop(phone: phone, decider: decider, stepLimit: stepLimit, apps: apps)
        return await Task {
            if cancelFirst { cancelCurrentTask() }
            return await loop.run(goal: "Turn on Wi-Fi", ask: ask, onEvent: { await events.add($0) })
        }.value
    }

    @Test func doneEndsTheRunWithItsSummary() async {
        let phone = FakePhone()
        let events = EventLog()
        let end = await run(phone, FakeDecider(act(tap), act(.done(summary: "Wi-Fi is on"))), events: events)
        #expect(end == .done(summary: "Wi-Fi is on"))
        #expect(await phone.performed == [tap])
        let steps = await events.steps
        #expect(steps.map(\.index) == [1, 2])
        #expect(steps.map(\.result) == ["ok", "Wi-Fi is on"])
    }

    @Test func eachStepSeesTheScreenAndTheHistoryBeforeIt() async {
        let phone = FakePhone(results: [.unchanged])
        let decider = FakeDecider(act(tap), skip, act(.done(summary: "ok")))
        _ = await run(phone, decider)
        let inputs = await decider.inputs
        #expect(inputs.map(\.goal) == ["Turn on Wi-Fi", "Turn on Wi-Fi", "Turn on Wi-Fi"])
        #expect(inputs.map(\.screen.jpeg) == [Data([1]), Data([2]), Data([3])])
        #expect(inputs[2].history == [
            HistoryEntry(
                action: #"{"action":"tap","x":100,"y":200}"#, result: "ok, but the screen did not change",
                outcome: .unchanged),
            HistoryEntry(action: "nonsense", result: "parse error: No JSON object found."),
        ])
    }

    /// A decider reads how an action ended from `outcome`; a step that sent nothing to the phone has none.
    @Test func aPhoneActionsHistoryEntryCarriesItsOutcome() async {
        let missing = ActionResult.failed(#"Spotlight shows no app named "Spotify""#)
        let decider = FakeDecider(
            act(.openApp(name: "Spotify")), act(.askUser(question: "Which app?")), act(.done(summary: "ok")))
        _ = await run(FakePhone(results: [missing]), decider, ask: { _ in "Music" })
        #expect(await decider.inputs[2].history.map(\.outcome) == [missing, nil])
    }

    @Test func thePlanAndTheNotesOfAStepReachTheStepsAfterIt() async {
        let decider = FakeDecider(
            .act(AgentDecision(action: .home, plan: "1. Go home 2. Open Maps", note: "The battery is at 40 %")),
            .act(AgentDecision(action: tap, note: "Maps shows Rome")),
            act(.done(summary: "ok")))
        _ = await run(FakePhone(), decider)
        #expect(await decider.inputs.map(\.memory) == [
            RunMemory(),
            RunMemory(plan: "1. Go home 2. Open Maps", notes: ["The battery is at 40 %"]),
            RunMemory(plan: "1. Go home 2. Open Maps", notes: ["The battery is at 40 %", "Maps shows Rome"]),
        ])
    }

    /// The phone writes the app list while it acts, so each step reads it anew.
    @Test func eachStepSeesTheAppListAsItIsThen() async {
        let apps = KnownApps(installed: ["Maps"])
        let decider = FakeDecider([
            { _ in
                await apps.absent("Spotify")
                return .act(AgentDecision(action: .openApp(name: "Spotify")))
            },
            { _ in .act(AgentDecision(action: .done(summary: "ok"))) },
        ])
        _ = await run(FakePhone(), decider, apps: apps)
        #expect(await decider.inputs.map(\.apps) == [
            AppList(installed: ["Maps"]), AppList(installed: ["Maps"], missing: ["Spotify"]),
        ])
    }

    /// A new note each step does not make the same action another one.
    @Test func theSameActionWithOtherNotesIsStuck() async {
        let decisions = ["a", "b", "c"].map { StepDecision.act(AgentDecision(action: tap, note: "note \($0)")) }
        let phone = FakePhone(results: Array(repeating: .unchanged, count: 3))
        let end = await run(phone, FakeDecider(decisions[0], decisions[1], decisions[2], act(.home)))
        guard case .stopped(.stuck) = end else {
            Issue.record("expected stuck, got \(end)")
            return
        }
        #expect(await phone.performed.count == 3)
    }

    @Test func anAnswerBecomesTheResultOfTheQuestion() async {
        let decider = FakeDecider(act(.askUser(question: "Which network?")), act(.done(summary: "ok")))
        let end = await run(FakePhone(), decider, ask: { $0 == "Which network?" ? "Home" : nil })
        #expect(end == .done(summary: "ok"))
        #expect(await decider.inputs[1].history.last?.result == "the user answered: Home")
    }

    @Test func noAnswerEndsTheRunAfterItsStep() async {
        let phone = FakePhone()
        let events = EventLog()
        let end = await run(phone, FakeDecider(act(.askUser(question: "Which network?")), act(tap)), events: events)
        #expect(end == .stopped(.unanswered(question: "Which network?")))
        #expect(await phone.performed.isEmpty)
        #expect(await events.steps.map(\.result) == ["no answer"])
    }

    @Test func giveUpEndsTheRunWithoutThePhone() async {
        let phone = FakePhone()
        let events = EventLog()
        let end = await run(phone, FakeDecider(act(tap), act(.giveUp(reason: "This phone has no Camera app."))), events: events)
        #expect(end == .stopped(.gaveUp("This phone has no Camera app.")))
        #expect(await phone.performed == [tap])
        #expect(await events.steps.map(\.result) == ["ok", "This phone has no Camera app."])
    }

    /// The phone returns although the run was stopped while it acted, or throws as the app's phone does.
    @Test(arguments: [nil, PhoneError("no frames arrive")])
    func anActionStoppedWhileItRanIsStillAStep(performError: PhoneError?) async {
        let phone = FakePhone(performError: performError, onPerform: cancelCurrentTask)
        let events = EventLog()
        let end = await run(phone, FakeDecider(act(tap)), events: events)
        #expect(end == .stopped(.cancelled))
        #expect(await phone.performed == [tap])
        let steps = await events.steps
        #expect(steps.map(\.decision) == [act(tap)])
        #expect(steps.map(\.result) == [performError == nil ? "ok" : "unknown: the run was stopped"])
    }

    @Test func noAnswerAfterStopIsACancellation() async {
        let end = await run(FakePhone(), FakeDecider(act(.askUser(question: "Which?"))), ask: { _ in
            cancelCurrentTask()
            return nil
        })
        #expect(end == .stopped(.cancelled))
    }

    @Test func aCancelledRunTakesNoStep() async {
        let phone = FakePhone()
        let end = await run(phone, FakeDecider(act(tap)), cancelFirst: true)
        #expect(end == .stopped(.cancelled))
        #expect(await phone.screenshots == 0)
    }

    @Test func cancellationAfterAStepEndsTheRunBeforeTheNext() async {
        let phone = FakePhone()
        let decider = FakeDecider([
            { _ in .act(AgentDecision(action: .home)) },
            { _ in .act(AgentDecision(action: .home)) },
        ])
        let loop = AgentLoop(phone: phone, decider: decider)
        let end = await Task {
            await loop.run(goal: "g", ask: { _ in nil }, onEvent: { if case .step = $0 { cancelCurrentTask() } })
        }.value
        #expect(end == .stopped(.cancelled))
        #expect(await phone.screenshots == 1)
        #expect(await phone.performed == [.home])
    }

    /// A decider that returns although its task was cancelled, and one that throws what URLSession throws.
    @Test(arguments: [false, true])
    func cancellationDuringADecisionPerformsNoAction(throwsURLError: Bool) async {
        let phone = FakePhone()
        let tap = tap
        let decider = FakeDecider([{ _ in
            cancelCurrentTask()
            if throwsURLError { throw URLError(.cancelled) }
            return .act(AgentDecision(action: tap))
        }])
        let end = await run(phone, decider)
        #expect(end == .stopped(.cancelled))
        #expect(await phone.performed.isEmpty)
    }

    @Test func aPhoneErrorEndsTheRunAfterItsStep() async {
        let events = EventLog()
        let end = await run(
            FakePhone(performError: PhoneError("the board is not connected")), FakeDecider(act(tap)), events: events)
        #expect(end == .stopped(.phone("the board is not connected")))
        #expect(await events.steps.map(\.result) == ["unknown: the board is not connected"])
    }

    @Test func aScreenshotErrorEndsTheRun() async {
        let decider = FakeDecider(act(tap))
        let end = await run(FakePhone(screenshotError: PhoneError("the broadcast ended")), decider)
        #expect(end == .stopped(.phone("the broadcast ended")))
        #expect(await decider.inputs.isEmpty)
    }

    @Test func aDeciderErrorEndsTheRun() async {
        let phone = FakePhone()
        let end = await run(phone, FakeDecider([{ _ in throw ModelClientError.http(status: 401, message: "bad key") }]))
        #expect(end == .stopped(.model("Model server error 401: bad key")))
        #expect(await phone.performed.isEmpty)
    }

    @Test func theStepLimitEndsTheRun() async {
        let phone = FakePhone()
        let end = await run(phone, FakeDecider(act(.home), act(tap), skip, act(.home)), stepLimit: 4)
        #expect(end == .stopped(.stepLimit(4)))
        #expect(await phone.performed == [.home, tap, .home])
    }

    @Test func aStepLimitBelowOneRunsOneStep() async {
        let phone = FakePhone()
        let end = await run(phone, FakeDecider(act(.home)), stepLimit: 0)
        #expect(end == .stopped(.stepLimit(1)))
        #expect(await phone.performed == [.home])
    }

    @Test func threeSkipsInARowAreStuck() async {
        let events = EventLog()
        let end = await run(FakePhone(), FakeDecider(skip, skip, act(.home), skip, skip, skip, act(.home)), events: events)
        guard case .stopped(.stuck) = end else {
            Issue.record("expected stuck, got \(end)")
            return
        }
        #expect(await events.steps.count == 6)
    }

    @Test func threeIdenticalUnchangedActionsAreStuck() async {
        let phone = FakePhone(results: [.unchanged, .unchanged, .ok, .unchanged, .unchanged, .unchanged])
        let end = await run(phone, FakeDecider(act(tap)))
        guard case .stopped(.stuck) = end else {
            Issue.record("expected stuck, got \(end)")
            return
        }
        #expect(await phone.performed.count == 6)
    }

    /// The model rewords its reason each step, and the locator places one target a few units apart.
    @Test func theSameTargetWithOtherReasonsAndPointsIsStuck() async {
        let row = Grounding(target: "the Wi-Fi row", confidence: 0.9, box: nil)
        let decisions = [(500, 300, "Open Wi-Fi"), (503, 298, "Try again"), (498, 301, "Once more")].map { x, y, reason in
            StepDecision.act(AgentDecision(action: .tap(x: x, y: y), reason: reason, grounding: row))
        }
        let phone = FakePhone(results: Array(repeating: .unchanged, count: 3))
        let end = await run(phone, FakeDecider(decisions[0], decisions[1], decisions[2], act(.home)))
        guard case .stopped(.stuck) = end else {
            Issue.record("expected stuck, got \(end)")
            return
        }
        #expect(await phone.performed.count == 3)
    }

    @Test func anActionThatKeepsFailingIsStuck() async {
        let phone = FakePhone(results: Array(repeating: .failed("err not ready"), count: 3))
        let end = await run(phone, FakeDecider(act(tap), act(tap), act(tap), act(.home)))
        guard case .stopped(.stuck) = end else {
            Issue.record("expected stuck, got \(end)")
            return
        }
        #expect(await phone.performed.count == 3)
    }

    @Test func differentUnchangedActionsAreNotStuck() async {
        let phone = FakePhone(results: Array(repeating: .unchanged, count: 6))
        let other = AgentAction.tap(x: 101, y: 200)
        let end = await run(phone, FakeDecider(act(tap), act(other), act(tap), act(other), act(tap), act(other)), stepLimit: 6)
        #expect(end == .stopped(.stepLimit(6)))
    }

    @Test func waitDoesNotCount() async {
        let phone = FakePhone(results: Array(repeating: .unchanged, count: 5))
        let end = await run(phone, FakeDecider(act(.wait(ms: 1000))), stepLimit: 5)
        #expect(end == .stopped(.stepLimit(5)))
    }

    @Test func waitDoesNotBreakARowOfUnchangedActions() async {
        let wait = act(.wait(ms: 500))
        let phone = FakePhone(results: Array(repeating: .unchanged, count: 5))
        let end = await run(phone, FakeDecider(act(tap), wait, act(tap), wait, act(tap), act(.home)))
        guard case .stopped(.stuck) = end else {
            Issue.record("expected stuck, got \(end)")
            return
        }
        #expect(await phone.performed.count == 5)
    }

    @Test func eachStepGetsTheTraceEventsOfItsOwnTime() async {
        let trace = StepTrace()
        let first = act(tap), second = act(.done(summary: "Wi-Fi is on"))
        let decider = FakeDecider([
            { _ in trace.add(TraceEvent(name: "decide 1", seconds: 1)); return first },
            { _ in trace.add(TraceEvent(name: "decide 2", seconds: 1)); return second },
        ])
        let phone = FakePhone(onPerform: { trace.add(TraceEvent(name: "act 1", seconds: 1)) })
        let events = EventLog()
        let loop = AgentLoop(phone: phone, decider: decider, trace: trace)
        _ = await loop.run(goal: "Turn on Wi-Fi", ask: { _ in nil }, onEvent: { await events.add($0) })
        #expect(await events.steps.map { $0.trace.map(\.name) } == [["decide 1", "act 1"], ["decide 2"]])
    }
}
