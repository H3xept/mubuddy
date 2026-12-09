import FrameKit

/// The `Phone` whose screen a frame server shows: the broadcast extension's on the phone, the simulator rig's on a
/// simulator. It runs the steps that `ActionPlanner` makes of an action through an executor, the one part that
/// differs between the two: the app's sends board commands, the rig's runs them on the simulator.
public struct FramePhone: Phone {
    /// Runs one step and tells how it ended; `.ok` when it ran. Throws `PhoneError` when no later action can work
    /// either, for example when the board is not connected.
    public typealias Executor = @Sendable (PlanStep) async throws -> ActionResult

    /// The wait after an action. A frame shows a change 0.1 to 0.6 s after the board's reply (docs/simulator.md),
    /// and during an animation frames arrive 0.2 s apart, the interval of the default 5 fps cap. An app that loads
    /// pauses longer: Settings on the rig sent its launch in bursts 0.8 s apart. A quiet time of 1 s waits out such a
    /// pause, so the model sees the loaded screen and Jev does not locate on a layout that is about to shift. The
    /// bound of 3 s is 5 times the latest first frame and ends the wait during a video or a spinner; it is also what an
    /// action that changed nothing costs.
    static let settleBound = Duration.seconds(3)
    static let settleQuiet = Duration.seconds(1)
    /// The wait of the check after a `home`. On the iPhone 16, Safari left the screen 0.78 to 0.90 s after the board's
    /// reply (docs/spikes.md), so the bound of 1.5 s covers the swipe's animation, and the Home Screen does not load
    /// in bursts as an app does: a quiet time of 0.5 s, 2.5 frame intervals at the 5 fps cap, ends the animation.
    /// Twice the bound is what a `home` on the Home Screen costs.
    static let homeBound = Duration.milliseconds(1500)
    static let homeQuiet = Duration.milliseconds(500)
    /// How long `screenshot()` waits for a first frame: a capture's first frame arrives a moment after its start.
    static let firstFrameWait = Duration.seconds(5)
    /// The pause in `open_app` between the typed name and the frame that the app check reads. On the simulator the
    /// result list stopped changing 0.19 to 0.67 s after the last character. A settle wait cannot find that moment:
    /// when the app is missing, the screen does not go quiet, because the cursor blinks.
    static let resultsPause = PlanStep.pause(milliseconds: 1000)

    private let frames: FrameClient
    private let noFrames: String
    private let execute: Executor
    private let settleBound: Duration
    private let settleQuiet: Duration
    private let homeBound: Duration
    private let homeQuiet: Duration

    /// Asked in `open_app` whether Spotlight shows the app, before Return opens it. Nil: `open_app` runs the steps of
    /// `ActionPlanner.steps(for:)` without looking.
    public var appCheck: (any AppCheck)?
    /// Gets what the app check found. Nil: nothing is recorded.
    public var apps: KnownApps?

    /// - Parameters:
    ///   - noFrames: the text of the `PhoneError` when the frame server does not answer or has no frame. The user
    ///     reads it, so it says how to bring the frames back.
    ///   - execute: runs each step of an action, in order.
    public init(frames: FrameClient, noFrames: String, execute: @escaping Executor) {
        self.init(frames: frames, noFrames: noFrames, settleBound: Self.settleBound, settleQuiet: Self.settleQuiet,
                  homeBound: Self.homeBound, homeQuiet: Self.homeQuiet, execute: execute)
    }

    /// Shorter waits keep the tests fast.
    init(frames: FrameClient, noFrames: String, settleBound: Duration, settleQuiet: Duration, homeBound: Duration,
         homeQuiet: Duration, execute: @escaping Executor) {
        self.frames = frames
        self.noFrames = noFrames
        self.execute = execute
        self.settleBound = settleBound
        self.settleQuiet = settleQuiet
        self.homeBound = homeBound
        self.homeQuiet = homeQuiet
    }

