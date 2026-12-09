/// The two prompt texts for one model call. `system` is the same every step; `user` carries the goal, what the run
/// knows (the model's plan and notes, the apps that `open_app` found) and the recent steps, and goes next to the
/// screenshot.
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
    /// How the action ended on the phone; nil for a step that sent nothing to the phone (a skip, `ask_user`).
    /// A decider reads it where the text of `result` would be a guess.
    public var outcome: ActionResult?

    public init(action: String, result: String, outcome: ActionResult? = nil) {
        self.action = action
        self.result = result
        self.outcome = outcome
    }

    public init(decision: AgentDecision, result: String, outcome: ActionResult? = nil) {
        self.init(action: decision.jsonText, result: result, outcome: outcome)
    }
}

/// How the model points at the element of a `tap` or `longpress`.
public enum Pointing: Sendable {
    /// `x`, `y` from 0 to 1000 on the screenshot.
    case coordinates
    /// `target`: a sentence that a `Locator` turns into a point.
    case target
}

/// Builds the prompt for each step from the step's input: the goal, the run memory, the app list and the history.
public struct PromptBuilder: Sendable {
    public var pointing: Pointing

    public init(pointing: Pointing = .coordinates) {
        self.pointing = pointing
    }

    /// `note`, when given, tells the model what the decider did on its own since the last reply.
    public func build(_ input: StepInput, note: String? = nil) -> Prompt {
        Prompt(
            system: pointing == .coordinates ? PromptText.coordinatesSystem : PromptText.targetSystem,
            user: PromptText.user(
                goal: input.goal, history: input.history, memory: input.memory, apps: input.apps, note: note))
    }
}
