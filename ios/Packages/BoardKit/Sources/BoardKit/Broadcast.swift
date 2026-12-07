import Synchronization

/// A current value with any number of consumers. Each `stream()` starts with the current value.
final class Broadcast<Value: Sendable>: Sendable {
    private struct State {
        var value: Value
        var sinks: [Int: AsyncStream<Value>.Continuation] = [:]
        var nextKey = 0
    }

    private let state: Mutex<State>

    init(_ value: Value) {
        state = Mutex(State(value: value))
    }

    var value: Value {
        state.withLock { $0.value }
    }

    func stream() -> AsyncStream<Value> {
        let (stream, sink) = AsyncStream.makeStream(of: Value.self, bufferingPolicy: .bufferingNewest(1))
        let key = state.withLock { s in
            let key = s.nextKey
            s.nextKey += 1
            s.sinks[key] = sink
            sink.yield(s.value)
            return key
        }
        sink.onTermination = { [weak self] _ in
            self?.state.withLock { _ = $0.sinks.removeValue(forKey: key) }
        }
        return stream
    }

    func send(_ value: Value) {
        state.withLock { s in
            s.value = value
            for sink in s.sinks.values {
                sink.yield(value)
            }
        }
    }
}
