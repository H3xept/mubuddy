/// What the screen did after an action, as `FrameClient.settle(after:bound:quiet:)` saw it.
public enum ScreenChange: Sendable, Equatable {
    /// No frame newer than the action arrived within the bound. ReplayKit sends no frame while the screen does not
    /// change, so the action changed nothing on the screen.
    case unchanged
    /// The newest frame, after no newer frame arrived for the quiet time.
    case settled(JPEGFrame)
    /// The newest frame at the bound. Frames still arrived less than the quiet time apart, as during a video.
    case changing(JPEGFrame)
}

extension FrameClient {
    /// The settle wait of the agent loop (PLAN section 7). Call it with the seq of the latest frame before an action.
    /// It waits for the first frame with a higher seq, then returns the newest frame once no newer frame arrived for
    /// `quiet`. `bound` limits the whole wait. A server that stops during the wait (the broadcast ended, for example
    /// at a phone lock) throws `URLError`.
    public func settle(after seq: UInt64, bound: Duration, quiet: Duration = .milliseconds(300)) async throws -> ScreenChange {
        let clock = ContinuousClock()
        let deadline = clock.now + bound
        var newest: JPEGFrame?
        var quietSince = clock.now
        while true {
            let now = clock.now
            if let newest, now - quietSince >= quiet { return .settled(newest) }
            if now >= deadline { return newest.map(ScreenChange.changing) ?? .unchanged }
            let until = newest == nil ? deadline : min(deadline, quietSince + quiet)
            if let frame = try await frame(after: newest?.seq ?? seq, wait: min(until - now, Self.maxWait)) {
                newest = frame
                quietSince = clock.now
            }
        }
    }
}