    public func screenshot() async throws -> Screenshot {
        guard let frame = try await framesCall({ try await frames.frame(after: 0, wait: Self.firstFrameWait) }) else {
            throw PhoneError(noFrames)
        }
        return Screenshot(jpeg: frame.jpeg, width: frame.width, height: frame.height)
    }

    /// Runs the steps of `action` and returns the first result that is not `ok` at once: the next screenshot shows
    /// what it did. Otherwise waits until the screen is quiet, counting only the frames that `ScreenWatch` counts as
    /// a change since the frame before the action; `.unchanged` when none arrived within the bound. On the phone a
    /// tap moves the mouse pointer, so a tap is almost never `.unchanged`.
    ///
    /// A `wait` is never `.unchanged`. After its pause it compares the newest frame with the frame before, and waits
    /// for a quiet screen only when that frame counts as a change: on a still screen the bound would only make it
    /// longer, and a change that came and went during the pause does not make it longer either.
    ///
    /// Every `home` runs with the check of `home()`. A task cancelled during an action sends no further step and
    /// throws `CancellationError` (AGENTS.md rule 18).
    public func perform(_ action: AgentAction) async throws -> ActionResult {
        if case .home = action { return try await home() }
        let before = try await latestFrame()
        var watch = ScreenWatch(reference: before)
        if case let .openApp(name) = action, let appCheck {
            return try await openApp(name, check: appCheck, before: before, watch: &watch)
        }
        if let stop = try await run(ActionPlanner.steps(for: action)) { return stop }
        if case .wait = action {
            guard let newest = try await latestFrame(), newest.seq != before?.seq, watch.counts(newest) else {
                return .ok
            }
            _ = try await framesCall {
                try await frames.settle(from: newest, bound: settleBound, quiet: settleQuiet) { watch.counts($0) }
            }
            return .ok
        }
        return try await settle(after: before, watch: &watch)
    }

    /// `open_app` with the app check. The search half of `open_app` runs, then `resultsPause`, then the check reads
    /// the newest frame:
    /// - `.present`: the app is recorded as found, Return opens it.
    /// - `.unsure`, or the check threw `ModelClientError`: Return, as without a check; nothing is recorded.
    /// - `.absent`: `home` closes Spotlight, the name is recorded as missing, and the action fails with a text that
    ///   tells the model so. Return would have opened a web search or another app.
    private func openApp(_ name: String, check: any AppCheck, before: JPEGFrame?, watch: inout ScreenWatch)
        async throws -> ActionResult
    {
        if let stop = try await run(ActionPlanner.openAppSearch(for: name) + [Self.resultsPause]) { return stop }
        guard let results = try await latestFrame() else { throw PhoneError(noFrames) }
        let presence: AppPresence
        do {
            presence = try await check.presence(
                of: name, in: Screenshot(jpeg: results.jpeg, width: results.width, height: results.height))
        } catch is ModelClientError {
            presence = .unsure
        }
        try Task.checkCancellation()
        switch presence {
        case .absent:
            let result = try await home()
            guard result == .ok || result == .unchanged else { return result }
            await apps?.absent(name)
            return .failed("Spotlight shows no app named \"\(name)\"")
        case .present:
            await apps?.found(name)
            fallthrough
        case .unsure:
            if let stop = try await run([ActionPlanner.openTopHit]) { return stop }
            return try await settle(after: before, watch: &watch)
        }
    }

    /// Runs `steps` in order. The first result that is not `.ok`, or nil when every step ran.
    private func run(_ steps: [PlanStep]) async throws -> ActionResult? {
        for step in steps {
            let result = try await run(step)
            guard result == .ok else { return result }
        }
        return nil
    }

    /// One step of a longer action. A `home` that left the screen as it was does not end the action: the phone can
    /// be on the Home Screen already.
    private func run(_ step: PlanStep) async throws -> ActionResult {
        guard step == ActionPlanner.home else { return try await send(step) }
        let result = try await home()
        return result == .unchanged ? .ok : result
    }

    /// Hands one step to the executor, unless the task was cancelled.
    private func send(_ step: PlanStep) async throws -> ActionResult {
        try Task.checkCancellation()
        return try await execute(step)
    }

