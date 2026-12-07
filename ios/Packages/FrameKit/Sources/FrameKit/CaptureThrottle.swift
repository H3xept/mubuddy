/// Decides which captured frames the extension keeps, so that at most `fpsCap` frames per second pass over a long time.
///
/// Time is cut into slots of `1 / fpsCap` seconds, and each slot lets one frame pass. A frame that arrives late
/// for its slot does not move the next slot. So a screen that delivers 30 frames per second keeps all of them at
/// `fpsCap` 30, although its frames arrive a fraction of a millisecond early or late. The cost: after a late
/// frame, the next kept frame can follow sooner than `1 / fpsCap`.
public struct CaptureThrottle: Sendable {
    /// The start of the slot that the last kept frame used.
    private var slot: ContinuousClock.Instant?

    public init() {}

    /// Whether to keep the frame that arrives at `time`. The first frame is kept. `fpsCap` may differ on every call.
    public mutating func keep(at time: ContinuousClock.Instant, fpsCap: Double) -> Bool {
        let interval = Duration.seconds(1 / fpsCap)
        guard let slot else {
            self.slot = time
            return true
        }
        if time - slot < interval { return false }
        // A source that paused does not save up slots: the slot start trails `time` by one interval at most.
        self.slot = max(slot + interval, time - interval)
        return true
    }
}
