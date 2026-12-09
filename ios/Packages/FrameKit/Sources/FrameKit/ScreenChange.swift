/// What the screen did after an action, as `FrameClient.settle(after:bound:quiet:changed:)` saw it.
public enum ScreenChange: Sendable, Equatable {
    /// No counted frame newer than the action arrived within the bound: the action changed nothing that `changed`
    /// counts. ReplayKit sends no frame while the screen does not change, and on the phone about 1 frame/s on a still
    /// screen, which `changed` can leave out.
    case unchanged
    /// The newest counted frame, after no newer counted frame arrived for the quiet time.
    case settled(JPEGFrame)
    /// The newest counted frame at the bound. Counted frames still arrived less than the quiet time apart, as during
    /// a video.
    case changing(JPEGFrame)
}

extension FrameClient {
    /// The settle wait of the agent loop (PLAN section 7). Call it with the seq of the latest frame before an action.
    /// It waits for the first counted frame with a higher seq, then returns the newest counted frame once no newer
    /// counted frame arrived for `quiet`. `bound` limits the whole wait.
    ///
    /// `changed` tells whether a frame counts, and sees each frame at most once, in seq order; by default every frame
    /// counts. A frame that does not count neither starts nor restarts the quiet time, so a still screen that the
    /// capture sends again gives `.unchanged` at the bound. The server keeps only its newest frame, so frames that
    /// arrive between two polls are never seen. A server that stops during the wait (the broadcast ended, for example
    /// at a phone lock) throws `URLError`.
    public func settle(
        after seq: UInt64, bound: Duration, quiet: Duration = .milliseconds(300),
        changed: (JPEGFrame) -> Bool = { _ in true }
    ) async throws -> ScreenChange {
        try await settle(seen: seq, newest: nil, bound: bound, quiet: quiet, changed: changed)
    }

    /// The same wait, for a screen that already changed: `frame` is the newest counted frame, and its quiet time
    /// starts at the call. So the result is never `.unchanged`: `.settled(frame)` when no counted frame follows it
    /// for `quiet`.
    public func settle(
        from frame: JPEGFrame, bound: Duration, quiet: Duration = .milliseconds(300),
        changed: (JPEGFrame) -> Bool = { _ in true }
    ) async throws -> ScreenChange {
        try await settle(seen: frame.seq, newest: frame, bound: bound, quiet: quiet, changed: changed)
    }

    private func settle(
        seen seq: UInt64, newest: JPEGFrame?, bound: Duration, quiet: Duration, changed: (JPEGFrame) -> Bool
    ) async throws -> ScreenChange {
        let clock = ContinuousClock()
        let deadline = clock.now + bound
        // The next poll waits after the newest frame seen, counted or not: the long poll answers at once with any
        // newer frame, so a frame that did not count would otherwise come back on every poll.
        var seen = seq
        var newest = newest
        var quietSince = clock.now
        while true {
            let now = clock.now
            if let newest, now - quietSince >= quiet { return .settled(newest) }
            if now >= deadline { return newest.map(ScreenChange.changing) ?? .unchanged }
            let until = newest == nil ? deadline : min(deadline, quietSince + quiet)
            if let frame = try await frame(after: seen, wait: min(until - now, Self.maxWait)) {
                seen = frame.seq
                if changed(frame) {
                    newest = frame
                    quietSince = clock.now
                }
            }
        }
    }
}
