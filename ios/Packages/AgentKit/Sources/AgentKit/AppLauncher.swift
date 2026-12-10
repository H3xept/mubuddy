/// How an `AppLauncher` ended.
public enum AppLaunch: String, Sendable, Equatable {
    /// iOS opened the app.
    case opened
    /// Nothing was opened: the launcher knows no way to open the name, it cannot open anything now, or iOS said no.
    /// Spotlight is the way then.
    case refused
    /// iOS gave no answer in time, so the app may open later. A search in Spotlight now could type into that app.
    case unresolved
}

/// Opens an app without the board, from the app that runs the agent. `FramePhone` asks it first in `open_app`:
/// Spotlight costs a `home`, a search and a check of its results, and a launcher costs one call. The app supplies
/// the real one; the simulator rig has none, because there the agent does not run on the phone it drives.
public protocol AppLauncher: Sendable {
    /// Whether the app that runs the agent is in front of the phone. `FramePhone` then sends no board command
    /// except those of `home` and `open_app`: a tap would land on the agent's own screen, on its Stop button too.
    func ownAppInFront() async -> Bool

    /// Opens the app `name`, as the model wrote it.
    func launch(_ name: String) async -> AppLaunch
}
