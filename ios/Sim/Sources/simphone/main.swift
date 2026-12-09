import AgentKit
import Foundation
import FrameKit
import os
import SimRig

let usage = """
    usage: simphone serve --udid <UDID> [--app-sim <UDID>]
           simphone run "<goal>" --udid <UDID> [--method <id>] [--steps N] [--log DIR]

      serve: makes the booted simulator <UDID> look like the phone hardware: its screen on the frame API
        (http://127.0.0.1:\(FrameServer.defaultPort), token "\(SimulatorRig.token)") and an emulated board on TCP \
    127.0.0.1:\(SimulatorRig.boardPort).
        --app-sim: the simulator the app runs on; `key cmd+v` first copies its pasteboard.
      run: the agent loop of AgentKit on simulator <UDID>, without the app. One line per step, then
        `done: <summary>` (exit status 0) or `stopped: <why>` (exit status 1). A question reads its answer from stdin.
        --method: \(ControlMethod.allCases.map { "\($0.rawValue) (\($0.title))" }.joined(separator: ", ")).
          Default: \(ControlMethod.default.rawValue).
        --steps: the step limit; default 30.
        --log: writes the run log into DIR: run.json, steps.jsonl and the screenshot of each step.
        The models come from the environment; an unset variable keeps the app's default:
          \(ModelRole.allCases.flatMap { EndpointVariables($0).usage }.joined(separator: "\n      "))
      Finds AXe through $AXE, else $PATH. Ctrl+C stops it, with every AXe process it started; a second Ctrl+C
        stops the AXe processes at once and exits with status 130.
    """

/// The value of each `--name value` pair; nil when a word is not such a pair or a name is not in `allowed`.
func options(_ words: ArraySlice<String>, allowed: Set<String>) -> [String: String]? {
    guard words.count % 2 == 0 else { return nil }
    var options: [String: String] = [:]
    for pair in stride(from: words.startIndex, to: words.endIndex, by: 2) {
        let name = String(words[pair].dropFirst(2))
        guard words[pair].hasPrefix("--"), allowed.contains(name) else { return nil }
        options[name] = words[pair + 1]
    }
    return options
}

func exitWithUsage() -> Never {
    print(usage)
    exit(2)
}

let arguments = CommandLine.arguments.dropFirst()
let work: Task<Int32, Never>
switch arguments.first {
case "serve":
    guard let given = options(arguments.dropFirst(), allowed: ["udid", "app-sim"]), let udid = given["udid"]
    else { exitWithUsage() }
    work = Task { await serve(udid: udid, appSim: given["app-sim"]) }
case "run":
    let goal = arguments.dropFirst().first ?? ""
    guard !goal.isEmpty, !goal.hasPrefix("--"),
          let given = options(arguments.dropFirst(2), allowed: ["udid", "method", "steps", "log"]),
          let udid = given["udid"],
          let method = ControlMethod(rawValue: given["method"] ?? ControlMethod.default.rawValue)
    else { exitWithUsage() }
    // Nil keeps the loop's default; 0 stands for a word that is not a positive number.
    let stepLimit = given["steps"].map { Int($0) ?? 0 }
    guard stepLimit ?? 1 > 0 else { exitWithUsage() }
    work = Task { await run(goal: goal, udid: udid, method: method, stepLimit: stepLimit, log: given["log"]) }
default:
    exitWithUsage()
}

// Ctrl+C, SIGTERM and SIGHUP (the terminal closed) cancel the work; it ends, and then the AXe children stop before
// simphone exits. A hung `axe` can keep the work from ending, so a second signal stops the children at once and exits.
// A write to a closed pipe is an error, not a signal.
for signal in [SIGINT, SIGTERM, SIGHUP, SIGPIPE] {
    Darwin.signal(signal, SIG_IGN)
}
let signalled = OSAllocatedUnfairLock(initialState: false)
let stopSources = [SIGINT, SIGTERM, SIGHUP].map { [work] signal in
    let source = DispatchSource.makeSignalSource(signal: signal, queue: .main)
    source.setEventHandler {
        guard signalled.withLock({ seen in defer { seen = true }; return seen }) else { return work.cancel() }
        AXe.stopAll()
        exit(130)
    }
    source.resume()
    return source
}

let status = await work.value
AXe.stopAll()
exit(status)
