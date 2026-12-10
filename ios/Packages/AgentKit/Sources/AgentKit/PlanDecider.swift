import Foundation

/// The `Decider` of `jevWithPlan`: the chat model writes a plan, and Jev carries it out.
///
/// The chat model is slow (4 to 10 s a step) and Jev is fast (about 0.4 s) but writes no text. So the chat model
/// writes the plan from the first screenshot: the subgoals in order, each with a check that tells when it is done
/// (`done_when`), the text it types and the app it opens. Each step is then one Jev request on the screenshot: is the
/// subgoal done, which operation comes next, and, as `JevLocator` asks it, where the element to tap is. A done
/// subgoal hands over to the next one in the same step.
///
/// A plan ends when its last subgoal is done, when Jev finds no way on, when the element to tap is not visible, when
/// the `open_app` of a subgoal failed (Spotlight shows no such app), or after `maxStepsPerSubgoal` actions on one
/// subgoal. Then the chat model gets the screen now and the history, and replies that the goal is reached, or writes
/// a new plan, or gives up. It, not Jev, judges the goal: for "add a reminder called Buy bread" Jev saw the goal done
/// on a list that held "Buy milk", and not done after it was. A run has at most `1 + maxReplans` plans: the decider
/// gives up when the chat model writes one more.
///
/// An answer of either model that holds nothing usable (`ModelClientError.malformedResponse`) is a skip.
/// The decider holds a `JevLocator` rather than any `Locator`, because it adds its own questions to the request that
/// locates the element.
public actor PlanDecider: Decider {
    public let client: ModelClient
    private let locator: JevLocator
    /// The subgoals of the current plan; empty before the first plan and after a reply that was no plan.
    private(set) var plan: [Subgoal] = []
    private var index = 0
    /// The actions taken on the current subgoal.
    private var steps = 0
    /// The current subgoal typed its text: typing it again would double it.
    private var typed = false
    /// The plans written in this run.
    private var plans = 0

    /// Jev's `done` score from which a subgoal counts as done.
    static let minDone = 0.7
    static let maxStepsPerSubgoal = 4
    /// New plans per run after the first one.
    static let maxReplans = 2
    /// The `check` of a subgoal that opened its app. It does not exclude a search: Jev took Google's result page in
    /// Safari for one.
    static let appLoaded = "The screen shows a page of an app with its content: it is not blank, and it is not the "
        + "home screen with its app icons"

    public init(client: ModelClient, jev: JevClient) {
        self.client = client
        locator = JevLocator(client: jev)
    }

    public func decide(_ input: StepInput) async throws -> StepDecision {
        do {
            return try await step(input)
        } catch let ModelClientError.malformedResponse(why) {
            // `writePlan` empties the plan before it asks the chat model: an empty plan means the chat model answered.
            if plan.isEmpty {
                return .skip(HistoryEntry(action: "no reply", result: "no usable answer from the chat model: \(why)"))
            }
            return .skip(HistoryEntry(action: label, result: "no usable answer from Jev: \(why)"))
        }
    }

    private func step(_ input: StepInput) async throws -> StepDecision {
        var ended: String?
        if !plan.isEmpty {
            switch try await follow(input) {
            case let .decided(decision): return decision
            case let .ended(why): ended = "\(label): \(why)"
            }
        }
        if let decision = try await writePlan(input, after: ended) {
            return decision
        }
        // A new plan that ends on the screen it was written from is a skip, so that one step asks the chat model
        // once. The loop stops a run whose steps keep skipping.
        switch try await follow(input) {
        case let .decided(decision): return decision
        case let .ended(why): return .skip(HistoryEntry(action: label, result: "stalled: \(why)"))
        }
    }

    private enum Outcome {
        case decided(StepDecision)
        /// The plan ended at the current subgoal, and why.
        case ended(String)
    }

    /// The current subgoal for the history and the UI, e.g. `subgoal 2 of 4, "Open the General page"`.
    private var label: String {
        "subgoal \(index + 1) of \(plan.count), \(JSONValue.quote(plan[index].goal))"
    }

    /// Asks the chat model what comes next from the screen now. `ended` tells where and why the plan before ended; it
    /// is nil for the first plan. Returns nil when the reply is a plan to follow. Else returns the step's decision:
    /// the goal is reached, a question for the user (the next step plans again, with the answer in the history),
    /// giving up, or a skip.
    private func writePlan(_ input: StepInput, after ended: String?) async throws -> StepDecision? {
        plan = []
        index = 0
        steps = 0
        typed = false
        let note = ended.map { "The plan ended at \($0). \(PromptText.planEnded)" }
        let prompt = Prompt(
            system: PromptText.planSystem,
            user: PromptText.user(goal: input.goal, history: input.history, note: note))
        let reply = try await client.complete(prompt: prompt, jpeg: input.screen.jpeg)
        let action: AgentAction
        do {
            switch try PlanReply(parsing: reply) {
            case let .plan(subgoals):
                if plans <= Self.maxReplans {
                    plans += 1
                    plan = subgoals
                    return nil
                }
                let last = ended.map { "; the last one ended at \($0)" } ?? ""
                action = .giveUp(reason: "\(plans) plans did not reach the goal\(last)")
            case let .done(summary): action = .done(summary: summary)
            case let .question(question): action = .askUser(question: question)
            case let .giveUp(reason): action = .giveUp(reason: reason)
            }
        } catch {
            return .skip(HistoryEntry(action: reply, result: "plan error: \(error.message)"))
        }
        return .act(AgentDecision(action: action))
    }

    /// One Jev request per subgoal on the screenshot, from the current subgoal on, until one is not done.
    private func follow(_ input: StepInput) async throws -> Outcome {
        // The phone refused this subgoal's `open_app` (Spotlight shows no such app): waiting cannot open it.
        if plan[index].app != nil, steps > 0, let last = input.history.last, case .failed = last.outcome {
            return .ended(last.result)
        }
        while true {
            let subgoal = plan[index]
            let operations = PlanOperation.offered(for: subgoal, typed: typed)
            // An app that was opened resumes on the page the user left, which `done_when` cannot know: Jev waited 3
            // times for the app's first page. Nor can Jev name the app in front from a page without its name. So
            // after the open, the subgoal is done once an app's page has loaded, whichever it is; the next subgoal
            // or the chat model finds out when it is the wrong one.
            let opened = subgoal.app != nil && steps > 0
            var state = ["check": opened ? Self.appLoaded : subgoal.doneWhen]
            state["text"] = subgoal.text
            let answers = try await locator.ask(
                subgoal.goal, in: input.screen, with: PlanOperation.questions(operations), state: state, op: "plan")
            guard let done = answers.noul("done"), let choice = answers.choice("operation"),
                let chosen = operations.first(where: { $0.option == choice })
            else { throw ModelClientError.malformedResponse("no answer to the done or operation question") }

            if done >= Self.minDone {
                guard index + 1 < plan.count else { return .ended("every subgoal is done") }
                index += 1
                steps = 0
                typed = false
                continue
            }
            guard steps < Self.maxStepsPerSubgoal else { return .ended("\(steps) actions did not get it done") }

            // A subgoal with an app is the decider's own, whatever Jev chose: it opens the app by name, which works
            // from any screen, then waits until the app is in front. Jev judges by what it sees: it answered "nothing
            // leads there" about half the time when the app's icon was not on the screen, and "go to the home screen"
            // to the blank screen of an app that was still starting, which closed the app.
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
                case .notVisible: return .ended("the element to tap is not on the screen")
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
            case .noWay: return .ended("Jev sees no way to do it from this screen")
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

    /// The `done` and `operation` questions. The state holds `task` (the subgoal), `check` (its `done_when`), and
    /// `text` when the subgoal has one.
    static func questions(_ options: [PlanOperation]) -> [String: JevQuestion] {
        [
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
    /// The screen shows the goal reached; the summary for the user.
    case done(String)
    case question(String)
    case giveUp(String)

    /// Why a reply is no plan; `message` goes into the history, which the next plan request shows.
    struct Error: Swift.Error {
        let message: String
    }

    /// Takes the first JSON object of `reply` as `ActionParser` does, so a code fence or prose around it works, and
    /// checks each field with `ActionParser`'s rules: `text` as the text of `type`, `app` as the name of `open_app`.
    init(parsing reply: String) throws(Error) {
        let object: [String: JSONValue]
        do {
            object = try ActionParser.firstJSONObject(in: reply)
        } catch {
            throw Error(message: #"no JSON object; reply {"subgoals": [...]}, {"done": "..."}, {"question": "..."} "#
                + #"or {"give_up": "..."}"#)
        }
        if let summary = try Self.field("done", in: object) {
            self = .done(summary)
            return
        }
        if let question = try Self.field("question", in: object) {
            self = .question(question)
            return
        }
        if let reason = try Self.field("give_up", in: object) {
            self = .giveUp(reason)
            return
        }
        guard case let .array(items)? = object["subgoals"], !items.isEmpty else {
            throw Error(message: #"no "subgoals" list"#)
        }
        var subgoals: [Subgoal] = []
        for (number, item) in zip(1..., items) {
            let context = "subgoal \(number): "
            guard case let .object(fields) = item, let goal = try Self.field("goal", in: fields, context: context),
                let doneWhen = try Self.field("done_when", in: fields, context: context)
            else { throw Error(message: #"subgoal \#(number) needs "goal" and "done_when""#) }
            let text = try Self.field("text", in: fields, context: context, ActionParser.Fields.text)
            let app = try Self.field("app", in: fields, context: context, ActionParser.Fields.singleLine)
            subgoals.append(Subgoal(goal: goal, doneWhen: doneWhen, text: text, app: app))
        }
        self = .plan(subgoals)
    }

    /// The field `key` of `object` as `check` returns it; by default a non-empty string without surrounding
    /// whitespace. Nil when the field is absent, null or empty: models fill every field of the example. A field that
    /// fails its check is an error whose message starts with `context`.
    private static func field(
        _ key: String, in object: [String: JSONValue], context: String = "",
        _ check: (ActionParser.Fields) -> (String) throws(ActionParseError) -> String = ActionParser.Fields.nonEmpty
    ) throws(Error) -> String? {
        switch object[key] {
        case nil, .null?, .string("")?: return nil
        default: break
        }
        do {
            return try check(ActionParser.Fields(object: object, action: "plan"))(key)
        } catch {
            throw Error(message: context + error.message)
        }
    }
}
