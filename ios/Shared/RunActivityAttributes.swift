import ActivityKit
import AgentKit
import Foundation

/// The Live Activity of one agent run. The app starts it at Run and updates it with each `RunStatus`; the widget
/// extension draws it in the Dynamic Island and on the Lock Screen. Both targets compile this file, and ActivityKit
/// matches the two copies by the type's name.
struct RunActivityAttributes: ActivityAttributes {
    typealias ContentState = RunStatus

    /// The user's goal, cut to one short line.
    var goal: String
    var started: Date
}
