/// One finished step of a run.
public struct StepRecord: Sendable, Equatable {
    /// 1-based.
    public var index: Int
    /// What the decider saw.
    public var screen: Screenshot
    /// An `.act` carries its `grounding`.
    public var decision: StepDecision
    /// `ActionResult.text`, the user's answer, the summary of `done`, or the skip entry's result.
    public var result: String
    public var decideSeconds: Double
    public var actSeconds: Double
    /// Where the step's time went: the events that the run's `StepTrace` got since the step before.
    public var trace: [TraceEvent]

    public init(
        index: Int, screen: Screenshot, decision: StepDecision, result: String, decideSeconds: Double,
        actSeconds: Double, trace: [TraceEvent] = []
    ) {
        self.index = index
        self.screen = screen
        self.decision = decision
        self.result = result
        self.decideSeconds = decideSeconds
        self.actSeconds = actSeconds
        self.trace = trace
    }
}

public enum RunEvent: Sendable {
    /// The decider got this screenshot and is choosing.
    case deciding(step: Int, screen: Screenshot)
    case step(StepRecord)
}

public enum StopReason: Sendable, Equatable {
    case cancelled
    case stepLimit(Int)
    case stuck(String)
    case unanswered(question: String)
    /// The model's `give_up`, with its reason.
    case gaveUp(String)
    case phone(String)
    case model(String)

    /// One sentence for the user.
    public var text: String {
        switch self {
        case .cancelled: "Stopped."
        case let .stepLimit(steps): "Stopped after \(steps) steps without reaching the goal."
        case let .stuck(why): "Stuck: \(why)"
        case let .unanswered(question): "No answer to the question: \(question)"
        case let .gaveUp(reason): "Gave up: \(reason)"
        case let .phone(message): "The phone cannot go on: \(message)"
        case let .model(message): "The model cannot go on: \(message)"
        }
    }

    /// A stable name for the run log: `cancelled`, `step_limit`, `stuck`, `unanswered`, `gave_up`, `phone`, `model`.
    public var code: String {
        switch self {
        case .cancelled: "cancelled"
        case .stepLimit: "step_limit"
        case .stuck: "stuck"
        case .unanswered: "unanswered"
        case .gaveUp: "gave_up"
        case .phone: "phone"
        case .model: "model"
        }
    }
}

public enum RunEnd: Sendable, Equatable {
    case done(summary: String)
    case stopped(StopReason)
}

/// The one agent loop: screenshot, decide, act, remember, until the goal is reached or a stop rule ends the run.
/// It never retries an action; the HTTP clients retry their own transient failures.
public struct AgentLoop: Sendable {
    /// How many steps a run may take, skips included. A value below 1 counts as 1.
    public var stepLimit: Int
    /// How many skips in a row, or identical actions in a row that changed nothing, end the run as stuck.
    static let stuckCount = 3
    /// The result of an `ask_user` step that got no answer.
    static let noAnswer = "no answer"

    private let phone: any Phone
    private let decider: any Decider
    private let apps: KnownApps?
    private let trace: StepTrace?

    /// - Parameter apps: what `open_app` found; the phone writes it, and each step shows it to the decider.
    /// - Parameter trace: the run's trace, which the decider's clients and the phone add to; each step drains it.
    public init(
        phone: any Phone, decider: any Decider, stepLimit: Int = 30, apps: KnownApps? = nil, trace: StepTrace? = nil
    ) {
        self.phone = phone
        self.decider = decider
        self.stepLimit = stepLimit
        self.apps = apps
        self.trace = trace
    }

