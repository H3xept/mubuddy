import Foundation
import Testing

@testable import AgentKit

struct ChatDeciderTests {
    let input = StepInput(goal: "Turn on Wi-Fi", screen: Screenshot(jpeg: Data([1]), width: 590, height: 1280), history: [])
    let wifi = Grounding(target: "the Wi-Fi row", confidence: 0.93, box: [40, 280, 960, 320])

    func decider(reply: String, locator: FakeLocator?) -> ChatDecider {
        let client = ModelClient(
            endpoint: Endpoint(baseURL: URL(string: "https://api.example.com/v1")!, model: "m"),
            transport: FakeTransport(status: 200, body: chatBody(reply)))
        return ChatDecider(client: client, locator: locator)
    }

    @Test func targetModeTapsWhereTheLocatorFoundTheTarget() async throws {
        let locator = FakeLocator(.found(x: 500, y: 300, grounding: wifi))
        let reply = #"{"action": "tap", "target": "the Wi-Fi row", "reason": "Open Wi-Fi"}"#

        let decision = try await decider(reply: reply, locator: locator).decide(input)

        #expect(decision == .act(AgentDecision(action: .tap(x: 500, y: 300), reason: "Open Wi-Fi", grounding: wifi)))
        #expect(await locator.targets == ["the Wi-Fi row"])
        guard case let .act(chosen) = decision else { return }
        #expect(chosen.jsonText == #"{"action":"tap","reason":"Open Wi-Fi","target":"the Wi-Fi row"}"#)
    }

    @Test func targetModeRejectsCoordinates() async throws {
        let locator = FakeLocator(.found(x: 500, y: 300, grounding: wifi))
        let reply = #"{"action": "longpress", "x": 500, "y": 300, "target": "the Wi-Fi row"}"#

        let decision = try await decider(reply: reply, locator: locator).decide(input)

        let error = ActionParseError.coordinatesInsteadOfTarget(action: "longpress")
        #expect(decision == .skip(HistoryEntry(action: reply, result: "parse error: \(error.message)")))
        #expect(await locator.targets.isEmpty)
    }

    @Test func targetModeSkipsATargetThatIsNotOnTheScreen() async throws {
        let reply = #"{"action": "tap", "target": "the Bluetooth row"}"#
        let decision = try await decider(reply: reply, locator: FakeLocator(.notVisible(confidence: 0.2))).decide(input)
        #expect(decision == .skip(HistoryEntry(action: reply, result: "the target is not on the screen: the Bluetooth row")))
    }

    @Test func targetModeKeepsTheCoordinatesOfADrag() async throws {
        let locator = FakeLocator(.notVisible(confidence: 0))
        let reply = #"{"action": "drag", "x1": 500, "y1": 800, "x2": 500, "y2": 200}"#
        let decision = try await decider(reply: reply, locator: locator).decide(input)
        #expect(decision == .act(AgentDecision(action: .drag(x1: 500, y1: 800, x2: 500, y2: 200, ms: 400))))
        #expect(await locator.targets.isEmpty)
    }

    @Test func anUnparseableReplyIsASkip() async throws {
        let reply = "I will tap the Wi-Fi row."
        let decision = try await decider(reply: reply, locator: FakeLocator(.notVisible(confidence: 0))).decide(input)
        #expect(decision == .skip(HistoryEntry(action: reply, result: "parse error: \(ActionParseError.noJSONObject.message)")))
    }

