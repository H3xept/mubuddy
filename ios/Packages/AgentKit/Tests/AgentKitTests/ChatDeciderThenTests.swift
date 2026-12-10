import Foundation
import Testing

@testable import AgentKit

/// A locator that finds the targets of `places` on any screenshot, and records each target with its screenshot.
actor ScreenLocator: Locator {
    struct Request: Equatable {
        var target: String
        var screen: Data
    }

    private let places: [String: [Int]]
    private let typed: Bool
    private(set) var requests: [Request] = []

    /// `places` maps a target to its point `[x, y]`; `typed` is the answer of `holds`.
    init(_ places: [String: [Int]], typed: Bool = true) {
        self.places = places
        self.typed = typed
    }

    func locate(_ target: String, in screen: Screenshot) -> Location {
        requests.append(Request(target: target, screen: screen.jpeg))
        guard let point = places[target] else { return .notVisible(confidence: 0.1) }
        return .found(x: point[0], y: point[1], grounding: Grounding(target: target, confidence: 0.9, box: nil))
    }

    func holds(_ text: String, in target: String, on screen: Screenshot) -> Bool {
        typed
    }
}

/// `then` and `find` in `ChatDecider`: what goes out without a chat request, and what the chat model hears when
/// the rest of a reply is not sent.
struct ChatDeciderThenTests {
    static let home = #"{"action": "home"}"#

    /// A screenshot whose bytes are `n`: not an image, so it is never the same screen as another one.
    func screen(_ n: UInt8) -> Screenshot {
        Screenshot(jpeg: Data([n]), width: 590, height: 1280)
    }

    /// A screen in one grey; two greys close to each other are the same screen for `SameScreen`.
    func image(_ grey: Double) throws -> Screenshot {
        Screenshot(jpeg: try makeScreen(grey: grey), width: 590, height: 1280)
    }

    func decider(
        _ replies: [String], locator: (any Locator)? = nil, reader: FakeReader = FakeReader(lines: [])
    ) -> (ChatDecider, chat: FakeTransport) {
        let chat = FakeTransport(replies.map { .http(200, chatBody($0)) })
        let client = ModelClient(
            endpoint: Endpoint(baseURL: URL(string: "https://api.example.com/v1")!, model: "m"), transport: chat)
        return (ChatDecider(client: client, locator: locator, reader: reader), chat)
    }

    /// The input of a step on `screen`, after a step that ended with `outcome`.
    func input(_ screen: Screenshot, after outcome: ActionResult? = nil) -> StepInput {
        let history = outcome.map { [HistoryEntry(action: "the step before", result: $0.text, outcome: $0)] } ?? []
        return StepInput(goal: "g", screen: screen, history: history)
    }

    func action(_ decision: StepDecision) -> AgentAction? {
        if case let .act(chosen) = decision { chosen.action } else { nil }
    }

    /// The user prompt of chat request `index` (0-based), the newest one by default.
    func lastPrompt(_ chat: FakeTransport, index: Int? = nil) async throws -> String {
        let requests = await chat.requests
        let messages = try #require(requests[index ?? requests.count - 1].jsonBody["messages"] as? [[String: Any]])
        return try #require((messages.last?["content"] as? [[String: Any]])?.first?["text"] as? String)
    }

    // MARK: The queue

    static let tapThenType = #"{"action": "tap", "x": 500, "y": 140, "plan": "1. Search", "then": ["#
        + #"{"action": "type", "text": "milk", "reason": "Type the item"}, {"action": "swipe", "direction": "up"}]}"#

    @Test func entriesGoOutOnePerStepWithoutAChatRequest() async throws {
        let (decider, chat) = decider([Self.tapThenType, Self.home])

        let tap = try await decider.decide(input(screen(1)))
        let type = try await decider.decide(input(screen(2), after: .ok))
        let swipe = try await decider.decide(input(screen(3), after: .ok))
        #expect(await chat.requests.count == 1)
        let next = try await decider.decide(input(screen(4), after: .ok))

        #expect(tap == .act(AgentDecision(action: .tap(x: 500, y: 140), plan: "1. Search")))
        #expect(type == .act(AgentDecision(action: .type(text: "milk"), reason: "Type the item")))
        #expect(swipe == .act(AgentDecision(action: .swipe(.up))))
        #expect(action(next) == .home)
        #expect(await chat.requests.count == 2)
    }

