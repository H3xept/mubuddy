import FrameKit
import os

/// The `Phone` whose screen a frame server shows: the broadcast extension's on the phone, the simulator rig's on a
/// simulator. It runs the steps that `ActionPlanner` makes of an action through an executor, the one part that
/// differs between the two: the app's sends board commands, the rig's runs them on the simulator.
public struct FramePhone: Phone {
    /// Runs one step and tells how it ended; `.ok` when it ran. Throws `PhoneError` when no later action can work
    /// either, for example when the board is not connected.
    public typealias Executor = @Sendable (PlanStep) async throws -> ActionResult

    /// How long each wait of an action lasts.
    struct Waits: Sendable {
        /// The whole wait after an action. A frame shows a change 0.1 to 0.6 s after the board's reply
        /// (docs/simulator.md). The bound is 5 times the latest first frame and ends the wait during a video or a
        /// spinner; it is also what an action that changed nothing costs.
        var settleBound = Duration.seconds(3)
        /// The quiet time after every action except `open_app`. During an animation frames arrive 0.2 s apart, the
        /// interval of the default 5 fps cap, so 0.5 s is 2.5 frame intervals. Not measured on the phone: the
        /// `settle` event of the trace shows whether a screen still changed after the wait ended.
        var settleQuiet = Duration.milliseconds(500)
        /// The quiet time after `open_app`. An app that loads pauses longer than an animation: Settings on the rig
        /// sent its launch in bursts 0.8 s apart.
        var launchQuiet = Duration.seconds(1)
        /// The quiet time when the first frame after an action changed nothing but the pointer's place. The pointer
        /// moves at once and the screen's own change can follow up to 0.6 s after the board's reply, so the shorter
        /// `settleQuiet` could end the wait between the two.
        var pointerQuiet = Duration.milliseconds(800)
        /// The wait of the check after a `home`. On the iPhone 16, Safari left the screen 0.78 to 0.90 s after the
        /// board's reply (docs/spikes.md), so the bound of 1.5 s covers the swipe's animation, and the Home Screen
        /// does not load in bursts as an app does: a quiet time of 0.5 s ends the animation. Twice the bound is
        /// what a `home` on the Home Screen costs.
        var homeBound = Duration.milliseconds(1500)
        var homeQuiet = Duration.milliseconds(500)
        /// How long `open_app` reads Spotlight's results after the last typed character before it takes "no such
        /// app" as the answer. On the simulator the result list stopped changing 0.19 to 0.67 s after the last
        /// character. A settle wait cannot find that moment: when the app is missing, the screen does not go quiet,
        /// because the cursor blinks.
        var resultsWait = Duration.milliseconds(1500)
    }

    /// How long `screenshot()` waits for a first frame: a capture's first frame arrives a moment after its start.
    static let firstFrameWait = Duration.seconds(5)
    /// The result of an action that was not sent because the agent's own app is in front.
    static let ownAppInFront = ActionResult.failed(
        "the agent's own app is in front, so nothing was sent. Leave it first with open_app or home")
    /// The result of an `open_app` whose launcher got no answer from iOS.
    static let launchUnresolved = ActionResult.unknown("iOS did not say whether the app opened")

    private let frames: FrameClient
    private let noFrames: String
    private let execute: Executor
    private let waits: Waits
    /// Where the last action left the mouse pointer, as far as the phone knows. Shared by the copies of this phone.
    private let pointer = OSAllocatedUnfairLock<ScreenPoint?>(initialState: nil)

    /// Asked in `open_app` whether Spotlight shows the app, before Return opens it.
    public var appCheck: any AppCheck = SpotlightAppCheck()
    /// Asked first in `open_app`, and before every action whether the agent's own app is in front. Nil: `open_app`
    /// always goes through Spotlight, and every action is sent.
    public var launcher: (any AppLauncher)?
    /// Gets what `open_app` found. Nil: nothing is recorded.
    public var apps: KnownApps?
    /// Gets what each action's time went into: `commands`, `settle`, `home`, `app_check`, `launch`. Nil: nothing is
    /// traced.
    public var trace: StepTrace?

    /// - Parameters:
    ///   - noFrames: the text of the `PhoneError` when the frame server does not answer or has no frame. The user
    ///     reads it, so it says how to bring the frames back.
    ///   - execute: runs each step of an action, in order.
    public init(frames: FrameClient, noFrames: String, execute: @escaping Executor) {
        self.init(frames: frames, noFrames: noFrames, waits: Waits(), execute: execute)
    }

