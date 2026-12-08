import Foundation
import Testing

@testable import AgentKit

struct PlanDeciderTests {
    // 472 x 1024 px already fits Jev's 1024 px, so the bytes go out as they are.
    let input = StepInput(
        goal: "Open Settings and show the About page", screen: Screenshot(jpeg: Data([1]), width: 472, height: 1024),
        history: [])

    static let general = #"{"goal": "Open the General page", "done_when": "The General page is on the screen"}"#
    static let about = #"{"goal": "Open the About page", "done_when": "The About page is on the screen"}"#
    static let twoSubgoals = #"{"subgoals": [\#(general), \#(about)]}"#

    /// A decider over two fake servers: `plans` are the chat model's replies, `answers` Jev's.
    func decider(plans: [String], answers: [String]) -> (PlanDecider, chat: FakeTransport, jev: FakeTransport) {
        let chat = FakeTransport(plans.map { .http(200, chatBody($0)) })
        let jev = FakeTransport(answers.map { .http(200, $0) })
        let decider = PlanDecider(
            client: ModelClient(endpoint: ModelRole.chat.defaultEndpoint, transport: chat),
            jev: JevClient(endpoint: ModelRole.jev.defaultEndpoint, transport: jev))
        return (decider, chat, jev)
    }

    /// Jev's answers to one step. The box is (0.1, 0.2) to (0.3, 0.4), so its centre is (200, 300).
    func jevBody(
        done: Double, reached: Double = 0.1, operation: PlanOperation = .scrollDown, visible: Double = 0.9
    ) -> String {
        let answers: [String: Any] = [
            "reached": ["type": "noul", "noul": reached],
            "done": ["type": "noul", "noul": done],
            "operation": ["type": "choice", "choice": operation.option, "confidence": 0.8],
            "box": ["type": "box", "box": ["left": 0.1, "top": 0.2, "right": 0.3, "bottom": 0.4], "confidence": 0.8],
            "visible": ["type": "noul", "noul": visible],
        ]
        return String(decoding: try! JSONSerialization.data(withJSONObject: ["answers": answers]), as: UTF8.self)
    }

    let scrollDown = AgentAction.swipe(.up)

