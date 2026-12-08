import Foundation

/// The `Decider` of `jevWithPlan`: the chat model writes a plan once, and Jev carries it out.
///
/// The chat model is slow (4 to 10 s a step) and Jev is fast (about 0.4 s) but writes no text. So the chat model
/// writes the plan from the first screenshot: the subgoals in order, each with a check that tells when it is done
/// (`done_when`), the text it types and the app it opens. Each step is then one Jev request on the screenshot: is the
/// user's goal done, is the subgoal done, which operation comes next, and, as `JevLocator` asks it, where the element
/// to tap is. A done subgoal hands over to the next one in the same step. The run is done when the last subgoal is
/// done and Jev sees the user's goal done too. Jev's answer about the goal counts only there: for the goal "add a
/// reminder called Buy bread" it saw the goal done on a list that held "Buy milk".
///
/// A plan stalls when Jev finds no way on, when the element to tap is not visible, after `maxStepsPerSubgoal`
/// actions on one subgoal, or when its last subgoal is done and the goal is not. Then the chat model writes a new plan
/// from the screen now and the history, at most `maxReplans` times per run. When the last plan stalls too, the decider
/// gives up with the stall as the reason.
public actor PlanDecider: Decider {
    public let client: ModelClient
    private let locator: JevLocator
    private let prompts = PromptBuilder()
    /// The subgoals of the current plan; empty before the first plan and after a reply that was no plan.
    private(set) var plan: [Subgoal] = []
    private var index = 0
    /// The actions taken on the current subgoal.
    private var steps = 0
    /// The current subgoal typed its text: typing it again would double it.
    private var typed = false
    private var replans = 0

    /// Jev's `reached` and `done` scores from which the goal or a subgoal counts as done.
    static let minDone = 0.7
    static let maxStepsPerSubgoal = 4
    /// New plans per run after the first one.
    static let maxReplans = 2

    public init(client: ModelClient, jev: JevClient) {
        self.client = client
        locator = JevLocator(client: jev)
    }

    public func decide(_ input: StepInput) async throws -> StepDecision {
        if plan.isEmpty, let decision = try await writePlan(input, note: nil) {
            return decision
        }
        let why: String
        switch try await follow(input) {
        case let .decided(decision): return decision
        case let .stalled(reason): why = reason
        }
        guard replans < Self.maxReplans else { return giveUp(why) }
        replans += 1
        let note = "The plan stalled at \(label): \(why). Write a new plan from the screen now."
        if let decision = try await writePlan(input, note: note) {
            return decision
        }
        switch try await follow(input) {
        case let .decided(decision): return decision
        case let .stalled(reason):
            guard replans < Self.maxReplans else { return giveUp(reason) }
            return .skip(HistoryEntry(action: label, result: "stalled: \(reason)"))
        }
    }

    /// The last plan stalled at the current subgoal because of `why`.
    private func giveUp(_ why: String) -> StepDecision {
        let plans = replans + 1
        return .act(AgentDecision(action: .giveUp(
            reason: "\(plans) plans did not reach the goal; the last one stalled at \(label): \(why)")))
    }

    private enum Outcome {
        case decided(StepDecision)
        case stalled(String)
    }

    /// The current subgoal for the history and the UI, e.g. `subgoal 2 of 4, "Open the General page"`.
    private var label: String {
        "subgoal \(index + 1) of \(plan.count), \(JSONValue.quote(plan[index].goal))"
    }

    /// Asks the chat model for a plan from the screen now. Returns the step's decision when the reply is no plan:
    /// a question for the user (the next step plans again, with the answer in the history), or a skip.
    private func writePlan(_ input: StepInput, note: String?) async throws -> StepDecision? {
        plan = []
        index = 0
        steps = 0
        typed = false
        let prompt = Prompt(
            system: PromptText.planSystem,
            user: PromptText.user(goal: input.goal, history: input.history, limit: prompts.historyLimit, note: note))
        let reply = try await client.complete(prompt: prompt, jpeg: input.screen.jpeg)
        do {
            switch try PlanReply(parsing: reply) {
            case let .plan(subgoals):
                plan = subgoals
                return nil
            case let .question(question):
                return .act(AgentDecision(action: .askUser(question: question)))
            }
        } catch {
            return .skip(HistoryEntry(action: reply, result: "plan error: \(error.message)"))
        }
    }

    /// One Jev request per subgoal on the screenshot, from the current subgoal on, until one is not done.
    private func follow(_ input: StepInput) async throws -> Outcome {
        while true {
            let subgoal = plan[index]
            let operations = PlanOperation.offered(for: subgoal, typed: typed)
            var state = ["goal": input.goal, "check": subgoal.doneWhen]
            state["text"] = subgoal.text
            let answers = try await locator.ask(
                subgoal.goal, in: input.screen, with: PlanOperation.questions(operations), state: state)
            guard let reached = answers.noul("reached"), let done = answers.noul("done"),
                let choice = answers.choice("operation"),
                let chosen = operations.first(where: { $0.option == choice.option })
            else { throw ModelClientError.malformedResponse("no answer to the reached, done or operation question") }

            if done >= Self.minDone {
                guard index + 1 < plan.count else {
                    guard reached >= Self.minDone else { return .stalled("the plan is done, and the goal is not") }
                    return .decided(.act(AgentDecision(
                        action: .done(summary: "The screen shows it done: \(input.goal)"), reason: label)))
                }
                index += 1
                steps = 0
                typed = false
                continue
            }
            guard steps < Self.maxStepsPerSubgoal else { return .stalled("\(steps) actions did not get it done") }

            // A subgoal with an app is the decider's own, whatever Jev chose: it opens the app by name, which works
            // from any screen, then waits for `done_when`. Jev judges by what it sees: it answered "nothing leads
            // there" about half the time when the app's icon was not on the screen, and "go to the home screen" to
            // the blank screen of an app that was still starting, which closed the app.
            if let app = subgoal.app {
                steps += 1
                let action: AgentAction = steps == 1 ? .openApp(name: app) : .wait(ms: 1000)
                return .decided(.act(AgentDecision(action: action, reason: label)))
            }
            var grounding: Grounding?
            let action: AgentAction
            switch chosen {
            case .tap:
                switch try locator.location(of: subgoal.goal, in: answers) {
                case .notVisible: return .stalled("the element to tap is not on the screen")
                case let .found(x, y, found):
                    action = .tap(x: x, y: y)
                    grounding = found
                }
            case let .type(text):
                action = .type(text: text)
                typed = true
            case .scrollDown: action = .swipe(.up)
            case .scrollUp: action = .swipe(.down)
            case .home: action = .home
            case .wait: action = .wait(ms: 1000)
            case .noWay: return .stalled("Jev sees no way to do it from this screen")
            }
            steps += 1
            return .decided(.act(AgentDecision(action: action, reason: label, grounding: grounding)))
        }
    }
}

