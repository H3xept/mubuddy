import Testing

@testable import AgentKit

struct PromptBuilderTests {
    @Test(arguments: [Pointing.coordinates, .target])
    func systemPromptDescribesEveryActionAndTheReplyFormat(pointing: Pointing) {
        let system = PromptBuilder(pointing: pointing).build(goal: "x", history: []).system
        for name in AgentAction.names {
            #expect(system.contains(#"{"action": "\#(name)""#), "missing action \(name)")
        }
        #expect(system.contains("one integer from 0 to 1000"))
        #expect(system.contains("never a pixel value"))
        #expect(system.contains(#"{"action": "drag", "x1": 500, "y1": 500, "x2": 0, "y2": 500}"#))
        #expect(system.contains("Swipe up to see what is below"))
        #expect(system.contains("a permission"))
        #expect(system.contains("which opens its top hit"))
        #expect(system.contains("the phone does not have the app"))
        #expect(system.contains("top-left"))
        #expect(system.contains("exactly one JSON object"))
        #expect(system.contains("HIDPhone is the agent's own app"))
    }

    @Test func targetPromptAsksForATargetAndNoCoordinatesForATap() {
        let system = PromptBuilder(pointing: .target).build(goal: "x", history: []).system
        #expect(system.contains(#"{"action": "tap", "target": TARGET}"#))
        #expect(system.contains(#"{"action": "longpress", "target": TARGET, "ms": MS}"#))
        #expect(!system.contains(#""x": X, "y": Y"#))
    }

    @Test func firstStepHasGoalAndNoHistory() {
        let user = PromptBuilder().build(goal: "Turn on Wi-Fi", history: []).user
        #expect(user.hasPrefix("Goal: Turn on Wi-Fi\n"))
        #expect(user.contains("Steps so far: none."))
    }

    @Test func listsOnlyTheLastStepsWithTheirNumbers() {
        let history = (1...10).map { HistoryEntry(action: "action\($0)", result: "result\($0)") }

        let user = PromptBuilder().build(goal: "g", history: history).user

        #expect(user.contains("(2 earlier steps not shown)"))
        #expect(!user.contains("action2 "))
        #expect(user.contains("3. action3 -> result3\n"))
        #expect(user.contains("10. action10 -> result10\n"))
        #expect(PromptBuilder(historyLimit: 2).build(goal: "g", history: history).user.contains("(8 earlier steps not shown)"))
    }

    @Test func historyEntryFromDecisionUsesContractJSON() {
        let entry = HistoryEntry(decision: AgentDecision(action: .tap(x: 5, y: 6)), result: "ok")
        let user = PromptBuilder().build(goal: "g", history: [entry]).user
        #expect(user.contains(#"1. {"action":"tap","x":5,"y":6} -> ok"#))
    }

    @Test func cutsLongHistoryActions() {
        let raw = String(repeating: "z", count: 1000)
        let user = PromptBuilder().build(goal: "g", history: [HistoryEntry(action: raw, result: "parse error")]).user
        #expect(user.contains("1. " + String(repeating: "z", count: 300) + "... -> parse error"))
    }
}
