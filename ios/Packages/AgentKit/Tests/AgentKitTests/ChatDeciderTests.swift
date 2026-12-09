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
}