    /// Each step takes a screenshot, emits `.deciding`, asks the decider, acts, adds a `HistoryEntry`, and emits `.step`.
    /// - The decider gets the goal, the screenshot, the history, the run's `RunMemory` and the `AppList` of `apps`,
    ///   read at the start of the step. Every `.act` updates the memory with its `plan` and `note` before it acts.
    /// - `done` ends the run with its summary, `give_up` as `.gaveUp`. `ask_user` calls `ask`: the answer becomes the
    ///   step's result, and nil ends the run as `.unanswered` after a step with the result `no answer`. Every other
    ///   action goes to the phone, and its `HistoryEntry` carries the `ActionResult` as its `outcome`. An action that
    ///   went to the phone is always emitted as a step, also when the phone threw or the task was cancelled while it
    ///   ran (outcome `unknown: ...`); then the run ends.
    /// - The run is stuck after 3 skips in a row, or after 3 identical actions in a row that each left the screen
    ///   unchanged or failed (`wait` does not count). Identical means the same action without its `reason`, `plan`
    ///   and `note`, and the same target for a located tap: a locator can place one target a few units apart.
    /// - A cancelled task ends the run as `.cancelled`, and no action follows: the loop checks before each step,
    ///   after each await, and first after any throw. Otherwise an error of the phone ends it as `.phone`, and an
    ///   error of the decider as `.model`.
    /// - Each `.step` carries the events that `trace` got since the step before: its screenshot, its decision and its
    ///   action. An event that arrives after its step was emitted goes into the next step.
    ///
    /// `ask` gets the question of an `ask_user` action and returns the user's answer, or nil to end the run.
    public func run(
        goal: String, ask: @escaping @Sendable (String) async -> String?,
        onEvent: @escaping @Sendable (RunEvent) async -> Void
    ) async -> RunEnd {
        var history: [HistoryEntry] = []
        var memory = RunMemory()
        var skips = 0
        var unchanged = UnchangedStreak()
        do throws(Stop) {
            for index in 1...max(stepLimit, 1) {
                try checkCancellation()
                let apps = await self.apps?.list ?? AppList()
                let screen = try await attempt(StopReason.phone) { try await phone.screenshot() }
                await onEvent(.deciding(step: index, screen: screen))
                try checkCancellation()

                let decideStart = ContinuousClock.now
                let decision = try await attempt(StopReason.model) {
                    try await decider.decide(
                        StepInput(goal: goal, screen: screen, history: history, memory: memory, apps: apps))
                }
                let decideSeconds = decideStart.duration(to: .now).seconds

                let actStart = ContinuousClock.now
                let result: String
                var end: RunEnd?
                switch decision {
                case let .skip(entry):
                    skips += 1
                    result = entry.result
                    history.append(entry)
                case let .act(chosen):
                    skips = 0
                    memory.update(plan: chosen.plan, note: chosen.note)
                    var outcome: ActionResult?
                    switch chosen.action {
                    case let .done(summary):
                        result = summary
                        end = .done(summary: summary)
                    case let .giveUp(reason):
                        result = reason
                        end = .stopped(.gaveUp(reason))
                    case let .askUser(question):
                        if let answer = await ask(question) {
                            result = PromptText.userAnswered + answer
                        } else {
                            result = Self.noAnswer
                            end = .stopped(.unanswered(question: question))
                        }
                    default:
                        let performed: ActionResult
                        do {
                            performed = try await phone.perform(chosen.action)
                            unchanged.add(chosen, performed)
                        } catch {
                            performed = .unknown(Task.isCancelled ? "the run was stopped" : "\(error)")
                            end = .stopped(.phone(String(describing: error)))
                        }
                        result = performed.text
                        outcome = performed
                    }
                    history.append(HistoryEntry(decision: chosen, result: result, outcome: outcome))
                }
                await onEvent(.step(StepRecord(
                    index: index, screen: screen, decision: decision, result: result, decideSeconds: decideSeconds,
                    actSeconds: actStart.duration(to: .now).seconds, trace: trace?.drain() ?? [])))
                // A cancellation ends the run as `.cancelled`, whatever else the step said.
                try checkCancellation()
                if let end { return end }
                if skips == Self.stuckCount {
                    throw Stop(.stuck("\(skips) steps in a row gave no action. The last one: \(result)"))
                }
                if unchanged.count == Self.stuckCount {
                    throw Stop(.stuck("the same action changed nothing \(unchanged.count) times"))
                }
            }
            return .stopped(.stepLimit(max(stepLimit, 1)))
        } catch {
            return .stopped(error.reason)
        }
    }

    /// Runs `body`, then checks for cancellation. On a throw it checks for cancellation FIRST: a cancelled request
    /// throws `URLError(.cancelled)` or another error, not always `CancellationError`. Any other error ends the run
    /// with `reason`.
    private func attempt<T>(_ reason: (String) -> StopReason, _ body: () async throws -> T) async throws(Stop) -> T {
        let value: T
        do {
            value = try await body()
        } catch {
            try checkCancellation()
            throw Stop(reason(String(describing: error)))
        }
        try checkCancellation()
        return value
    }

    private func checkCancellation() throws(Stop) {
        if Task.isCancelled { throw Stop(.cancelled) }
    }
}

/// Ends a run from anywhere in a step.
private struct Stop: Error {
    let reason: StopReason

    init(_ reason: StopReason) {
        self.reason = reason
    }
}

/// The identical actions in a row that each changed nothing: the screen stayed as it was, or the phone refused the
/// action. An action compares as the history shows it, without its `reason`, so a located tap compares by its
/// target. A `wait` on a still screen is normal, so it neither counts nor breaks the row.
private struct UnchangedStreak {
    private var action: String?
    private(set) var count = 0

    mutating func add(_ decision: AgentDecision, _ outcome: ActionResult) {
        if case .wait = decision.action { return }
        var bare = decision
        bare.reason = nil
        let action = bare.jsonText
        switch outcome {
        case .unchanged, .failed: count = action == self.action ? count + 1 : 1
        case .ok, .unknown: count = 0
        }
        self.action = action
    }
}

private extension Duration {
    var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
