/// What the agent needs from outside the app, and how the user brings it back. A simulator build gets both from the
/// simulator rig (docs/simulator.md).
enum Hint {
    #if targetEnvironment(simulator)
    static let noFrames = "No frames from the rig"
    static let startFrames = "Start the rig on the Mac: make sim-serve."
    static let noBoard = "Rig's board not connected"
    static let connectBoard = "It connects by itself within a second of the rig's start."
    #else
    static let noFrames = "Broadcast not running"
    static let startFrames = "Tap the round button on the Agent tab, then Start Broadcast."
    static let noBoard = "Board not connected"
    static let connectBoard = "Pair it in Settings › Accessibility › Touch › AssistiveTouch › Devices."
    #endif
    /// The board is connected to the app, but the phone does not take its reports. The rig's board is always ready.
    static let boardNotReady = "Board not ready"
    static let readyBoard = "Turn on AssistiveTouch in Settings › Accessibility › Touch."
}