    /// The most `home` commands that one `home()` sends.
    static let homeTries = 2

    /// Sends `home` and waits until the screen is quiet. The board's swipe does not always leave the app
    /// (docs/spikes.md), so `home` goes out once more when the screen still shows what it showed before. A new frame
    /// does not prove that the app left: the app in front can redraw by itself, as HIDPhone does during a run. So
    /// `SameScreen` compares the frame from before with the quiet one. `.unchanged` when the screen stayed after the
    /// last `home` too: the phone was on the Home Screen already, or every swipe missed.
    private func home() async throws -> ActionResult {
        let before = try await latestFrame()
        var seen = before?.seq ?? 0
        for _ in 1...Self.homeTries {
            let result = try await send(ActionPlanner.home)
            guard result == .ok else { return result }
            switch try await framesCall({ try await frames.settle(after: seen, bound: homeBound, quiet: homeQuiet) }) {
            case .unchanged:
                continue
            case .settled(let frame), .changing(let frame):
                // With no frame from before, nothing says that the screen stayed.
                guard let before, SameScreen.holds(before.jpeg, frame.jpeg) else { return .ok }
                seen = frame.seq
            }
        }
        return .unchanged
    }

    /// The newest frame without a wait; nil when the server has none yet.
    private func latestFrame() async throws -> JPEGFrame? {
        try await framesCall { try await frames.frame(after: 0, wait: .zero) }
    }

    /// Waits until the screen is quiet after an action that started at `before`, counting the frames that `watch`
    /// counts. `.unchanged` when none came within the bound.
    private func settle(after before: JPEGFrame?, watch: inout ScreenWatch) async throws -> ActionResult {
        let change = try await framesCall {
            try await frames.settle(after: before?.seq ?? 0, bound: settleBound, quiet: settleQuiet) {
                watch.counts($0)
            }
        }
        return change == .unchanged ? .unchanged : .ok
    }

    /// A frame server that does not answer, or answers with an error, means that the capture ended: on the phone the
    /// broadcast stops at a phone lock.
    private func framesCall<T>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch {
            throw PhoneError(noFrames)
        }
    }
}

/// Tells which frames of a settle wait show a change of the screen, by `SameScreen.changedCells` against the frames
/// that counted before. On a still screen the capture sends the same screen again (ReplayKit about 1 frame/s), and a
/// text cursor blinks between two states: neither starts or restarts the quiet time.
struct ScreenWatch {
    /// The most cells that a change back to the frame before can change and still not count. A text cursor blink
    /// changed 1 or 2 cells on the phone. A larger change between two states, such as a pulsing placeholder, keeps
    /// counting, so the wait runs to its bound.
    static let blinkCells = 2

    private var last: SameScreen.Thumbnail?
    private var beforeLast: SameScreen.Thumbnail?

    /// `reference` is the frame before the action; nil when the server had none, and then the first frame counts.
    init(reference: JPEGFrame?) {
        last = reference.flatMap { SameScreen.Thumbnail(jpeg: $0.jpeg) }
    }

    /// Whether `frame` counts as a change; a frame that counts becomes the last counted one.
    /// - A frame that is not an image counts: nothing says that the screen stayed.
    /// - A frame with no changed cell against the last counted one does not count.
    /// - A frame with at most `blinkCells` changed cells against the last counted one, and none against the one
    ///   before it, does not count: the screen went back, as at a cursor blink.
    mutating func counts(_ frame: JPEGFrame) -> Bool {
        let thumbnail = SameScreen.Thumbnail(jpeg: frame.jpeg)
        if let thumbnail, let last {
            let cells = SameScreen.changedCells(last, thumbnail)
            if cells == 0 { return false }
            if cells <= Self.blinkCells, let beforeLast, SameScreen.changedCells(beforeLast, thumbnail) == 0 {
                return false
            }
        }
        beforeLast = last
        last = thumbnail
        return true
    }
}
