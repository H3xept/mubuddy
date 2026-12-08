/// How the agent turns a screenshot into an action. Each case is one `Decider` adapter;
/// the loop, the phone and the settings screen need no change for a new one.
public enum ControlMethod: String, CaseIterable, Codable, Sendable, Identifiable {
    /// The chat model chooses the action and gives the tap point as coordinates.
    case model
    /// The chat model chooses the action and describes the element; Jev finds the element on the screenshot.
    case modelWithJev

    public static let `default` = ControlMethod.modelWithJev

    public var id: Self { self }

    public var title: String {
        switch self {
        case .model: "Model alone"
        case .modelWithJev: "Model + Jev"
        }
    }

    /// One line for the settings screen.
    public var summary: String {
        switch self {
        case .model: "The chat model chooses each action and where to tap."
        case .modelWithJev: "The chat model chooses each action. Jev finds where to tap."
        }
    }

    /// The models this method calls, in the order the settings screen shows them.
    public var needs: [ModelRole] {
        switch self {
        case .model: [.chat]
        case .modelWithJev: [.chat, .jev]
        }
    }
}
