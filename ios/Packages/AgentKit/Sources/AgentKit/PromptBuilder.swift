/// The two prompt texts for one model call. `system` is the same every step;
/// `user` carries the goal and the recent steps and goes next to the screenshot.
public struct Prompt: Equatable, Sendable {
    public var system: String
    public var user: String

    public init(system: String, user: String) {
        self.system = system
        self.user = user
    }
}

/// One earlier step as the model sees it: what was asked and what happened.
public struct HistoryEntry: Equatable, Sendable {
    /// The action, usually `AgentDecision.jsonText`; for a reply that failed to parse, the raw reply.
    public var action: String
    /// The outcome, e.g. `ok`, a board error such as `err not ready: ...`, or a parse error message.
    public var result: String

    public init(action: String, result: String) {
        self.action = action
        self.result = result
    }

    public init(decision: AgentDecision, result: String) {
        self.init(action: decision.jsonText, result: result)
    }
}

/// How the model points at the element of a `tap` or `longpress`.
public enum Pointing: Sendable {
    /// `x`, `y` from 0 to 1000 on the screenshot.
    case coordinates
    /// `target`: a sentence that a `Locator` turns into a point.
    case target
}

/// Builds the prompt for each step from the goal and the run history.
public struct PromptBuilder: Sendable {
    public var pointing: Pointing
    /// How many of the most recent steps the prompt lists.
    public var historyLimit: Int

    public init(pointing: Pointing = .coordinates, historyLimit: Int = 8) {
        self.pointing = pointing
        self.historyLimit = historyLimit
    }

    public func build(goal: String, history: [HistoryEntry]) -> Prompt {
        Prompt(
            system: pointing == .coordinates ? PromptText.coordinatesSystem : PromptText.targetSystem,
            user: PromptText.user(goal: goal, history: history, limit: historyLimit))
    }
}