    /// Shorter waits keep the tests fast.
    init(frames: FrameClient, noFrames: String, waits: Waits, execute: @escaping Executor) {
        self.frames = frames
        self.noFrames = noFrames
        self.execute = execute
        self.waits = waits
    }

    public func screenshot() async throws -> Screenshot {
        guard let frame = try await framesCall({ try await frames.frame(after: 0, wait: Self.firstFrameWait) }) else {
            throw PhoneError(noFrames)
        }
        return Screenshot(frame)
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
    /// While the launcher says that the agent's own app is in front, only `home`, `open_app` and `wait` are sent;
    /// every other action fails with `ownAppInFront`. Every `home` runs with the check of `home()`. A task cancelled
    /// during an action sends no further step and throws `CancellationError` (AGENTS.md rule 18).
    public func perform(_ action: AgentAction) async throws -> ActionResult {
        switch action {
        case .home:
            // The swipe of `home` moves the pointer, and so does the user in the app that opens.
            pointer.withLock { $0 = nil }
            return try await home()
        case let .openApp(name):
            pointer.withLock { $0 = nil }
            return try await openApp(name)
        case .wait:
            break
        default:
            if let launcher, await launcher.ownAppInFront() { return Self.ownAppInFront }
        }
        let before = try await latestFrame()
        let pointerBefore = pointer.withLock { $0 }
        let pointerAfter = Self.pointer(after: action) ?? pointerBefore
        var watch = ScreenWatch(reference: before, pointerBefore: pointerBefore, pointer: pointerAfter)
        // A command that failed can leave the pointer anywhere on its way.
        pointer.withLock { $0 = nil }
        if let stop = try await run(ActionPlanner.steps(for: action)) { return stop }
        pointer.withLock { $0 = pointerAfter }
        if case .wait = action {
            guard let newest = try await latestFrame(), newest.seq != before?.seq, watch.counts(newest) else {
                return .ok
            }
            _ = try await framesCall {
                try await frames.settle(from: newest, bound: waits.settleBound, quiet: waits.settleQuiet) {
                    watch.counts($0)
                }
            }
            return .ok
        }
        return try await settle(after: before?.seq ?? 0, watch: watch, quiet: waits.settleQuiet)
    }

    /// Where `action` leaves the mouse pointer; nil for an action that does not move it.
    private static func pointer(after action: AgentAction) -> ScreenPoint? {
        switch action {
        case let .tap(x, y), let .longpress(x, y, _): ScreenPoint(x: x, y: y)
        case let .drag(_, _, x, y, _): ScreenPoint(x: x, y: y)
        case let .swipe(direction): pointer(after: ActionPlanner.drag(for: direction))
        default: nil
        }
    }

    /// `open_app`. The launcher is asked first:
    /// - `.opened`: the app is recorded as found, and the wait for the quiet screen follows.
    /// - `.unresolved`: `launchUnresolved`, and nothing more is sent: a search could type into the app that opens.
    /// - `.refused`, or no launcher: Spotlight. The search half of `open_app` runs, then `results(of:watch:)` reads
    ///   what Spotlight shows.
    ///
    /// What follows the read:
    /// - `.present`: the app is recorded as found, Return opens it.
    /// - `.unsure`: Return, without a record: the top hit can be the app.
    /// - `.absent`: `home` closes Spotlight, the name is recorded as missing, and the action fails with a text that
    ///   tells the model so. Return would have opened a web search or another app.
    ///
    /// The wait after Return counts the changes since the frame before Return, so a Return that opened nothing is
    /// `.unchanged`.
    private func openApp(_ name: String) async throws -> ActionResult {
        if let launcher {
            let before = try await latestFrame()
            let start = ContinuousClock.now
            let launch = await launcher.launch(name)
            trace?.add("launch", since: start, labels: ["end": launch.rawValue])
            switch launch {
            case .opened:
                await apps?.found(name)
                return try await settle(
                    after: before?.seq ?? 0, watch: ScreenWatch(reference: before), quiet: waits.launchQuiet)
            case .unresolved:
                return Self.launchUnresolved
            case .refused:
                // Stop can arrive while the launcher waits for iOS.
                try Task.checkCancellation()
            }
        }
        if let stop = try await run(ActionPlanner.openAppSearch(for: name)) { return stop }
        guard let first = try await latestFrame() else { throw PhoneError(noFrames) }
        var watch = ScreenWatch(reference: first)
        let (presence, last) = try await results(of: name, from: first, watch: &watch)
        watch.restartCounts()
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
            return try await settle(after: last, watch: watch, quiet: waits.launchQuiet)
        }
    }