/// One step of a plan, as the chat model wrote it.
struct Subgoal: Equatable, Sendable {
    /// An instruction, e.g. `Open the General page`. Jev's `task`: the operation and the element to tap serve it.
    var goal: String
    /// What the screen shows once the subgoal is done, e.g. `The General page is on the screen`.
    var doneWhen: String
    /// The text the subgoal types, if it types.
    var text: String?
    /// The app the subgoal opens, if it opens one.
    var app: String?
}

/// What Jev can do next on a subgoal: the options of the `operation` Choice.
enum PlanOperation: Equatable {
    case tap, type(String), scrollDown, scrollUp, home, wait, noWay

    /// The options for `subgoal`, in the order Jev gets them. Jev leans toward the first option of a Choice
    /// (`docs/research/jev-system-one.md`), so `tap` comes first: it is the most common operation, and a wrong tap
    /// costs least, because the `visible` gate of `JevLocator` refuses an element that is not there. The plan's own
    /// text follows, then the moves that change no state, and last `noWay`, which costs a new plan.
    static func offered(for subgoal: Subgoal, typed: Bool) -> [PlanOperation] {
        var options: [PlanOperation] = [.tap]
        if let text = subgoal.text, !typed { options.append(.type(text)) }
        return options + [.scrollDown, .scrollUp, .home, .wait, .noWay]
    }

    /// The `reached`, `done` and `operation` questions. The state holds `goal` (the user's), `task` (the subgoal),
    /// `check` (its `done_when`), and `text` when the subgoal has one.
    static func questions(_ options: [PlanOperation]) -> [String: JevQuestion] {
        [
            "reached": .noul(instructions: "Is `goal` done in the phone screenshot `screen`?"),
            "done": .noul(instructions: "Is `check` true of the phone screenshot `screen`?"),
            "operation": .choice(
                instructions: "Which operation on the phone screenshot `screen` brings the user closer to `task`?",
                options: options.map(\.option)),
        ]
    }

    var option: String {
        switch self {
        case .tap: "tap the element that does `task`"
        case .type: "type `text` into the text field"
        case .scrollDown: "scroll down to show more of the page"
        case .scrollUp: "scroll up to the top of the page"
        case .home: "go to the home screen"
        case .wait: "wait while the screen loads"
        case .noWay: "nothing on this screen leads to `task`"
        }
    }
}

/// The chat model's reply to a plan request.
enum PlanReply: Equatable {
    case plan([Subgoal])
    case question(String)

    /// Why a reply is no plan; `message` goes into the history, which the next plan request shows.
    struct Error: Swift.Error {
        let message: String
    }

    /// Takes the first JSON object of `reply` as `ActionParser` does, so a code fence or prose around it works.
    /// An empty `text` or `app` counts as absent, as models fill every field of the example.
    init(parsing reply: String) throws(Error) {
        let object: [String: JSONValue]
        do {
            object = try ActionParser.firstJSONObject(in: reply)
        } catch {
            throw Error(message: #"no JSON object; reply {"subgoals": [...]} or {"question": "..."}"#)
        }
        if let question = try Self.string("question", in: object) {
            self = .question(question)
            return
        }
        guard case let .array(items)? = object["subgoals"], !items.isEmpty else {
            throw Error(message: #"no "subgoals" list"#)
        }
        var subgoals: [Subgoal] = []
        for (number, item) in zip(1..., items) {
            guard case let .object(fields) = item, let goal = try Self.string("goal", in: fields),
                let doneWhen = try Self.string("done_when", in: fields)
            else { throw Error(message: #"subgoal \#(number) needs "goal" and "done_when""#) }
            let text = try Self.string("text", in: fields, trimming: false)
            if let text, !ActionLimits.textLength.contains(text.count) {
                throw Error(message: "the text of subgoal \(number) is longer than \(ActionLimits.textLength.upperBound)")
            }
            let app = try Self.string("app", in: fields)
            if let app, app.contains(where: \.isNewline) {
                throw Error(message: "the app of subgoal \(number) must be one line")
            }
            subgoals.append(Subgoal(goal: goal, doneWhen: doneWhen, text: text, app: app))
        }
        self = .plan(subgoals)
    }

    /// The string at `key`; nil when it is absent, null or blank.
    private static func string(_ key: String, in object: [String: JSONValue], trimming: Bool = true) throws(Error)
        -> String?
    {
        switch object[key] {
        case nil, .null?: return nil
        case let .string(s)?:
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimming ? trimmed : s
        case let value?: throw Error(message: "\"\(key)\" must be a string, got \(value.kind)")
        }
    }
}
