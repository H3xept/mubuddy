/// How the agent turns a screenshot into an action. Each case is one `Decider` adapter;
/// the loop, the phone and the settings screen need no change for a new one.
public enum ControlMethod: String, CaseIterable, Codable, Sendable, Identifiable {
    /// The chat model chooses the action and gives the tap point as coordinates.
    case model
    /// The chat model chooses the action and describes the element; Jev finds the element on the screenshot.
    case modelWithJev
    /// The chat model writes a plan once; Jev chooses each action and finds the element. Experimental.
    case jevWithPlan

    public static let `default` = ControlMethod.modelWithJev

    public var id: Self { self }

    public var title: String {
        switch self {
        case .model: "Model alone"
        case .modelWithJev: "Model + Jev"
        case .jevWithPlan: "Jev with a plan"
        }
    }

    /// One line for the settings screen.
    public var summary: String {
        switch self {
        case .model: "The chat model chooses each action and where to tap."
        case .modelWithJev: "The chat model chooses each action. Jev finds where to tap."
        case .jevWithPlan: "Experimental. The chat model writes a plan once; Jev carries it out, fast."
        }
    }

    /// The models this method calls, in the order the settings screen shows them.
    public var needs: [ModelRole] {
        switch self {
        case .model: [.chat]
        case .modelWithJev, .jevWithPlan: [.chat, .jev]
        }
    }
}

extension ControlMethod {
    /// The `Decider` of this method over the endpoints in `models`. Make one per run.
    public func makeDecider(_ models: ModelSettings, transport: any HTTPTransport = URLSessionTransport()) -> any Decider {
        let chat = ModelClient(endpoint: models[.chat], transport: transport)
        switch self {
        case .model:
            return ChatDecider(client: chat, locator: nil)
        case .modelWithJev:
            return ChatDecider(
                client: chat, locator: JevLocator(client: JevClient(endpoint: models[.jev], transport: transport)))
        case .jevWithPlan:
            return PlanDecider(client: chat, jev: JevClient(endpoint: models[.jev], transport: transport))
        }
    }

    /// The check that `FramePhone` asks in `open_app`, or nil for a method without Jev: the chat model would take
    /// seconds where Jev takes a third of one. Set it as the phone's `appCheck`.
    public func makeAppCheck(_ models: ModelSettings, transport: any HTTPTransport = URLSessionTransport())
        -> (any AppCheck)?
    {
        switch self {
        case .model: nil
        case .modelWithJev, .jevWithPlan: JevAppCheck(client: JevClient(endpoint: models[.jev], transport: transport))
        }
    }
}
