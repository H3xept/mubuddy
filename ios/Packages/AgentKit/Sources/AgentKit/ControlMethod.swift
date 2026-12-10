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
    /// - Parameter transport: nil sends through a `URLSessionTransport` that adds an `http` event to `trace` per
    ///   attempt.
    /// - Parameter trace: the run's trace; each client of the decider adds its events to it.
    public func makeDecider(
        _ models: ModelSettings, transport: (any HTTPTransport)? = nil, trace: StepTrace? = nil
    ) -> any Decider {
        let transport = transport ?? URLSessionTransport(trace: trace)
        var chat = ModelClient(endpoint: models[.chat], transport: transport)
        chat.trace = trace
        switch self {
        case .model:
            return ChatDecider(client: chat, locator: nil)
        case .modelWithJev:
            return ChatDecider(client: chat, locator: JevLocator(client: jev(models, transport, trace)))
        case .jevWithPlan:
            return PlanDecider(client: chat, jev: jev(models, transport, trace))
        }
    }

    /// What a run log keeps about this method and its models: `method`, the model name of each role it needs, and
    /// the chat options that change the model's time and reply (`chat_effort`, `chat_max_tokens`, `chat_json`;
    /// `default` for an option that the endpoint leaves to the server). Never a key.
    public func runInfo(_ models: ModelSettings) -> [String: String] {
        var info = ["method": rawValue]
        for role in needs {
            info[role.rawValue] = models[role].model
        }
        let chat = models[.chat]
        info["chat_effort"] = chat.reasoningEffort?.rawValue ?? "default"
        info["chat_max_tokens"] = chat.maxTokens.map(String.init) ?? "default"
        info["chat_json"] = String(chat.jsonMode)
        return info
    }

    private func jev(_ models: ModelSettings, _ transport: any HTTPTransport, _ trace: StepTrace?) -> JevClient {
        var client = JevClient(endpoint: models[.jev], transport: transport)
        client.trace = trace
        return client
    }
}