    @Test(arguments: [ActionResult.unchanged, .failed("err not ready")])
    func aStepThatDidNotEndOkDropsTheRestAndTheSameStepAsksChat(outcome: ActionResult) async throws {
        let (decider, chat) = decider([Self.tapThenType, Self.home])
        _ = try await decider.decide(input(screen(1)))

        let next = try await decider.decide(input(screen(2), after: outcome))
        let later = try await decider.decide(input(screen(3), after: .ok))

        #expect(action(next) == .home)
        #expect(action(later) == .home)
        #expect(await chat.requests.count == 3)
        let note = try await lastPrompt(chat, index: 1)
        #expect(note.contains("because the step before did not end ok"))
        #expect(note.contains(#"{"action":"type","reason":"Type the item","text":"milk"}"#))
        #expect(note.contains(#"{"action":"swipe","direction":"up"}"#))
        #expect(note.contains("Decide again from the screenshot."))
    }

    /// Coordinates point at the screen that the model saw: a nearly equal screen counts, another one does not.
    @Test(arguments: [(0.52, true), (0.9, false)])
    func aCoordinateEntryGoesOutOnlyOnTheScreenTheModelSaw(grey: Double, sent: Bool) async throws {
        let reply = #"{"action": "wait", "ms": 500, "then": [{"action": "tap", "x": 10, "y": 20}]}"#
        let (decider, chat) = decider([reply, Self.home])
        _ = try await decider.decide(input(try image(0.5)))

        let next = try await decider.decide(input(try image(grey), after: .ok))

        if sent {
            #expect(action(next) == .tap(x: 10, y: 20))
            #expect(await chat.requests.count == 1)
        } else {
            #expect(action(next) == .home)
            let note = try await lastPrompt(chat)
            #expect(note.contains("the screen changed since your reply"))
            #expect(note.contains(#"{"action":"tap","x":10,"y":20}"#))
        }
    }

    static let wifiThenJoin = #"{"action": "tap", "target": "the Wi-Fi row", "then": ["#
        + #"{"action": "tap", "target": "the Join button", "reason": "Join"}]}"#

