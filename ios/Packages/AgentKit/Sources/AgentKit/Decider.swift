/// What a `Decider` gets for one step.
public struct StepInput: Sendable {
    public var goal: String
    public var screen: Screenshot
    /// Every earlier step of the run, oldest first.
    public var history: [HistoryEntry]

    public init(goal: String, screen: Screenshot, history: [HistoryEntry]) {
        self.goal = goal
        self.screen = screen
        self.history = history
    }
}

public enum StepDecision: Sendable, Equatable {
    case act(AgentDecision)
    /// No action this step; the entry tells the next step why (a reply that did not parse, a target that is not on the screen).
    case skip(HistoryEntry)
}

/// Turns one step into one decision. Each `ControlMethod` is one adapter; `AgentLoop` does the rest.
public protocol Decider: Sendable {
    /// One instance serves one run, so an adapter may keep state (an actor).
    /// Throws only when the run cannot go on (model server unreachable, bad key). A bad reply is a `.skip`.
    func decide(_ input: StepInput) async throws -> StepDecision
}
