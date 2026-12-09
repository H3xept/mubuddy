/// A `Decider` over a chat model that chooses each action from the screenshot.
///
/// Without a locator the model points by coordinates: `tap` and `longpress` carry `x`, `y`.
/// With a locator the model points by target: `tap` and `longpress` carry `"target": "<the element>"` and no `x`, `y`,
/// so a model that sends coordinates cannot get past the locator. The decider checks the reply's other fields with
/// the parser of both modes, then locates the target and puts its point into the action. `drag` keeps its
/// coordinates in both modes: it scrolls, and a scroll needs no precision.
///
/// With a locator, `type` may carry a `target` too. The decider then splits the reply into up to three steps, each a
/// step of the loop, so Stop, the run record and the stuck rule see each one: the tap on the element; the text up to
/// its first line break, without asking the chat model; and the rest, which starts with the Return, only once the
/// locator sees the typed text in the element. A tap that lands on another element (a row instead of the field)
/// thus never submits anything. Jev cannot tell whether the cursor is in an element, so the typed text is the proof.
public actor ChatDecider: Decider {
    public let client: ModelClient
    public let locator: (any Locator)?
    private let prompts: PromptBuilder
    /// What the next `decide` sends without a chat request, if the step before it went as planned.
    private var pending: Pending?

    private enum Pending {
        /// The tap on `target` went out; `text` follows.
        case text(String, target: String)
        /// `head` went into `target`; `rest`, which starts with a line break, follows once the screen shows `head`.
        case rest(String, head: String, target: String)
    }

    public init(client: ModelClient, locator: (any Locator)?) {
        self.client = client
        self.locator = locator
        prompts = PromptBuilder(pointing: locator == nil ? .coordinates : .target)
    }

    /// A reply that does not parse, a target that is not visible, and an answer of the chat model or the locator that
    /// holds nothing usable (`ModelClientError.malformedResponse`) are skips. Any other error of either throws.
    public func decide(_ input: StepInput) async throws -> StepDecision {
        // Taken first, so that no path of this step can leave it for a later one.
        let waiting = pending
        pending = nil
        var note: String?
        if let waiting, let locator {
            let wentAsPlanned = switch input.history.last?.outcome {
            case .ok?, .unchanged?: true
            default: false
            }
            switch waiting {
            case let .text(text, target):
                // On the phone a tap on a field that holds the cursor already changes nothing: `.unchanged` counts.
                if wentAsPlanned {
                    let cut = text.firstIndex(where: \.isNewline) ?? text.endIndex
                    let head = String(text[..<cut])
                    if cut < text.endIndex {
                        pending = .rest(String(text[cut...]), head: head, target: target)
                    }
                    return .act(AgentDecision(action: .type(text: head), reason: "Type into \(target)"))
                }
            case let .rest(rest, head, target):
                var shown = false
                if wentAsPlanned {
                    do {
                        shown = try await locator.holds(head, in: target, on: input.screen)
                    } catch ModelClientError.malformedResponse {}
                }
                if shown {
                    return .act(AgentDecision(action: .type(text: rest), reason: "The text shows in \(target)"))
                }
                note = PromptText.restNotSent(target: target, rest: rest)
            }
        }
        return try await ask(input, note: note)
    }

    /// One chat request, and the locator for a target.
    private func ask(_ input: StepInput, note: String?) async throws -> StepDecision {
        let prompt = prompts.build(input, note: note)
        let reply: String
        do {
            reply = try await client.complete(prompt: prompt, jpeg: input.screen.jpeg)
        } catch let ModelClientError.malformedResponse(why) {
            return .skip(HistoryEntry(action: "no reply", result: "no usable answer from the chat model: \(why)"))
        }
        do {
            var object = try ActionParser.firstJSONObject(in: reply)
            guard let locator, let target = try ActionParser.target(in: object) else {
                return .act(try ActionParser.decision(from: object))
            }
            // Every other field is checked before the locator spends a request on the target.
            object["x"] = .number(0)
            object["y"] = .number(0)
            var decision = try ActionParser.decision(from: object)
            switch try await locator.locate(target, in: input.screen) {
            case .notVisible:
                return .skip(HistoryEntry(action: reply, result: "the target is not on the screen: \(target)"))
            case let .found(x, y, grounding):
                switch decision.action {
                case let .type(text):
                    decision.action = .tap(x: x, y: y)
                    pending = .text(text, target: target)
                case let .longpress(_, _, ms):
                    decision.action = .longpress(x: x, y: y, ms: ms)
                default:
                    decision.action = .tap(x: x, y: y)
                }
                decision.grounding = grounding
                return .act(decision)
            }
        } catch let error as ActionParseError {
            return .skip(HistoryEntry(action: reply, result: "parse error: \(error.message)"))
        } catch let ModelClientError.malformedResponse(why) {
            return .skip(HistoryEntry(action: reply, result: "no usable answer from the locator: \(why)"))
        }
    }
}
