/// What `open_app` learned about the phone's apps, as a step sees it.
public struct AppList: Equatable, Sendable {
    /// Names that `open_app` found in Spotlight, in this run or an earlier one; oldest first.
    public var installed: [String]
    /// Names that Spotlight did not show as an app in this run.
    public var missing: [String]

    public init(installed: [String] = [], missing: [String] = []) {
        self.installed = installed
        self.missing = missing
    }
}

/// The apps that `open_app` found or did not find. `FramePhone` writes it after each app check, and `AgentLoop`
/// reads it for each step. One instance serves one run: `missing` holds this run only, because the user can install
/// an app between two runs.
///
/// A name is what the model wrote, so it is not the app's exact label. Names compare without case. Only a name of
/// at most `nameLimit` characters is kept, and each list keeps its `countLimit` newest names: both go into every
/// prompt.
public actor KnownApps {
    static let nameLimit = 40
    static let countLimit = 40

    private var installed: [String]
    private var missing: [String] = []
    private let save: (@Sendable ([String]) -> Void)?

    /// - Parameters:
    ///   - installed: the names that earlier runs found.
    ///   - save: gets the installed names after each change, to store them for the next run.
    public init(installed: [String] = [], save: (@Sendable ([String]) -> Void)? = nil) {
        self.installed = Array(installed.filter { $0.count <= Self.nameLimit }.suffix(Self.countLimit))
        self.save = save
    }

    public var list: AppList {
        AppList(installed: installed, missing: missing)
    }

    /// Spotlight showed the app `name`.
    public func found(_ name: String) {
        guard name.count <= Self.nameLimit else { return }
        missing.removeAll { Self.same($0, name) }
        guard !installed.contains(where: { Self.same($0, name) }) else { return }
        installed = Array((installed + [name]).suffix(Self.countLimit))
        save?(installed)
    }

    /// Spotlight showed no app `name`. A name that an earlier run found leaves the installed names: the app is gone.
    public func absent(_ name: String) {
        guard name.count <= Self.nameLimit else { return }
        if installed.contains(where: { Self.same($0, name) }) {
            installed.removeAll { Self.same($0, name) }
            save?(installed)
        }
        guard !missing.contains(where: { Self.same($0, name) }) else { return }
        missing = Array((missing + [name]).suffix(Self.countLimit))
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.lowercased() == b.lowercased()
    }
}

/// What the Spotlight results say about an app.
public enum AppPresence: Sendable, Equatable {
    /// The results show the app, and Return opens it.
    case present
    /// The search is open with the name in its field, and the results show no such app.
    case absent
    /// Anything else: the search is not open, the app is listed below another top hit, or the answer is not clear.
    case unsure
}

/// Tells from a screenshot of Spotlight, taken after `name` was typed, whether the phone has the app.
/// `FramePhone` asks it before it presses Return in `open_app`.
public protocol AppCheck: Sendable {
    func presence(of name: String, in screen: Screenshot) async throws -> AppPresence
}
