import Foundation
import Synchronization
import Testing
@testable import BoardKit

/// A transport the test drives: it records every write and injects link events.
final class FakeTransport: BoardTransport {
    let events: AsyncStream<LinkEvent>
    private let input: AsyncStream<LinkEvent>.Continuation
    private let written = Mutex<[Data]>([])

    init() {
        (events, input) = AsyncStream.makeStream()
    }

    func write(_ chunk: Data) {
        written.withLock { $0.append(chunk) }
    }

    var writes: [Data] {
        written.withLock { $0 }
    }

    /// Every byte written so far.
    var bytes: Data {
        Data(writes.joined())
    }

    /// The complete lines written so far, without the session's blank flush lines.
    var lines: [String] {
        String(decoding: bytes, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .dropLast()
            .map(String.init)
            .filter { $0.contains { $0 != " " } }
    }

    /// The id of the last complete line.
    var lastId: Int {
        Int(lines.last?.split(separator: " ").first ?? "") ?? -1
    }

    func emit(_ event: LinkEvent) {
        input.yield(event)
    }

    func ready(_ writeLength: Int = 62) {
        emit(.state(.ready(writeLength: writeLength)))
    }

    func down() {
        emit(.state(.connecting))
    }

    func ack() {
        emit(.writeAcknowledged)
    }

    func reply(_ line: String) {
        emit(.reply(Data((line + "\n").utf8)))
    }

    /// Waits until `count` chunks are written.
    func until(writes count: Int, sourceLocation: SourceLocation = #_sourceLocation) async {
        await eventually("\(count) writes", sourceLocation: sourceLocation) { self.writes.count >= count }
    }
}

/// A sleep the test ends by hand.
final class ManualClock: Sendable {
    private struct State {
        var now = Duration.zero
        var sleepers: [Int: (wake: Duration, resume: CheckedContinuation<Void, any Error>)] = [:]
        var cancelled: Set<Int> = []
        var nextKey = 0
        var started = 0
    }

    private let state = Mutex(State())

    /// Sleeps that have not ended.
    var pending: Int {
        state.withLock { $0.sleepers.count }
    }

    var sleep: @Sendable (Duration) async throws -> Void {
        { try await self.sleep(for: $0) }
    }

    func sleep(for duration: Duration) async throws {
        let key = state.withLock { s in
            s.nextKey += 1
            return s.nextKey
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (resume: CheckedContinuation<Void, any Error>) in
                state.withLock { s in
                    // A sleep cancelled before it starts counts too: the test counts the session's timers.
                    s.started += 1
                    if s.cancelled.remove(key) != nil {
                        resume.resume(throwing: CancellationError())
                    } else {
                        s.sleepers[key] = (s.now + duration, resume)
                    }
                }
            }
        } onCancel: {
            state.withLock { s in
                if let sleeper = s.sleepers.removeValue(forKey: key) {
                    sleeper.resume.resume(throwing: CancellationError())
                } else {
                    s.cancelled.insert(key)
                }
            }
        }
    }

    /// Ends every sleep that is due after `duration`.
    func advance(_ duration: Duration) {
        state.withLock { s in
            s.now += duration
            for (key, sleeper) in s.sleepers where sleeper.wake <= s.now {
                s.sleepers[key] = nil
                sleeper.resume.resume()
            }
        }
    }

    /// Waits until the session has started `count` sleeps since its creation.
    func until(sleeps count: Int, sourceLocation: SourceLocation = #_sourceLocation) async {
        await eventually("sleep \(count)", sourceLocation: sourceLocation) {
            self.state.withLock { $0.started >= count }
        }
    }

    /// Waits for the session's `count`-th sleep, then advances.
    func advance(_ duration: Duration, afterSleeps count: Int, sourceLocation: SourceLocation = #_sourceLocation) async {
        await until(sleeps: count, sourceLocation: sourceLocation)
        advance(duration)
    }
}

/// Polls `condition` for up to 2 s of real time.
func eventually(_ what: String, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async {
    for _ in 0..<2000 {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(1))
    }
    Issue.record("timed out waiting for \(what)", sourceLocation: sourceLocation)
}

/// Gives the session time to act on what it has, for checks that something did not happen.
func settle() async {
    try? await Task.sleep(for: .milliseconds(30))
}

/// A session over a fake transport whose link is ready. The first id is 100.
func readySession(writeLength: Int = 62, firstId: Int = 100) async -> (BoardSession, FakeTransport, ManualClock) {
    let transport = FakeTransport()
    let clock = ManualClock()
    let session = BoardSession(transport: transport, firstId: firstId, sleep: clock.sleep)
    transport.ready(writeLength)
    for await state in session.stateUpdates() where state.isReady {
        break
    }
    return (session, transport, clock)
}

func start(_ session: BoardSession, _ command: String) -> Task<String, any Error> {
    Task { try await session.send(command) }
}

/// The task's result. A task that has not finished after 2 s is cancelled.
func outcome(_ task: Task<String, any Error>) async -> Result<String, BoardError> {
    let watchdog = Task {
        try await Task.sleep(for: .seconds(2))
        task.cancel()
    }
    defer { watchdog.cancel() }
    do {
        return .success(try await task.value)
    } catch let error as BoardError {
        return .failure(error)
    } catch {
        Issue.record("not a BoardError: \(error)")
        return .failure(.cancelled)
    }
}
