import Foundation
import Testing

@testable import AgentKit

struct PromptBuilderTests {
    func input(
        goal: String = "g", history: [HistoryEntry] = [], memory: RunMemory = RunMemory(), apps: AppList = AppList()
    ) -> StepInput {
        StepInput(
            goal: goal, screen: Screenshot(jpeg: Data([1]), width: 590, height: 1280), history: history,
            memory: memory, apps: apps)
    }

    @Test(arguments: [Pointing.coordinates, .target])
    func systemPromptDescribesEveryAction(pointing: Pointing) {
        let system = PromptBuilder(pointing: pointing).build(input()).system
        for name in AgentAction.names {
            #expect(system.contains(#"{"action": "\#(name)""#), "missing action \(name)")
        }
    }

    @Test func targetPromptAsksForATargetAndNoCoordinatesForATap() {
        let system = PromptBuilder(pointing: .target).build(input()).system
        #expect(system.contains(#"{"action": "tap", "target": TARGET}"#))
        #expect(system.contains(#"{"action": "longpress", "target": TARGET, "ms": MS}"#))
        #expect(!system.contains(#""x": X, "y": Y"#))
    }

    /// Each example reply of a system prompt passes the parser of its pointing mode, and one of them carries `then`.
    @Test(arguments: [Pointing.coordinates, .target])
    func systemPromptExamplesParseAndShowThen(pointing: Pointing) throws {
        let system = PromptBuilder(pointing: pointing).build(input()).system
        let examples = system.split(separator: "\n").filter { $0.hasPrefix("Example: ") }
            .map { String($0.dropFirst("Example: ".count)) }

        let replies = try examples.map { try ActionParser.reply($0, pointing: pointing) }

        #expect(replies.count >= 2)
        #expect(replies.contains { !$0.then.isEmpty })
    }

    @Test func firstStepHasGoalAndNoHistory() {
        let user = PromptBuilder().build(input(goal: "Turn on Wi-Fi")).user
        #expect(user.hasPrefix("Goal: Turn on Wi-Fi\n"))
        #expect(user.contains("Steps so far: none."))
    }

    @Test func listsOnlyTheLastStepsWithTheirNumbers() {
        let history = (1...10).map { HistoryEntry(action: "action\($0)", result: "result\($0)") }

        let user = PromptBuilder().build(input(history: history)).user

        #expect(user.contains("(2 earlier steps not shown)"))
        #expect(!user.contains("action2 "))
        #expect(user.contains("3. action3 -> result3\n"))
        #expect(user.contains("10. action10 -> result10\n"))
    }

    /// A reply with `then` fills the steps fast, and the model must not lose what the user said.
    @Test func keepsTheUsersAnswersFromTheStepsNotShown() {
        var history = (1...12).map { HistoryEntry(action: "action\($0)", result: "ok") }
        history[1] = HistoryEntry(action: #"{"action":"ask_user","question":"Which size?"}"#, result: "the user answered: XL")

        let user = PromptBuilder().build(input(history: history)).user

        #expect(user.contains(#"2. {"action":"ask_user","question":"Which size?"} -> the user answered: XL"#))
        #expect(!user.contains("action3 "))
        #expect(user.contains("12. action12 -> ok"))
        let answer = user.range(of: "the user answered: XL")!.lowerBound
        #expect(answer < user.range(of: "5. action5")!.lowerBound)
    }

    @Test func historyEntryFromDecisionUsesContractJSON() {
        let entry = HistoryEntry(decision: AgentDecision(action: .tap(x: 5, y: 6)), result: "ok")
        let user = PromptBuilder().build(input(history: [entry])).user
        #expect(user.contains(#"1. {"action":"tap","x":5,"y":6} -> ok"#))
    }

    @Test func cutsLongHistoryActions() {
        let raw = String(repeating: "z", count: 1000)
        let user = PromptBuilder().build(input(history: [HistoryEntry(action: raw, result: "parse error")])).user
        #expect(user.contains("1. " + String(repeating: "z", count: 300) + "... -> parse error"))
    }

    @Test func showsThePlanTheNotesAndTheAppsBetweenTheGoalAndTheSteps() throws {
        let memory = RunMemory(plan: "1. Open Amazon 2. Search", notes: ["Price 12 €", "Order 112-7"])
        let apps = AppList(installed: ["Maps", "Amazon"], missing: ["Spotify"])
        let history = [HistoryEntry(action: "action1", result: "ok")]

        let user = PromptBuilder().build(input(history: history, memory: memory, apps: apps)).user

        let lines = [
            "Goal: g", "Your plan: 1. Open Amazon 2. Search", "Your notes:\n- Price 12 €\n- Order 112-7\n",
            #"Apps that open_app found on this phone before: "Maps", "Amazon""#,
            #"No such app, as open_app found in this run: "Spotify""#, "Steps so far",
        ]
        let positions = try lines.map { try #require(user.range(of: $0), "missing \($0)").lowerBound }
        #expect(positions == positions.sorted())
    }

    @Test func leavesOutEachEmptyBlock() {
        let empty = PromptBuilder().build(input()).user
        let partial = PromptBuilder().build(input(
            memory: RunMemory(notes: ["Price 12 €"]), apps: AppList(missing: ["Spotify"]))).user

        for marker in ["Your plan", "Your notes", "Apps that open_app found", "No such app"] {
            #expect(!empty.contains(marker), "unexpected \(marker)")
        }
        #expect(!partial.contains("Your plan"))
        #expect(partial.contains("Your notes:\n- Price 12 €"))
        #expect(!partial.contains("Apps that open_app found"))
        #expect(partial.contains("No such app"))
    }

    /// An app name is text that a model wrote, so a quote in it must not end the list.
    @Test func quotesAppNamesAsJSON() {
        let user = PromptBuilder().build(input(apps: AppList(installed: [#"Bob's "Shop""#]))).user
        #expect(user.contains(#"found on this phone before: "Bob's \"Shop\"""#))
    }
}
