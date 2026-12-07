/// Counts events in the last 2 s and reports them as events per second, rounded to 0.1.
struct RateMeter {
    static let window: Duration = .seconds(2)
    private static let windowSeconds = 2.0

    private var times: [ContinuousClock.Instant] = []

    mutating func record(_ time: ContinuousClock.Instant) {
        trim(time)
        times.append(time)
    }

    mutating func rate(at time: ContinuousClock.Instant) -> Double {
        trim(time)
        return (Double(times.count) / Self.windowSeconds * 10).rounded() / 10
    }

    private mutating func trim(_ time: ContinuousClock.Instant) {
        let cutoff = time - Self.window
        if let first = times.firstIndex(where: { $0 > cutoff }) {
            times.removeFirst(first)
        } else {
            times.removeAll(keepingCapacity: true)
        }
    }
}
