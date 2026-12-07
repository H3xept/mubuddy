import BoardKit
import Foundation
import Observation

/// Drives BoardKit on the iPhone and logs every result (see ProbeLog).
@MainActor @Observable
final class Probe {
    private(set) var state = "starting"
    private(set) var status = "no status"
    private(set) var busy = false

    private let session: BoardSession
    private let link: BoardLink
    private let clock = ContinuousClock()
    private var checked = false
    private var downAt: ContinuousClock.Instant?

    init() {
        let key = "boardIdentifier"
        let stored = UserDefaults.standard.string(forKey: key).flatMap(UUID.init)
        ProbeLog.add("stored identifier: \(stored?.uuidString ?? "none")")
        link = BoardLink(storedIdentifier: stored) { identifier, query in
            UserDefaults.standard.set(identifier.uuidString, forKey: key)
            ProbeLog.add("attach: query \(query), peripheral \(identifier)")
        }
        session = BoardSession(transport: link)
        Task { await watchState() }
        Task { await watchStatus() }
    }

    private func watchState() async {
        for await linkState in session.stateUpdates() {
            state = "\(linkState)"
            ProbeLog.add("state \(linkState)")
            if linkState.isReady {
                if let downAt {
                    ProbeLog.add("RESULT ready again \(ms(clock.now - downAt)) after the link went down")
                    self.downAt = nil
                }
                if !checked {
                    checked = true
                    ProbeLog.add("RESULT launch to ready: \(ms(ProbeLog.start.duration(to: clock.now)))")
                    await runChecks()
                }
            } else if checked, downAt == nil {
                downAt = clock.now
                await send("ping")
            }
        }
    }

    private func watchStatus() async {
        for await value in session.statusUpdates() {
            status = value.map {
                "ready=\($0.hidReady) button=\($0.buttonHeld) queued=\($0.queued) bonds=\($0.bonds) up=\($0.uptimeSeconds)s last=\($0.lastId.map(String.init) ?? "none")"
            } ?? "no status"
        }
    }

    /// The checks that do not touch the phone: ping, info, result.
    func runChecks() async {
        busy = true
        defer { busy = false }
        var times: [Duration] = []
        for _ in 0..<20 {
            let start = clock.now
            if await send("ping") {
                times.append(clock.now - start)
            }
        }
        times.sort()
        if !times.isEmpty {
            ProbeLog.add("RESULT ping: \(times.count) of 20 ok, median \(ms(times[times.count / 2])), worst \(ms(times.last!))")
        }
        await send("info")
        // With a 10-digit id and its space, the line holds 200 bytes.
        let long = "result" + String(repeating: " ", count: 182) + "1"
        ProbeLog.add("long command: \(long.utf8.count) bytes")
        await send(long)
    }

    func tapCentre() async {
        busy = true
        defer { busy = false }
        await send("tap 16384 16384")
    }

    func abort() async {
        let start = clock.now
        await session.abort()
        ProbeLog.add("abort returned after \(ms(clock.now - start))")
    }

    @discardableResult
    private func send(_ command: String) async -> Bool {
        let start = clock.now
        do {
            let detail = try await session.send(command)
            ProbeLog.add("RESULT \(command.prefix(40)) -> ok \(detail) (\(ms(clock.now - start)))")
            return true
        } catch {
            ProbeLog.add("RESULT \(command.prefix(40)) -> \(error) (\(ms(clock.now - start)))")
            return false
        }
    }

    private func ms(_ duration: Duration) -> String {
        let c = duration.components
        return String(format: "%.1f ms", Double(c.seconds) * 1000 + Double(c.attoseconds) / 1e15)
    }
}
