import Foundation

/// Holds only the latest frame. There is no frame queue anywhere.
///
/// The extension calls `publish` for every kept frame. The store numbers frames 1, 2, 3, ...,
/// keeps the newest encoder closure, and runs it only when a client asks for a JPEG and the
/// cached JPEG belongs to an older `seq`. Encoding runs on one serial queue, so one `seq` is
/// encoded once however many clients ask at the same time. A frame whose encoder throws is tried again on the next request.
public final class FrameStore: Sendable {
    public typealias Encoder = @Sendable () throws -> Data

    private struct Frame {
        let seq: UInt64
        let meta: FrameMeta
        let capturedAt: ContinuousClock.Instant
        let encode: Encoder
    }

    private struct Waiter {
        let after: UInt64
        let continuation: CheckedContinuation<Bool, Never>
    }

    private struct State {
        var latest: Frame?
        var cache: EncodedFrame?
        var live = true
        var fpsIn = RateMeter()
        var fpsOut = RateMeter()
        var clients = 0
        var waiters: [UInt64: Waiter] = [:]
        var nextWaiterID: UInt64 = 0
    }

    struct Status: Sendable {
        var live: Bool
        var seq: UInt64
        var ageMs: Int
        var width: Int
        var height: Int
        var orientation: FrameOrientation
        var fpsIn: Double
        var fpsOut: Double
        var clients: Int
    }

    let now: @Sendable () -> ContinuousClock.Instant
    private let state = Locked(State())
    private let encodeQueue = DispatchQueue(label: "FrameKit.FrameStore.encode", qos: .userInitiated)

    /// - Parameter now: the clock for frame ages and fps. Tests inject their own.
    public init(now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.now = now
    }

    /// Makes `meta` the latest frame and wakes long polls and streams waiting for a newer `seq`.
    /// `encode` runs later, only if a client asks for this frame, and again only if it threw.
    /// - Returns: the `seq` assigned to the frame.
    @discardableResult
    public func publish(_ meta: FrameMeta, encode: @escaping Encoder) -> UInt64 {
        let time = now()
        let (seq, ready) = state.withLock { s -> (UInt64, [CheckedContinuation<Bool, Never>]) in
            let seq = (s.latest?.seq ?? 0) + 1
            s.latest = Frame(seq: seq, meta: meta, capturedAt: meta.capturedAt ?? time, encode: encode)
            s.cache = nil
            s.fpsIn.record(time)
            var ready: [CheckedContinuation<Bool, Never>] = []
            for (id, waiter) in s.waiters where waiter.after < seq {
                ready.append(waiter.continuation)
                s.waiters[id] = nil
            }
            return (seq, ready)
        }
        for continuation in ready {
            continuation.resume(returning: true)
        }
        return seq
    }

    /// Sets the `live` flag that `/status` reports. Call `setLive(false)` when the broadcast pauses or stops,
    /// `setLive(true)` when it resumes. `/status` reports `live: false` until the first frame regardless.
    public func setLive(_ live: Bool) {
        state.withLock { $0.live = live }
    }

    /// The latest `seq`; 0 before the first frame.
    public var seq: UInt64 {
        state.withLock { $0.latest?.seq ?? 0 }
    }

    func status() -> Status {
        let time = now()
        return state.withLock { s in
            let frame = s.latest
            return Status(
                live: s.live && frame != nil,
                seq: frame?.seq ?? 0,
                ageMs: frame.map { (time - $0.capturedAt).wholeMilliseconds } ?? 0,
                width: frame?.meta.width ?? 0,
                height: frame?.meta.height ?? 0,
                orientation: frame?.meta.orientation ?? .up,
                fpsIn: s.fpsIn.rate(at: time),
                fpsOut: s.fpsOut.rate(at: time),
                clients: s.clients
            )
        }
    }

    func ageMs(of frame: EncodedFrame) -> Int {
        (now() - frame.capturedAt).wholeMilliseconds
    }

    /// The JPEG of the latest frame, encoding it if the cache holds an older `seq`. `nil` before the first frame.
    func latestJPEG() async throws -> EncodedFrame? {
        enum Lookup { case empty, cached(EncodedFrame), stale }
        let lookup = state.withLock { s -> Lookup in
            guard let latest = s.latest else { return .empty }
            if let cache = s.cache, cache.seq == latest.seq { return .cached(cache) }
            return .stale
        }
        switch lookup {
        case .empty: return nil
        case .cached(let frame): return frame
        case .stale: break
        }
        return try await withCheckedThrowingContinuation { continuation in
            encodeQueue.async {
                continuation.resume(with: Result { try self.encodeLatest() })
            }
        }
    }

    /// Runs on `encodeQueue` only. Re-reads the latest frame, so requests queued behind one encode reuse its result.
    private func encodeLatest() throws -> EncodedFrame {
        let (frame, cache) = state.withLock { ($0.latest!, $0.cache) }
        if let cache, cache.seq == frame.seq { return cache }
        let encoded = EncodedFrame(
            seq: frame.seq,
            width: frame.meta.width,
            height: frame.meta.height,
            orientation: frame.meta.orientation,
            capturedAt: frame.capturedAt,
            jpeg: try frame.encode()
        )
        state.withLock { s in
            if s.latest?.seq == encoded.seq { s.cache = encoded }
        }
        return encoded
    }

    /// Suspends until a frame with `seq > after` exists. Returns `false` if the task is cancelled first.
    func waitForFrame(after: UInt64) async -> Bool {
        let id = state.withLock { s in
            s.nextWaiterID += 1
            return s.nextWaiterID
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                let immediate = state.withLock { s -> Bool? in
                    if (s.latest?.seq ?? 0) > after { return true }
                    // Checked under the lock: onCancel takes the same lock, so it either sees this waiter or runs before this check.
                    if Task.isCancelled { return false }
                    s.waiters[id] = Waiter(after: after, continuation: continuation)
                    return nil
                }
                if let immediate { continuation.resume(returning: immediate) }
            }
        } onCancel: {
            let waiter = state.withLock { $0.waiters.removeValue(forKey: id) }
            waiter?.continuation.resume(returning: false)
        }
    }

    /// Like `waitForFrame(after:)`, but gives up and returns `false` after `timeout`.
    func waitForFrame(after: UInt64, timeout: Duration) async -> Bool {
        if seq > after { return true }
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask { await self.waitForFrame(after: after) }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }

    func clientBegan() {
        state.withLock { $0.clients += 1 }
    }

    func clientEnded() {
        state.withLock { $0.clients -= 1 }
    }

    /// Counts one JPEG written to a client, for `fpsOut`.
    func noteFrameSent() {
        let time = now()
        state.withLock { $0.fpsOut.record(time) }
    }
}