    /// Reads Spotlight's results, starting with the frame `first`, until the app check says `.present` or
    /// `resultsWait` is over: the list fills while the read runs, so "not there" is an answer only at the end. Each
    /// frame that `watch` counts as a change is read once. A check that throws reads as `.unsure`.
    /// - Returns: what the last read said, and the seq of the newest frame seen. `watch` holds that screen, the two
    ///   states of the blinking cursor included, as the reference of the wait after Return.
    private func results(of name: String, from first: JPEGFrame, watch: inout ScreenWatch) async throws
        -> (AppPresence, seq: UInt64)
    {
        let clock = ContinuousClock(), start = clock.now
        let deadline = start + waits.resultsWait
        var presence = AppPresence.unsure
        var frame = first, reads = 0
        while true {
            if frame.seq == first.seq || watch.counts(frame) {
                reads += 1
                do {
                    presence = try await appCheck.presence(of: name, in: Screenshot(frame))
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    presence = .unsure
                }
            }
            let left = deadline - clock.now
            guard presence != .present, left > .zero,
                let next = try await framesCall({
                    try await frames.frame(after: frame.seq, wait: min(left, FrameClient.maxWait))
                })
            else { break }
            frame = next
        }
        trace?.add("app_check", since: start, numbers: ["reads": Double(reads)], labels: ["presence": "\(presence)"])
        return (presence, frame.seq)
    }

    /// Runs `steps` in order. The first result that is not `.ok`, or nil when every step ran.
    private func run(_ steps: [PlanStep]) async throws -> ActionResult? {
        let start = ContinuousClock.now
        defer { trace?.add("commands", since: start, numbers: ["steps": Double(steps.count)]) }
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
        let start = ContinuousClock.now
        var tries = 0.0
        func traced(_ result: ActionResult) -> ActionResult {
            trace?.add(
                "home", since: start, numbers: ["tries": tries], labels: ["end": result == .ok ? "left" : "stayed"])
            return result
        }
        let before = try await latestFrame()
        var seen = before?.seq ?? 0
        for _ in 1...Self.homeTries {
            let result = try await send(ActionPlanner.home)
            guard result == .ok else { return result }
            tries += 1
            switch try await framesCall({
                try await frames.settle(after: seen, bound: waits.homeBound, quiet: waits.homeQuiet)
            }) {
            case .unchanged:
                continue
            case .settled(let frame), .changing(let frame):
                // With no frame from before, nothing says that the screen stayed.
                guard let before, SameScreen.holds(before.jpeg, frame.jpeg) else { return traced(.ok) }
                seen = frame.seq
            }
        }
        return traced(.unchanged)
    }

    /// The newest frame without a wait; nil when the server has none yet.
    private func latestFrame() async throws -> JPEGFrame? {
        try await framesCall { try await frames.frame(after: 0, wait: .zero) }
    }