    @Test func aTargetEntryIsLocatedOnTheScreenshotOfItsOwnStep() async throws {
        let locator = ScreenLocator(["the Wi-Fi row": [500, 300], "the Join button": [500, 900]])
        let (decider, chat) = decider([Self.wifiThenJoin], locator: locator)
        _ = try await decider.decide(input(screen(1)))

        let join = try await decider.decide(input(screen(2), after: .ok))

        let grounding = Grounding(target: "the Join button", confidence: 0.9, box: nil)
        #expect(join == .act(AgentDecision(action: .tap(x: 500, y: 900), reason: "Join", grounding: grounding)))
        #expect(await locator.requests == [
            .init(target: "the Wi-Fi row", screen: screen(1).jpeg), .init(target: "the Join button", screen: screen(2).jpeg),
        ])
        #expect(await chat.requests.count == 1)
    }

    @Test func aTargetEntryThatIsNotVisibleDropsTheRest() async throws {
        let locator = ScreenLocator(["the Wi-Fi row": [500, 300]])
        let (decider, chat) = decider([Self.wifiThenJoin, Self.home], locator: locator)
        _ = try await decider.decide(input(screen(1)))

        let next = try await decider.decide(input(screen(2), after: .ok))

        #expect(action(next) == .home)
        let note = try await lastPrompt(chat)
        #expect(note.contains(#"the target "the Join button" is not on the screen"#))
        #expect(note.contains(#"{"action":"tap","reason":"Join","target":"the Join button"}"#))
    }

    // MARK: The queue after a compound

    static let searchThenTap = #"{"action": "type", "target": "the search field", "text": "milk\n", "then": ["#
        + #"{"action": "tap", "target": "the first result"}]}"#

    @Test func theQueueWaitsForTheTypeWithATarget() async throws {
        let locator = ScreenLocator(["the search field": [500, 100], "the first result": [500, 400]])
        let (decider, chat) = decider([Self.searchThenTap], locator: locator)

        let tap = try await decider.decide(input(screen(1)))
        let text = try await decider.decide(input(screen(2), after: .unchanged))
        let submit = try await decider.decide(input(screen(3), after: .ok))
        let result = try await decider.decide(input(screen(4), after: .ok))

        #expect(action(tap) == .tap(x: 500, y: 100))
        #expect(action(text) == .type(text: "milk"))
        #expect(action(submit) == .type(text: "\n"))
        #expect(action(result) == .tap(x: 500, y: 400))
        #expect(await chat.requests.count == 1)
    }

    @Test func aFailedTextCheckSendsNeitherTheReturnNorTheQueue() async throws {
        let locator = ScreenLocator(["the search field": [500, 100], "the first result": [500, 400]], typed: false)
        let (decider, chat) = decider([Self.searchThenTap, Self.home], locator: locator)
        _ = try await decider.decide(input(screen(1)))
        _ = try await decider.decide(input(screen(2), after: .ok))

        let next = try await decider.decide(input(screen(3), after: .ok))

        #expect(action(next) == .home)
        #expect(await locator.requests.map(\.target) == ["the search field"])
        let note = try await lastPrompt(chat)
        #expect(note.contains(PromptText.restNotSent(target: "the search field", rest: "\n")))
        #expect(note.contains(#"{"action":"tap","target":"the first result"}"#))
    }

    // MARK: find

    @Test func aFindWhoseWordsShowGoesOnWithTheNextEntryInTheSameStep() async throws {
        let reply = #"{"action": "find", "text": "about", "plan": "1. About", "then": [{"action": "tap", "x": 500, "y": 600}]}"#
        let reader = FakeReader(lines: ["Settings", "General  ›  Ábout"])
        let (decider, chat) = decider([reply], reader: reader)

        let decision = try await decider.decide(input(screen(1)))

        #expect(decision == .act(AgentDecision(action: .tap(x: 500, y: 600), plan: "1. About")))
        #expect(await reader.screens == [screen(1)])
        #expect(await chat.requests.count == 1)
    }

    @Test func aFindWhoseWordsShowAlreadyIsASkipThatSaysSo() async throws {
        let (decider, chat) = decider([#"{"action": "find", "text": "About"}"#], reader: FakeReader(lines: ["About"]))

        let decision = try await decider.decide(input(screen(1)))

        guard case let .skip(entry) = decision else { Issue.record("expected a skip, got \(decision)"); return }
        #expect(entry.result == PromptText.findShown("About", swipes: 0))
        #expect(await chat.requests.count == 1)
    }

    /// Words inside a longer word do not count: "Abo" is no word of "About".
    @Test func aFindSwipesWhileTheWordsAreOnlyPartOfAWord() async throws {
        let (decider, _) = decider([#"{"action": "find", "text": "Abo"}"#], reader: FakeReader(lines: ["About"]))
        #expect(action(try await decider.decide(input(screen(1)))) == .swipe(.up))
    }

    @Test func aFindSwipesUntilTheWordsShowThenTheNextEntryGoesOut() async throws {
        let reply = #"{"action": "find", "text": "About", "direction": "down", "then": [{"action": "tap", "target": "the About row"}]}"#
        let locator = ScreenLocator(["the About row": [500, 700]])
        let reader = FakeReader(lines: [], ["Fonts"], ["About"])
        let (decider, chat) = decider([reply], locator: locator, reader: reader)

        let first = try await decider.decide(input(screen(1)))
        let second = try await decider.decide(input(screen(2), after: .ok))
        let tap = try await decider.decide(input(screen(3), after: .ok))

        #expect(first == .act(AgentDecision(action: .swipe(.down), reason: #"Find "About""#)))
        #expect(action(second) == .swipe(.down))
        #expect(action(tap) == .tap(x: 500, y: 700))
        #expect(await locator.requests == [.init(target: "the About row", screen: screen(3).jpeg)])
        #expect(await chat.requests.count == 1)
    }

    @Test func aFindWhoseWordsShowAfterSwipesWithNothingQueuedAsksChat() async throws {
        let reader = FakeReader(lines: [], ["About"])
        let (decider, chat) = decider([#"{"action": "find", "text": "About"}"#, Self.home], reader: reader)
        _ = try await decider.decide(input(screen(1)))

        let next = try await decider.decide(input(screen(2), after: .ok))

        #expect(action(next) == .home)
        #expect(try await lastPrompt(chat).contains(PromptText.findShown("About", swipes: 1)))
    }

    static let findThenTap = #"{"action": "find", "text": "About", "then": [{"action": "tap", "x": 500, "y": 600}]}"#

    @Test func aFindEndsAtTheEndOfTheList() async throws {
        let (decider, chat) = decider([Self.findThenTap, Self.home])
        let list = try image(0.5)
        _ = try await decider.decide(input(list))

        let next = try await decider.decide(input(list, after: .ok))

        #expect(action(next) == .home)
        let note = try await lastPrompt(chat)
        #expect(note.contains(#"Your find for "About" ended without the words after 1 swipe"#))
        #expect(note.contains("the list ends"))
        #expect(note.contains(#"{"action":"tap","x":500,"y":600}"#))
    }

    @Test func aFindEndsAfterSixSwipes() async throws {
        let (decider, chat) = decider([Self.findThenTap, Self.home])
        var swipes = 0
        for n in 1...6 {
            let decision = try await decider.decide(input(screen(UInt8(n)), after: n == 1 ? nil : .ok))
            if action(decision) == .swipe(.up) { swipes += 1 }
        }

        let next = try await decider.decide(input(screen(7), after: .ok))

        #expect(swipes == 6)
        #expect(action(next) == .home)
        #expect(await chat.requests.count == 2)
        #expect(try await lastPrompt(chat).contains("ended without the words after 6 swipes"))
    }

    @Test func aFindEndsWhenTheScreenCannotBeRead() async throws {
        let reader = FakeReader([.success([]), .failure(PhoneError("no text"))])
        let (decider, chat) = decider([Self.findThenTap, Self.home], reader: reader)
        _ = try await decider.decide(input(screen(1)))

        let next = try await decider.decide(input(screen(2), after: .ok))

        #expect(action(next) == .home)
        let note = try await lastPrompt(chat)
        #expect(note.contains("after 1 swipe: the screen could not be read (no text)"))
    }

    @Test func aFindEndsWhenItsSwipeDidNotEndOk() async throws {
        let reader = FakeReader(lines: [])
        let (decider, chat) = decider([Self.findThenTap, Self.home], reader: reader)
        _ = try await decider.decide(input(screen(1)))

        let next = try await decider.decide(input(screen(2), after: .unchanged))

        #expect(action(next) == .home)
        #expect(await reader.screens.count == 1)
        #expect(try await lastPrompt(chat).contains(#"the swipe ended with "ok, but the screen did not change""#))
    }

    // MARK: Strict scan

    @Test func aReplyThatWasCutOffSendsNothing() async throws {
        let cut = #"{"action": "tap", "x": 500, "y": 140, "then": [{"action": "type", "text": "x"}, "#
        let (decider, chat) = decider([cut, Self.home])

        let decision = try await decider.decide(input(screen(1)))
        let next = try await decider.decide(input(screen(2)))

        #expect(decision == .skip(HistoryEntry(action: cut, result: "parse error: \(ActionParseError.invalidJSON.message)")))
        #expect(action(next) == .home)
        #expect(await chat.requests.count == 2)
    }
}
