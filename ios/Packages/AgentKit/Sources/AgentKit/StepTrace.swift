import Foundation
import os

/// One timed part of a step: an HTTP attempt, a model request, the board's commands, a settle wait.
/// The run log keeps it, so that a slow step shows where its time went.
public struct TraceEvent: Equatable, Sendable {
    /// What was timed, e.g. `http`, `chat`, `commands`, `settle`.
    public var name: String
    /// How long it took.
    public var seconds: Double
    /// Measured values, e.g. `wait_s`, `sent_bytes`, `counted`.
    public var numbers: [String: Double]
    /// Named facts, e.g. `connection: reused`, `end: settled`. Never a key, a header or a query (AGENTS.md rule 16).
    public var labels: [String: String]

    public init(name: String, seconds: Double, numbers: [String: Double] = [:], labels: [String: String] = [:]) {
        self.name = name
        self.seconds = seconds
        self.numbers = numbers
        self.labels = labels
    }

    /// One line for a reader: `http 5.21 s: connection=new host=openrouter.ai status=200 connect_s=0.31 wait_s=4.80`.
    /// The labels come first, then the numbers, each sorted by key; a whole number shows without decimals.
    public var text: String {
        let labels = labels.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        let numbers = numbers.sorted { $0.key < $1.key }.map { "\($0.key)=\(Self.text($0.value))" }
        let head = "\(name) \(String(format: "%.2f", seconds)) s"
        let facts = labels + numbers
        return facts.isEmpty ? head : head + ": " + facts.joined(separator: " ")
    }

    private static func text(_ number: Double) -> String {
        number == number.rounded() && abs(number) < 1e15 ? String(Int64(number)) : String(format: "%.2f", number)
    }
}

/// Collects the trace events of one run. The HTTP transport, the model clients and the phone add events from their
/// own tasks; `AgentLoop` drains them into each `StepRecord`. An event that arrives after its step was recorded
/// goes into the next step.
public final class StepTrace: Sendable {
    private let events = OSAllocatedUnfairLock<[TraceEvent]>(initialState: [])

    public init() {}

    public func add(_ event: TraceEvent) {
        events.withLock { $0.append(event) }
    }

    /// An event `name` that started at `start` and ends now.
    public func add(
        _ name: String, since start: ContinuousClock.Instant, numbers: [String: Double] = [:],
        labels: [String: String] = [:]
    ) {
        let time = start.duration(to: .now).components
        add(TraceEvent(
            name: name, seconds: Double(time.seconds) + Double(time.attoseconds) / 1e18, numbers: numbers,
            labels: labels))
    }

    /// The events since the last call, oldest first.
    public func drain() -> [TraceEvent] {
        events.withLock { events in
            defer { events = [] }
            return events
        }
    }
}
