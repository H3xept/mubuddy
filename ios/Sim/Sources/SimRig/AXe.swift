import Foundation
import os

/// AXe (github.com/cameroncooke/AXe), the command-line tool that sends touches and keys to a simulator and
/// captures its screen.
public enum AXe {
    /// The `axe` binary: `$AXE`, else the first `axe` on `$PATH`.
    public static func locate() throws -> URL {
        let environment = ProcessInfo.processInfo.environment
        if let path = environment["AXE"] { return URL(fileURLWithPath: path) }
        for directory in (environment["PATH"] ?? "").split(separator: ":") {
            let candidate = URL(fileURLWithPath: String(directory)).appendingPathComponent("axe")
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        throw AXeFailure(message: "no axe binary: set AXE or put axe on PATH (docs/simulator.md)")
    }

    /// Stops every AXe process that this program started, and waits until they are gone. Call it before `exit`.
    ///
    /// `axe serve` also starts an `axe hid-broker` for its simulator, a daemon that AXe's commands for that simulator
    /// share and that exits after about 20 s idle. It is stopped too, as the rig owns its simulator.
    public static func stopAll() {
        ChildProcess.stopAll()
        for udid in AXeServe.served.withLock({ $0 }) {
            let broker = "axe hid-broker .*--udid \(udid)"
            pgrep(["-f", broker], signal: "TERM")
            var polls = 0
            while pgrep(["-f", broker]), polls < 40 {
                usleep(50_000)
                polls += 1
            }
        }
    }

    /// Runs `pgrep`, or `pkill` with `signal`, and tells whether a process matched.
    @discardableResult
    private static func pgrep(_ arguments: [String], signal: String? = nil) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: signal == nil ? "/usr/bin/pgrep" : "/usr/bin/pkill")
        process.arguments = (signal.map { ["-\($0)"] } ?? []) + arguments
        process.standardOutput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}

/// AXe refused a command, or answered something the rig cannot read.
public struct AXeFailure: Error, Equatable, CustomStringConvertible {
    public var message: String
    public var description: String { message }
}

/// One long-lived `axe serve --udid U`: a command line in, one JSON line out, in order. Setup happens once in AXe,
/// so a command skips the process start and the simulator lookup.
actor AXeServe {
    /// The simulators that an `axe serve` of this program drives.
    static let served = OSAllocatedUnfairLock<Set<String>>(initialState: [])
    private let child: ChildProcess
    private var waiting: [CheckedContinuation<String, Never>] = []

    /// Returns once `axe serve` printed its ready line.
    init(axe: URL, udid: String) async throws {
        Self.served.withLock { _ = $0.insert(udid) }
        child = try ChildProcess.launch(axe, ["serve", "--udid", udid], input: true, errors: true)
        try await readReplies()
    }

    /// Runs one AXe command, the arguments after `axe` without `--udid`, and returns its JSON line.
    @discardableResult
    func run(_ arguments: [String]) async throws(AXeFailure) -> String {
        let command = arguments.map(shellQuoted).joined(separator: " ") + "\n"
        let reply = await withCheckedContinuation { continuation in
            waiting.append(continuation)
            // A broken pipe means `axe serve` exited, and `ChildProcess` then ends the rig.
            try? child.input?.write(contentsOf: Data(command.utf8))
        }
        try Self.check(reply)
        return reply
    }

    /// The `displays` answer: the size of the active screen.
    func screen() async throws(AXeFailure) -> Screen {
        struct Reply: Decodable {
            struct Data: Decodable { var result: Result }
            struct Result: Decodable { var activeScreen: Screen }
            var data: Data
        }
        let line = try await run(["displays"])
        do {
            return try JSONDecoder().decode(Reply.self, from: Data(line.utf8)).data.result.activeScreen
        } catch {
            throw AXeFailure(message: "unreadable displays reply: \(line)")
        }
    }

    private func readReplies() async throws {
        let lines = child.output.bytes.lines
        Task {
            do {
                for try await line in lines {
                    deliver(line)
                }
            } catch {
                // The child is gone or going: `ChildProcess` ends the rig.
                log("reading axe serve: \(error)")
            }
        }
        let ready = await withCheckedContinuation { waiting.append($0) }
        try Self.check(ready)
    }

    /// A line that no command waits for is not a reply: it is dropped and logged.
    private func deliver(_ line: String) {
        guard !waiting.isEmpty else { return log("axe serve: dropped a line that no command waits for: \(line)") }
        waiting.removeFirst().resume(returning: line)
    }

    private static func check(_ line: String) throws(AXeFailure) {
        struct Reply: Decodable {
            struct Failure: Decodable { var message: String }
            var didError: Bool
            var error: Failure?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(line.utf8)) else {
            throw AXeFailure(message: "unreadable reply: \(line)")
        }
        if reply.didError { throw AXeFailure(message: reply.error?.message ?? line) }
    }
}

/// A word for `axe serve`, which splits a line like a POSIX shell: a word with other characters than these goes in
/// single quotes, and a single quote inside it as `'\''`.
func shellQuoted(_ word: String) -> String {
    let plain = word.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.,:/+=".contains($0)) }
    return plain && !word.isEmpty ? word : "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
}
