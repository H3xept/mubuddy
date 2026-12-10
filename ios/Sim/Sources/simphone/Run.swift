import AgentKit
import Foundation
import os
import SimRig

/// `simphone run`: the agent loop on simulator `udid`, one line per step on standard output, each followed by the
/// step's trace events, indented. Returns the exit status: 0 when the model said the goal is done, 1 when the run
/// stopped, 2 when it could not start.
func run(goal: String, udid: String, method: ControlMethod, stepLimit: Int?, log directory: String?) async -> Int32 {
    let models: ModelSettings
    do {
        models = try ModelSettings(environment: ProcessInfo.processInfo.environment)
    } catch {
        log("\(error)")
        return 2
    }
    let missing = models.missing(for: method)
    guard missing.isEmpty else {
        for role in missing {
            let names = EndpointVariables(role)
            log("\(method.rawValue) needs \(role.title): set \(models[role].model.isEmpty ? names.model : names.key)")
        }
        return 2
    }

    // The first read of a screen's text after a build of simphone takes about 26 s. A run that started during it
    // would get no answer from the app check, so the run waits.
    let warmUp = await ContinuousClock().measure { await VisionScreenReader.warmUp() }
    if warmUp > .seconds(2) {
        log("built the model of the text reader in \(warmUp.components.seconds) s: the first run after a build")
    }
    var phone: FramePhone
    let recorder: RunRecorder?
    do {
        phone = try await SimPhone.start(axe: AXe.locate(), udid: udid)
        var info = method.runInfo(models)
        info["goal"] = goal
        info["simulator"] = udid
        recorder = try directory.map { try RunRecorder(directory: URL(fileURLWithPath: $0), info: info) }
    } catch {
        log("\(error)")
        return 2
    }
    log("running \(method.rawValue) on \(udid): \(method.needs.map { "\($0.rawValue) \(models[$0].model)" }.joined(separator: ", "))")

    // The found apps live for this run only: each simulator has its own apps, and a run should not depend on the one
    // before it.
    let apps = KnownApps()
    // One trace for the run: the loop drains it into each step.
    let trace = StepTrace()
    phone.trace = trace
    phone.appCheck = SpotlightAppCheck(trace: trace)
    phone.apps = apps
    var loop = AgentLoop(phone: phone, decider: method.makeDecider(models, trace: trace), apps: apps, trace: trace)
    if let stepLimit { loop.stepLimit = stepLimit }
    let end = await loop.run(goal: goal, ask: answer) { event in
        guard case let .step(record) = event else { return }
        say(line(record))
        for event in record.trace {
            say("    " + event.text)
        }
        do {
            try recorder?.record(record)
        } catch {
            log("cannot record step \(record.index): \(error)")
        }
    }
    // The events of a decision that failed or was stopped: no step took them.
    let endTrace = trace.drain()
    if !endTrace.isEmpty {
        say("after the last step:")
        for event in endTrace {
            say("    " + event.text)
        }
    }
    do {
        if let recorder {
            try recorder.finish(end, trace: endTrace)
            let report = try RunReport.write(RunLog(directory: recorder.directory))
            log("report: \(report.path)")
        }
    } catch {
        log("cannot record the end: \(error)")
    }
    switch end {
    case let .done(summary):
        say("done: \(summary)")
        return 0
    case let .stopped(reason):
        say("stopped: \(reason.text)")
        return 1
    }
}

/// `3. Tap "General" (About is in General) -> ok [decide 2.10 s, act 1.25 s]`
private func line(_ record: StepRecord) -> String {
    var text = "\(record.index). "
    switch record.decision {
    case let .act(decision):
        text += decision.title
        if let reason = decision.reason { text += " (\(reason))" }
    case .skip:
        text += "No action"
    }
    return text + " -> \(record.result) [decide \(String(format: "%.2f", record.decideSeconds)) s, act "
        + "\(String(format: "%.2f", record.actSeconds)) s]"
}

/// One line on standard output, written at once, also into a pipe.
private func say(_ line: String) {
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}

/// Asks the question on standard output and reads the answer from standard input: nil at the end of the input, or
/// at Ctrl+C, which cancels the run while the read goes on unseen.
@Sendable private func answer(_ question: String) async -> String? {
    say("question: \(question)")
    let pending = OSAllocatedUnfairLock<CheckedContinuation<String?, Never>?>(initialState: nil)
    let take: @Sendable () -> CheckedContinuation<String?, Never>? = { pending.withLock { p in defer { p = nil }; return p } }
    return await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
            // Checked under the lock: the cancel handler takes the same lock, so it sees this continuation or runs before.
            let cancelled = pending.withLock { p in
                if Task.isCancelled { return true }
                p = continuation
                return false
            }
            if cancelled { return continuation.resume(returning: nil) }
            Thread.detachNewThread {
                let line = readLine()
                take()?.resume(returning: line)
            }
        }
    } onCancel: {
        take()?.resume(returning: nil)
    }
}
