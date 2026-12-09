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

    private let frames: FrameClient
    private let noFrames: String
    private let execute: Executor
    private let settleBound: Duration
    private let settleQuiet: Duration
    private let homeBound: Duration
    private let homeQuiet: Duration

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
    /// what it did. Otherwise waits until the screen is quiet; `.unchanged` when no new frame arrived. A `wait` is
    /// never `.unchanged`, and it settles only when the screen changed during it: on a still screen the bound would
    /// only make it longer. Every `home` runs with the check of `home()`.
    public func perform(_ action: AgentAction) async throws -> ActionResult {
        if case .home = action { return try await home() }
        let before = try await sequence()
        for step in ActionPlanner.steps(for: action) {
            let result = try await run(step)
            guard result == .ok else { return result }
        }
        if case .wait = action {
            if try await sequence() != before { _ = try await settle(after: before) }
            return .ok
        }
        return try await settle(after: before) == .unchanged ? .unchanged : .ok
    }

    /// One step of a longer action. A `home` that left the screen as it was does not end the action: the phone can
    /// be on the Home Screen already.
    private func run(_ step: PlanStep) async throws -> ActionResult {
        guard step == ActionPlanner.home else { return try await execute(step) }
        let result = try await home()
        return result == .unchanged ? .ok : result
    }

    /// The most `home` commands that one `home()` sends.
    static let homeTries = 2

    /// Sends `home` and waits until the screen is quiet. The board's swipe does not always leave the app
    /// (docs/spikes.md), so `home` goes out once more when the screen still shows what it showed before. A new frame
    /// does not prove that the app left: the app in front can redraw by itself, as HIDPhone does during a run. So
    /// `SameScreen` compares the frame from before with the quiet one. `.unchanged` when the screen stayed after the
    /// last `home` too: the phone was on the Home Screen already, or every swipe missed.
    private func home() async throws -> ActionResult {
        let before = try await framesCall { try await frames.frame(after: 0, wait: .zero) }
        var seen = before?.seq ?? 0
        for _ in 1...Self.homeTries {
            let result = try await execute(ActionPlanner.home)
            guard result == .ok else { return result }
            switch try await settle(after: seen, bound: homeBound, quiet: homeQuiet) {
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

    private func sequence() async throws -> UInt64 {
        try await framesCall { try await frames.status().seq }
    }

    private func settle(after seq: UInt64) async throws -> ScreenChange {
        try await settle(after: seq, bound: settleBound, quiet: settleQuiet)
    }

    private func settle(after seq: UInt64, bound: Duration, quiet: Duration) async throws -> ScreenChange {
        try await framesCall { try await frames.settle(after: seq, bound: bound, quiet: quiet) }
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
