import Foundation

/// A value guarded by an `NSLock`. Bodies run with the lock held, so they must stay short and never suspend.
final class Locked<State>: @unchecked Sendable {
    private var state: State
    private let lock = NSLock()

    init(_ state: State) {
        self.state = state
    }

    func withLock<R>(_ body: (inout State) throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }
}

extension Duration {
    /// Whole milliseconds, rounded toward zero, never negative.
    var wholeMilliseconds: Int {
        let parts = components
        let ms = parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000
        return max(0, Int(ms))
    }
}
