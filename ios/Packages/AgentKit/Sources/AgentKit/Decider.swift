/// What the model wrote down for its own later steps: `plan` and `note` of its replies (docs/protocol.md section 3).
/// `AgentLoop` keeps one per run and shows it to the decider at each step.
public struct RunMemory: Equatable, Sendable {
    static let planLimit = 600
    static let noteLimit = 200
    static let noteCount = 8

    /// The newest plan, at most `planLimit` characters.
    public var plan: String?
    /// The `noteCount` newest notes, oldest first, each at most `noteLimit` characters and each once.
    public var notes: [String]

    public init(plan: String? = nil, notes: [String] = []) {
        self.plan = plan
        self.notes = notes
    }

    /// Takes the `plan` and the `note` of one reply. A nil or blank `plan` keeps the plan that is there; a nil or
    /// blank `note` adds nothing. A longer text is cut, so that a reply cannot fill every later prompt.
    public mutating func update(plan: String?, note: String?) {
        if let plan = plan?.trimmingCharacters(in: .whitespacesAndNewlines), !plan.isEmpty {
            self.plan = String(plan.prefix(Self.planLimit))
        }
        if let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            let cut = String(note.prefix(Self.noteLimit))
            if !notes.contains(cut) {
                notes = Array((notes + [cut]).suffix(Self.noteCount))
            }
        }
    }
}

/// What a `Decider` gets for one step.
public struct StepInput: Sendable {
    public var goal: String
    public var screen: Screenshot
    /// Every earlier step of the run, oldest first.
    public var history: [HistoryEntry]
    /// The plan and the notes that the model's earlier replies left.
    public var memory: RunMemory
    /// The apps that `open_app` found, and those it did not find in this run.
    public var apps: AppList

    public init(
        goal: String, screen: Screenshot, history: [HistoryEntry], memory: RunMemory = RunMemory(),
        apps: AppList = AppList()
    ) {
        self.goal = goal
        self.screen = screen
        self.history = history
        self.memory = memory
        self.apps = apps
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
