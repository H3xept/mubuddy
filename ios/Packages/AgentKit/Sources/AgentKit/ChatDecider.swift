/// A `Decider` over a chat model that chooses each action from the screenshot.
///
/// Without a locator the model points by coordinates: `tap` and `longpress` carry `x`, `y`.
/// With a locator the model points by target: `tap` and `longpress` carry `"target": "<the element>"` and no `x`, `y`,
/// so a model that sends coordinates cannot get past the locator. The decider locates the target, writes the point
/// into the reply's JSON object, and only then parses it, so both modes share one parser. `drag` keeps its
/// coordinates in both modes: it scrolls, and a scroll needs no precision.
public struct ChatDecider: Decider {
    public let client: ModelClient
    public let locator: (any Locator)?
    private let prompts: PromptBuilder

    public init(client: ModelClient, locator: (any Locator)?) {
        self.client = client
        self.locator = locator
        prompts = PromptBuilder(pointing: locator == nil ? .coordinates : .target)
    }

    /// A reply that does not parse, a target that is not visible, and an answer of the chat model or the locator that
    /// holds nothing usable (`ModelClientError.malformedResponse`) are skips. Any other error of either throws.
    public func decide(_ input: StepInput) async throws -> StepDecision {
        let prompt = prompts.build(goal: input.goal, history: input.history)
        let reply: String
        do {
            reply = try await client.complete(prompt: prompt, jpeg: input.screen.jpeg)
        } catch let ModelClientError.malformedResponse(why) {
            return .skip(HistoryEntry(action: "no reply", result: "no usable answer from the chat model: \(why)"))
        }
        do {
            var object = try ActionParser.firstJSONObject(in: reply)
            var grounding: Grounding?
            if let locator, let target = try ActionParser.target(in: object) {
                // Every other field is checked before the locator spends a request on the target.
                object["x"] = .number(0)
                object["y"] = .number(0)
                _ = try ActionParser.decision(from: object)
                switch try await locator.locate(target, in: input.screen) {
                case .notVisible:
                    return .skip(HistoryEntry(action: reply, result: "the target is not on the screen: \(target)"))
                case let .found(x, y, found):
                    object["x"] = .number(Double(x))
                    object["y"] = .number(Double(y))
                    grounding = found
                }
            }
            var decision = try ActionParser.decision(from: object)
            decision.grounding = grounding
            return .act(decision)
        } catch let error as ActionParseError {
            return .skip(HistoryEntry(action: reply, result: "parse error: \(error.message)"))
        } catch let ModelClientError.malformedResponse(why) {
            return .skip(HistoryEntry(action: reply, result: "no usable answer from the locator: \(why)"))
        }
    }
}