    @Test func coordinateModeTapsTheModelsPoint() async throws {
        let decision = try await decider(reply: #"{"action": "tap", "x": 12, "y": 34}"#, locator: nil).decide(input)
        #expect(decision == .act(AgentDecision(action: .tap(x: 12, y: 34))))
    }

    @Test func aServerErrorEndsTheStepWithAnError() async {
        let client = ModelClient(
            endpoint: Endpoint(baseURL: URL(string: "https://api.example.com/v1")!, model: "m"),
            transport: FakeTransport(status: 401, body: #"{"error": {"message": "bad key"}}"#))
        await #expect(throws: ModelClientError.http(status: 401, message: "bad key")) {
            try await ChatDecider(client: client, locator: nil).decide(input)
        }
    }

    /// A reasoning model once sent `content: null`; the next step would probably have worked.
    @Test func anEmptyReplyIsASkip() async throws {
        let client = ModelClient(
            endpoint: Endpoint(baseURL: URL(string: "https://api.example.com/v1")!, model: "m"),
            transport: FakeTransport(status: 200, body: #"{"choices": [{"message": {"content": null}}]}"#))
        let decision = try await ChatDecider(client: client, locator: nil).decide(input)
        guard case let .skip(entry) = decision else { Issue.record("expected a skip, got \(decision)"); return }
        #expect(entry.result.contains("the assistant message has no text"))
    }

    @Test func aLocatorAnswerWithoutAPointIsASkip() async throws {
        let reply = #"{"action": "tap", "target": "the Wi-Fi row"}"#
        let locator = FakeLocator(error: .malformedResponse("no answer to the box or visible question"))
        let decision = try await decider(reply: reply, locator: locator).decide(input)
        guard case let .skip(entry) = decision else { Issue.record("expected a skip, got \(decision)"); return }
        #expect(entry.action == reply)
        #expect(entry.result.contains("no answer to the box or visible question"))
    }

    @Test func aLocatorThatCannotBeReachedEndsTheStepWithAnError() async {
        let locator = FakeLocator(error: .network("offline"))
        await #expect(throws: ModelClientError.network("offline")) {
            try await decider(reply: #"{"action": "tap", "target": "the Wi-Fi row"}"#, locator: locator).decide(input)
        }
    }

    @Test func targetModeChecksTheOtherFieldsBeforeItLocates() async throws {
        let locator = FakeLocator(.found(x: 500, y: 300, grounding: wifi))
        let reply = #"{"action": "longpress", "target": "the Wi-Fi row", "ms": 9000}"#
        let decision = try await decider(reply: reply, locator: locator).decide(input)
        guard case let .skip(entry) = decision else { Issue.record("expected a skip, got \(decision)"); return }
        #expect(entry.result.hasPrefix("parse error"))
        #expect(await locator.targets.isEmpty)
    }

    // MARK: type with a target

    let field = Grounding(target: "the search field", confidence: 0.9, box: [100, 80, 900, 120])
    static let typeMilk = #"{"action": "type", "target": "the search field", "text": "milk\n", "#
        + #""reason": "Search for milk", "note": "The list shows 3 shops"}"#
    static let home = #"{"action": "home"}"#

    /// A decider in target mode whose chat model answers `replies` in turn, the last one repeated.
    func typing(_ replies: [String], locator: FakeLocator? = nil) -> (ChatDecider, chat: FakeTransport, FakeLocator) {
        let chat = FakeTransport(replies.map { .http(200, chatBody($0)) })
        let locator = locator ?? FakeLocator(.found(x: 500, y: 100, grounding: field))
        let client = ModelClient(
            endpoint: Endpoint(baseURL: URL(string: "https://api.example.com/v1")!, model: "m"), transport: chat)
        return (ChatDecider(client: client, locator: locator), chat, locator)
    }

    /// The input of the step after an action that ended with `outcome`.
    func after(_ outcome: ActionResult) -> StepInput {
        var next = input
        next.history = [HistoryEntry(action: "the step before", result: outcome.text, outcome: outcome)]
        return next
    }

    /// The action of an `.act`, or nil.
    func action(_ decision: StepDecision) -> AgentAction? {
        if case let .act(chosen) = decision { chosen.action } else { nil }
    }

    @Test func typeWithATargetTapsThenTypesThenSendsTheReturnOnceTheTextShows() async throws {
        let (decider, chat, locator) = typing([Self.typeMilk])

        let tap = try await decider.decide(input)
        let text = try await decider.decide(after(.unchanged))
        let rest = try await decider.decide(after(.ok))

        #expect(tap == .act(AgentDecision(
            action: .tap(x: 500, y: 100), reason: "Search for milk", grounding: field, note: "The list shows 3 shops")))
        #expect(action(text) == .type(text: "milk"))
        #expect(action(rest) == .type(text: "\n"))
        #expect(await chat.requests.count == 1)
        #expect(await locator.checks == [["milk", "the search field"]])
    }

    @Test func whenTheTextDoesNotShowTheChatModelDecidesAndHearsWhy() async throws {
        let (decider, chat, _) = typing(
            [Self.typeMilk, Self.home], locator: FakeLocator(.found(x: 500, y: 100, grounding: field), holds: .success(false)))
        _ = try await decider.decide(input)
        _ = try await decider.decide(after(.ok))

        let next = try await decider.decide(after(.ok))

        #expect(action(next) == .home)
        #expect(await chat.requests.count == 2)
        let messages = try #require(await chat.requests.last?.jsonBody["messages"] as? [[String: Any]])
        let user = try #require((messages.last?["content"] as? [[String: Any]])?.first?["text"] as? String)
        #expect(user.contains(PromptText.restNotSent(target: "the search field", rest: "\n")))
    }

    @Test func afterAFailedTapTheChatModelDecidesAndNothingIsTyped() async throws {
        let (decider, chat, locator) = typing([Self.typeMilk, Self.home])
        _ = try await decider.decide(input)

        let next = try await decider.decide(after(.failed("err not ready")))
        let later = try await decider.decide(after(.ok))

        #expect(action(next) == .home)
        #expect(action(later) == .home)
        #expect(await chat.requests.count == 3)
        #expect(await locator.checks.isEmpty)
    }

    @Test func aTextWithoutALineBreakEndsAfterItsType() async throws {
        let reply = #"{"action": "type", "target": "the search field", "text": "milk"}"#
        let (decider, chat, locator) = typing([reply, Self.home])
        _ = try await decider.decide(input)

        let text = try await decider.decide(after(.ok))
        let next = try await decider.decide(after(.ok))

        #expect(action(text) == .type(text: "milk"))
        #expect(action(next) == .home)
        #expect(await chat.requests.count == 2)
        #expect(await locator.checks.isEmpty)
    }

    @Test func aTargetThatIsNotVisibleIsASkipAndLeavesNothingPending() async throws {
        let (decider, chat, _) = typing([Self.typeMilk, Self.home], locator: FakeLocator(.notVisible(confidence: 0.2)))

        let skip = try await decider.decide(input)
        let next = try await decider.decide(after(.ok))

        #expect(skip == .skip(HistoryEntry(action: Self.typeMilk, result: "the target is not on the screen: the search field")))
        #expect(action(next) == .home)
        #expect(await chat.requests.count == 2)
    }
}