    /// Waits until the screen is quiet after an action, counting the frames after `seq` that `watch` counts.
    /// `.unchanged` when none came within the bound. The quiet time is `quiet`, or `pointerQuiet` if that is longer
    /// and the first counted frame changed only the pointer's place. So the wait has two parts: up to the first
    /// counted frame, and from that frame to the quiet screen.
    private func settle(after seq: UInt64, watch: ScreenWatch, quiet: Duration) async throws -> ActionResult {
        var watch = watch
        let clock = ContinuousClock(), start = clock.now
        var lastCounted = start
        func seconds(to instant: ContinuousClock.Instant) -> Double {
            let time = start.duration(to: instant).components
            return Double(time.seconds) + Double(time.attoseconds) / 1e18
        }
        func traced(_ end: String, first: ContinuousClock.Instant?) {
            var numbers = [
                "seen": Double(watch.seen), "counted": Double(watch.counted), "spot_ignored": Double(watch.ignoredAtSpot),
            ]
            var labels = ["end": end]
            if let first {
                numbers["first_s"] = seconds(to: first)
                numbers["last_s"] = seconds(to: lastCounted)
                labels["first"] = watch.firstWasPointerOnly ? "pointer" : "screen"
            }
            trace?.add("settle", since: start, numbers: numbers, labels: labels)
        }
        let first = try await framesCall {
            try await frames.settle(after: seq, bound: waits.settleBound, quiet: .zero) { watch.counts($0) }
        }
        guard case .settled(let frame) = first else {
            traced("unchanged", first: nil)
            return .unchanged
        }
        let firstAt = clock.now
        lastCounted = firstAt
        let rest = try await framesCall {
            try await frames.settle(
                from: frame, bound: waits.settleBound - (firstAt - start),
                quiet: watch.firstWasPointerOnly ? max(quiet, waits.pointerQuiet) : quiet
            ) {
                guard watch.counts($0) else { return false }
                lastCounted = clock.now
                return true
            }
        }
        if case .settled = rest { traced("settled", first: firstAt) } else { traced("changing", first: firstAt) }
        return .ok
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

private extension Screenshot {
    init(_ frame: JPEGFrame) {
        self.init(jpeg: frame.jpeg, width: frame.width, height: frame.height)
    }
}

/// Tells which frames of a settle wait show a change of the screen, by `SameScreen.changedCells` against the frames
/// that counted before. Three kinds of frame neither start nor restart the quiet time:
/// - the same screen again: on a still screen the capture sends it about once a second (ReplayKit);
/// - a text cursor that blinks between two states;
/// - after the first counted frame, a change at the mouse pointer's place alone: iOS dims and hides a pointer that
///   rests, long after the action's own change.
struct ScreenWatch {
    /// The most cells that a change back to the frame before can change and still not count. A text cursor blink
    /// changed 1 or 2 cells on the phone. A larger change between two states, such as a pulsing placeholder, keeps
    /// counting, so the wait runs to its bound.
    static let blinkCells = 2

    private var last: SameScreen.Thumbnail?
    private var beforeLast: SameScreen.Thumbnail?
    /// The pointer's place after the action, and both of its places: the action moves it from one to the other.
    private let spot: SameScreen.Spot?
    private let bothSpots: [SameScreen.Spot]

    /// The frames that `counts` got, those that counted, and those that changed the pointer's place alone.
    private(set) var seen = 0
    private(set) var counted = 0
    private(set) var ignoredAtSpot = 0
    /// Whether the first counted frame changed nothing outside the pointer's two places.
    private(set) var firstWasPointerOnly = false

    /// Starts the three counts again. The frames that counted stay the reference of the next frame.
    mutating func restartCounts() {
        seen = 0
        counted = 0
        ignoredAtSpot = 0
    }

    /// - Parameters:
    ///   - reference: the frame before the action; nil when the server had none, and then the first frame counts.
    ///   - pointerBefore: where the pointer was before the action; nil when that is not known.
    ///   - pointer: where the action leaves the pointer; nil when that is not known, and then no frame is taken
    ///     as a change of the pointer alone.
    init(reference: JPEGFrame?, pointerBefore: ScreenPoint? = nil, pointer: ScreenPoint? = nil) {
        last = reference.flatMap { SameScreen.Thumbnail(jpeg: $0.jpeg) }
        spot = pointer.map(SameScreen.Spot.init)
        bothSpots = [pointerBefore, pointer].compactMap { $0.map(SameScreen.Spot.init) }
    }

    /// Whether `frame` counts as a change; a frame that counts becomes the last counted one.
    /// - A frame that is not an image counts: nothing says that the screen stayed.
    /// - A frame with no changed cell against the last counted one does not count.
    /// - A frame with at most `blinkCells` changed cells against the last counted one, and none against the one
    ///   before it, does not count: the screen went back, as at a cursor blink.
    /// - The first frame that passes these rules counts, also when only the pointer moved: the action did reach
    ///   the phone. A later frame whose changed cells all lie at the pointer's place does not count.
    mutating func counts(_ frame: JPEGFrame) -> Bool {
        seen += 1
        let thumbnail = SameScreen.Thumbnail(jpeg: frame.jpeg)
        if let thumbnail, let last {
            let cells = SameScreen.changedCells(last, thumbnail)
            if cells == 0 { return false }
            if cells <= Self.blinkCells, let beforeLast, SameScreen.changedCells(beforeLast, thumbnail) == 0 {
                return false
            }
            if let spot {
                if counted == 0 {
                    firstWasPointerOnly = SameScreen.changedCells(last, thumbnail, outside: bothSpots) == 0
                } else if SameScreen.changedCells(last, thumbnail, outside: [spot]) == 0 {
                    ignoredAtSpot += 1
                    return false
                }
            }
        }
        counted += 1
        beforeLast = last
        last = thumbnail
        return true
    }
}