    @Test func writesThePlanOnceForSeveralSteps() async throws {
        let (decider, chat, _) = decider(plans: [Self.twoSubgoals], answers: [jevBody(done: 0.1)])

        let first = try await decider.decide(input)
        let second = try await decider.decide(input)

        let action = AgentDecision(action: scrollDown, reason: #"subgoal 1 of 2, "Open the General page""#)
        #expect(first == .act(action))
        #expect(second == .act(action))
        #expect(await chat.requests.count == 1)
    }

    @Test func aDoneSubgoalHandsOverToTheNextInTheSameStep() async throws {
        let (decider, _, jev) = decider(
            plans: [Self.twoSubgoals], answers: [jevBody(done: 0.9), jevBody(done: 0.2, operation: .scrollUp)])

        let decision = try await decider.decide(input)

        #expect(decision == .act(AgentDecision(
            action: .swipe(.down), reason: #"subgoal 2 of 2, "Open the About page""#)))
        let states = await jev.requests.map { $0.jsonBody["state"] as? [String: String] }
        #expect(states.map { $0?["task"] } == ["Open the General page", "Open the About page"])
        #expect(states.map { $0?["check"] } == ["The General page is on the screen", "The About page is on the screen"])
    }

    @Test func theLastDoneSubgoalEndsTheRunWhenJevSeesTheGoalDone() async throws {
        let (decider, _, jev) = decider(
            plans: [Self.twoSubgoals], answers: [jevBody(done: 0.9), jevBody(done: 0.9, reached: 0.9)])
        let decision = try await decider.decide(input)
        #expect(decision == .act(AgentDecision(
            action: .done(summary: "The screen shows it done: Open Settings and show the About page"),
            reason: #"subgoal 2 of 2, "Open the About page""#)))
        let goals = await jev.requests.map { ($0.jsonBody["state"] as? [String: String])?["goal"] }
        #expect(goals == [input.goal, input.goal])
    }

    /// Jev sees a goal done on a screen that only looks like it, so its answer does not end a plan early.
    @Test func theGoalSeenDoneBeforeTheLastSubgoalDoesNotEndTheRun() async throws {
        let (decider, _, _) = decider(plans: [Self.twoSubgoals], answers: [jevBody(done: 0.1, reached: 0.9)])
        let decision = try await decider.decide(input)
        #expect(decision == .act(AgentDecision(action: scrollDown, reason: #"subgoal 1 of 2, "Open the General page""#)))
    }

    @Test func aPlanThatEndsShortOfTheGoalIsAStall() async throws {
        let (decider, chat, _) = decider(plans: [Self.twoSubgoals], answers: [jevBody(done: 0.9)])
        let decision = try await decider.decide(input)
        #expect(decision == .skip(HistoryEntry(
            action: #"subgoal 2 of 2, "Open the About page""#, result: "stalled: the plan is done, and the goal is not")))
        #expect(await chat.requests.count == 2)
    }

    @Test func aTapGoesToTheCentreOfTheBoxWithItsGrounding() async throws {
        let (decider, _, _) = decider(plans: [Self.twoSubgoals], answers: [jevBody(done: 0.1, operation: .tap)])
        let decision = try await decider.decide(input)
        #expect(decision == .act(AgentDecision(
            action: .tap(x: 200, y: 300), reason: #"subgoal 1 of 2, "Open the General page""#,
            grounding: Grounding(target: "Open the General page", confidence: 0.9, box: [100, 200, 300, 400]))))
    }

    @Test func anInvisibleTargetIsNoTapButANewPlan() async throws {
        let (decider, chat, _) = decider(
            plans: [Self.twoSubgoals], answers: [jevBody(done: 0.1, operation: .tap, visible: 0.3)])

        let decision = try await decider.decide(input)

        #expect(decision == .skip(HistoryEntry(
            action: #"subgoal 1 of 2, "Open the General page""#,
            result: "stalled: the element to tap is not on the screen")))
        let requests = await chat.requests
        #expect(requests.count == 2)
        let messages = try #require(requests.last?.jsonBody["messages"] as? [[String: Any]])
        let user = try #require((messages.last?["content"] as? [[String: Any]])?.first?["text"] as? String)
        #expect(user.contains(
            #"The plan stalled at subgoal 1 of 2, "Open the General page": the element to tap is not on the screen."#))
    }

    @Test func aSubgoalStallsAfterItsLastAction() async throws {
        let (decider, chat, _) = decider(plans: [Self.twoSubgoals], answers: [jevBody(done: 0.1)])
        for _ in 0..<PlanDecider.maxStepsPerSubgoal {
            #expect(try await decider.decide(input) == .act(
                AgentDecision(action: scrollDown, reason: #"subgoal 1 of 2, "Open the General page""#)))
        }
        #expect(await chat.requests.count == 1)

        _ = try await decider.decide(input)

        #expect(await chat.requests.count == 2)
    }

    @Test func theLastPlanThatStallsGivesUp() async throws {
        let (decider, chat, _) = decider(plans: [Self.twoSubgoals], answers: [jevBody(done: 0.1, operation: .noWay)])

        let first = try await decider.decide(input)
        let second = try await decider.decide(input)

        #expect(await chat.requests.count == 1 + PlanDecider.maxReplans)
        #expect(first == .skip(HistoryEntry(
            action: #"subgoal 1 of 2, "Open the General page""#, result: "stalled: Jev sees no way to do it from this screen")))
        #expect(second == .act(AgentDecision(action: .giveUp(
            reason: #"3 plans did not reach the goal; the last one stalled at subgoal 1 of 2, "Open the General page": "#
                + "Jev sees no way to do it from this screen"))))
    }

    /// Jev's choice, here `noWay`, does not count for a subgoal with an app.
    @Test func aSubgoalWithAnAppOpensItThenWaitsWhateverJevChose() async throws {
        let plan = #"{"subgoals": [{"goal": "Open the Clock app", "done_when": "The Clock app is open", "app": "Clock"}]}"#
        let (decider, chat, _) = decider(plans: [plan], answers: [jevBody(done: 0.1, operation: .noWay)])
        let reason = #"subgoal 1 of 1, "Open the Clock app""#

        var actions: [StepDecision] = []
        for _ in 0..<PlanDecider.maxStepsPerSubgoal { actions.append(try await decider.decide(input)) }
        #expect(await chat.requests.count == 1)
        _ = try await decider.decide(input)

        let wait = StepDecision.act(AgentDecision(action: .wait(ms: 1000), reason: reason))
        #expect(actions == [.act(AgentDecision(action: .openApp(name: "Clock"), reason: reason)), wait, wait, wait])
        #expect(await chat.requests.count == 2)
    }

    @Test func typesThePlansTextOnce() async throws {
        let plan = #"""
            {"subgoals": [{"goal": "Search for cats", "done_when": "Results for cats are on the screen", "text": "cats\n",
              "app": ""}]}
            """#
        let (decider, _, jev) = decider(
            plans: [plan], answers: [jevBody(done: 0.1, operation: .type("cats\n")), jevBody(done: 0.1)])

        let decision = try await decider.decide(input)
        _ = try await decider.decide(input)

        #expect(decision == .act(AgentDecision(action: .type(text: "cats\n"), reason: #"subgoal 1 of 1, "Search for cats""#)))
        let options = await jev.requests.map { request in
            ((request.jsonBody["questions"] as? [String: Any])?["operation"] as? [String: Any])?["criteria"]
                as? [String: Any]
        }
        #expect(options.map { $0?[PlanOperation.type("").option] != nil } == [true, false])
    }

    @Test func aReplyThatIsNoPlanIsASkip() async throws {
        let reply = "First I will open Settings."
        let (decider, _, jev) = decider(plans: [reply], answers: [jevBody(done: 0.1)])

        let decision = try await decider.decide(input)

        guard case let .skip(entry) = decision else { Issue.record("expected a skip, got \(decision)"); return }
        #expect(entry.action == reply)
        #expect(entry.result.hasPrefix("plan error: no JSON object"))
        #expect(await jev.requests.isEmpty)
    }

    @Test func aQuestionInsteadOfAPlanGoesToTheUser() async throws {
        let (decider, chat, _) = decider(
            plans: [#"{"question": "Which contact?"}"#, Self.twoSubgoals], answers: [jevBody(done: 0.1)])

        #expect(try await decider.decide(input) == .act(AgentDecision(action: .askUser(question: "Which contact?"))))
        _ = try await decider.decide(input)

        #expect(await chat.requests.count == 2)
    }
}
