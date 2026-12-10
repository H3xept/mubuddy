import Foundation

/// A `Decider` over a chat model that chooses each action from the screenshot.
///
/// Without a locator the model points by coordinates: `tap` and `longpress` carry `x`, `y`.
/// With a locator the model points by target: `tap` and `longpress` carry `"target": "<the element>"` and no `x`, `y`,
/// so a model that sends coordinates cannot get past the locator. The decider checks the whole reply with the parser
/// of its mode, then locates the target and puts its point into the action. `drag` keeps its coordinates in both
/// modes: it scrolls, and a scroll needs no precision.
///
/// With a locator, `type` may carry a `target` too. The decider then splits the reply into up to three steps, each a
/// step of the loop, so Stop, the run record and the stuck rule see each one: the tap on the element; the text up to
/// its first line break, without asking the chat model; and the rest, which starts with the Return, only once the
/// locator sees the typed text in the element. A tap that lands on another element (a row instead of the field)
/// thus never submits anything. Jev cannot tell whether the cursor is in an element, so the typed text is the proof.
///
/// A reply may carry up to three further actions in `then`. Each one is a step of its own, sent without a chat
/// request only while the steps go as the model foresaw them (`resume`); else the chat model decides again in the
/// same `decide` call and hears what was not sent. `find` swipes until the screen reader sees its words.
public actor ChatDecider: Decider {
    public let client: ModelClient
    public let locator: (any Locator)?
    public let reader: any ScreenReader
    private let prompts: PromptBuilder
    /// What the last reply left to send. Taken at the start of each `decide`, so that no path of a step can leave it
    /// for a later one.
    private var work: Work?

    /// The rest of a reply.
    private struct Work {
        /// The action in progress, which goes on before any entry of `queue`.
        var compound: Compound?
        /// The entries of `then` that are not sent yet, in order.
        var queue: [ActionParser.Planned]
        /// The screenshot that the model saw when it wrote the reply: the only screen its coordinates point at.
        var screen: Data

        var isEmpty: Bool { compound == nil && queue.isEmpty }
    }

    private enum Compound {
        /// The tap on `target` went out; `text` follows.
        case text(String, target: String)
        /// `head` went into `target`; `rest`, which starts with a line break, follows once the screen shows `head`.
        case rest(String, head: String, target: String)
        /// A `find` that swiped `swipes` times; `before` is the screenshot from before the last swipe.
        case find(words: String, direction: SwipeDirection, swipes: Int, before: Data)
    }

    /// What one part of a step decided: a decision, or a chat request with a note on what the decider did.
    private enum Next {
        case decision(StepDecision)
        case ask(note: String)
    }

    public init(client: ModelClient, locator: (any Locator)?, reader: any ScreenReader = VisionScreenReader()) {
        self.client = client
        self.locator = locator
        self.reader = reader
        prompts = PromptBuilder(pointing: locator == nil ? .coordinates : .target)
    }

    /// A reply that does not parse, a target that is not visible, and an answer of the chat model or the locator that
    /// holds nothing usable (`ModelClientError.malformedResponse`) are skips. Any other error of either throws.
    public func decide(_ input: StepInput) async throws -> StepDecision {
        let waiting = work
        work = nil
        guard let waiting else { return try await ask(input, note: nil) }
        switch try await resume(waiting, input) {
        case let .decision(decision): return decision
        case let .ask(note): return try await ask(input, note: note)
        }
    }

    // MARK: The rest of a reply

    /// Steps 1 and 2 of a `decide` with work left: the compound in progress goes on or ends; else the next entry goes
    /// out when the step before ended `.ok`. Anything that does not go as planned drops the whole rest.
    private func resume(_ work: Work, _ input: StepInput) async throws -> Next {
        var work = work
        let outcome = input.history.last?.outcome
        switch work.compound {
        case let .text(text, target)?:
            // On the phone a tap on a field that holds the cursor already changes nothing: `.unchanged` counts.
            guard outcome == .ok || outcome == .unchanged else {
                let unsent = compactJSON(["action": "type", "target": target, "text": text])
                return .ask(note: PromptText.dropped([unsent] + work.queue.map(\.jsonText), because: .stepNotOk))
            }
            let cut = text.firstIndex(where: \.isNewline) ?? text.endIndex
            let head = String(text[..<cut])
            work.compound = cut < text.endIndex ? .rest(String(text[cut...]), head: head, target: target) : nil
            keep(work)
            return .decision(.act(AgentDecision(action: .type(text: head), reason: "Type into \(target)")))
        case let .rest(rest, head, target)?:
            var shown = false
            if outcome == .ok || outcome == .unchanged, let locator {
                do {
                    shown = try await locator.holds(head, in: target, on: input.screen)
                } catch ModelClientError.malformedResponse {}
            }
            guard shown else {
                return .ask(note: PromptText.dropped(
                    work.queue.map(\.jsonText), because: .textCheck,
                    after: PromptText.restNotSent(target: target, rest: rest)))
            }
            work.compound = nil
            keep(work)
            return .decision(.act(AgentDecision(action: .type(text: rest), reason: "The text shows in \(target)")))
        case let .find(words, direction, swipes, before)?:
            guard outcome == .ok else {
                return Self.findEnded(words, swipes, "the swipe ended with \"\(outcome?.text ?? "no result")\"", work)
            }
            return try await look(for: words, direction, swipes: swipes, before: before, work, input)
        case nil:
            guard outcome == .ok else {
                return .ask(note: PromptText.dropped(work.queue.map(\.jsonText), because: .stepNotOk))
            }
            return try await send(work, input)
        }
    }

    /// Sends the next entry of `work.queue`; the step before ended `.ok`. An entry with coordinates goes out only on
    /// the screen that the model saw, and an entry with a target only when the locator finds it on this screenshot.
    private func send(_ work: Work, _ input: StepInput) async throws -> Next {
        var work = work
        let entry = work.queue.removeFirst()
        let unsent = ([entry] + work.queue).map(\.jsonText)
        if let target = entry.target, let locator {
            let location: Location
            do {
                location = try await locator.locate(target, in: input.screen)
            } catch let ModelClientError.malformedResponse(why) {
                return .ask(note: PromptText.dropped(unsent, because: .noLocation(target, why: why)))
            }
            guard case let .found(x, y, grounding) = location else {
                return .ask(note: PromptText.dropped(unsent, because: .notVisible(target)))
            }
            let decision = place(entry.decision, x: x, y: y, grounding: grounding, target: target, &work)
            keep(work)
            return .decision(.act(decision))
        }
        switch entry.decision.action {
        case .tap, .longpress, .drag:
            guard Self.sameScreen(work.screen, input.screen.jpeg) else {
                return .ask(note: PromptText.dropped(unsent, because: .screenChanged))
            }
        case let .find(words, direction):
            return try await look(for: words, direction, swipes: 0, before: input.screen.jpeg, work, input)
        default:
            break
        }
        keep(work)
        return .decision(.act(entry.decision))
    }

    /// One step of a `find`: reads the screen for `words`. Shown: the next entry goes on in the same step, because
    /// no step ran since the last check. Not shown: one more swipe, unless the list ended, the swipes ran out, or the
    /// screen cannot be read.
    private func look(
        for words: String, _ direction: SwipeDirection, swipes: Int, before: Data, _ work: Work, _ input: StepInput
    ) async throws -> Next {
        var work = work
        work.compound = nil
        let shown: Bool
        do {
            shown = try await reader.lines(in: input.screen).contains { Self.line($0.text, shows: words) }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return Self.findEnded(words, swipes, "the screen could not be read (\(error))", work)
        }
        if shown {
            guard !work.queue.isEmpty else { return .ask(note: PromptText.findShown(words, swipes: swipes)) }
            return try await send(work, input)
        }
        if swipes > 0, Self.sameScreen(before, input.screen.jpeg) {
            let why = "the screen stayed the same after the last swipe, so the list ends there"
            return Self.findEnded(words, swipes, why, work)
        }
        guard swipes < ActionLimits.findSwipes else {
            return Self.findEnded(words, swipes, "one find takes at most \(ActionLimits.findSwipes) swipes", work)
        }
        work.compound = .find(words: words, direction: direction, swipes: swipes + 1, before: input.screen.jpeg)
        keep(work)
        let title = AgentDecision(action: .find(text: words, direction: direction)).title
        return .decision(.act(AgentDecision(action: .swipe(direction), reason: title)))
    }

    /// The chat request after a `find` that ended without its words; nothing of `work.queue` goes out.
    private static func findEnded(_ words: String, _ swipes: Int, _ why: String, _ work: Work) -> Next {
        .ask(note: PromptText.dropped(
            work.queue.map(\.jsonText), because: .findEnded,
            after: PromptText.findEnded(words, swipes: swipes, why: why)))
    }

    /// Keeps `work` for the next `decide`, when anything is left.
    private func keep(_ work: Work) {
        self.work = work.isEmpty ? nil : work
    }

    /// The decision for a located `tap`, `longpress` or `type`. A `type` becomes the tap on its field and starts the
    /// compound that types the text.
    private func place(
        _ decision: AgentDecision, x: Int, y: Int, grounding: Grounding, target: String, _ work: inout Work
    ) -> AgentDecision {
        var decision = decision
        switch decision.action {
        case let .type(text):
            decision.action = .tap(x: x, y: y)
            work.compound = .text(text, target: target)
        case let .longpress(_, _, ms):
            decision.action = .longpress(x: x, y: y, ms: ms)
        default:
            decision.action = .tap(x: x, y: y)
        }
        decision.grounding = grounding
        return decision
    }

    /// Whether two screenshots show the same screen. Equal bytes need no decoding.
    static func sameScreen(_ a: Data, _ b: Data) -> Bool {
        a == b || SameScreen.holds(a, b)
    }

    /// Whether a line of the screen shows `words`: the same words in the same order, as whole words, without case,
    /// diacritics, or punctuation between them. A longer line counts: the model judges the screen after it.
    static func line(_ line: String, shows words: String) -> Bool {
        func tokens(_ text: String) -> [Substring] {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .split { !$0.isLetter && !$0.isNumber }
        }
        let wanted = tokens(words), seen = tokens(line)
        guard !wanted.isEmpty else {
            // Words without a letter or a digit, such as "→": compare the text with its whitespace runs as one space.
            func spaced(_ text: String) -> String {
                text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
            return spaced(line).contains(spaced(words))
        }
        guard seen.count >= wanted.count else { return false }
        return (0...(seen.count - wanted.count)).contains { seen[$0..<($0 + wanted.count)].elementsEqual(wanted) }
    }

    // MARK: A new reply

    /// One chat request, the checks of the whole reply, and its first action: the locator for a target, the
    /// compound of a `type` with target or a `find`. The entries of `then` wait for the next steps. The reply's
    /// `plan` and `note` go with the first decision that this step returns.
    private func ask(_ input: StepInput, note: String?) async throws -> StepDecision {
        let prompt = prompts.build(input, note: note)
        let reply: String
        do {
            reply = try await client.complete(prompt: prompt, jpeg: input.screen.jpeg)
        } catch let ModelClientError.malformedResponse(why) {
            return .skip(HistoryEntry(action: "no reply", result: "no usable answer from the chat model: \(why)"))
        }
        do {
            let parsed = try ActionParser.reply(reply, pointing: prompts.pointing)
            var work = Work(queue: parsed.then, screen: input.screen.jpeg)
            var decision = parsed.first.decision
            if let target = parsed.first.target, let locator {
                switch try await locator.locate(target, in: input.screen) {
                case .notVisible:
                    return .skip(HistoryEntry(action: reply, result: "the target is not on the screen: \(target)"))
                case let .found(x, y, grounding):
                    decision = place(decision, x: x, y: y, grounding: grounding, target: target, &work)
                }
            } else if case let .find(words, direction) = decision.action {
                switch try await look(for: words, direction, swipes: 0, before: input.screen.jpeg, work, input) {
                case var .decision(.act(next)):
                    next.plan = decision.plan
                    next.note = decision.note
                    return .act(next)
                case let .decision(skip):
                    return skip
                case let .ask(note):
                    // A second chat request in one step would leave this reply out of the history: the note is a skip.
                    return .skip(HistoryEntry(action: reply, result: note))
                }
            }
            keep(work)
            return .act(decision)
        } catch let error as ActionParseError {
            return .skip(HistoryEntry(action: reply, result: "parse error: \(error.message)"))
        } catch let ModelClientError.malformedResponse(why) {
            return .skip(HistoryEntry(action: reply, result: "no usable answer from the locator: \(why)"))
        }
    }
}
