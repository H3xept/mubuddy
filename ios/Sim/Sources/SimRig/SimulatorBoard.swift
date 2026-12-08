import Foundation

/// Runs board commands on one simulator through a long-lived `axe serve`, as the board runs them on the phone:
/// each call returns once AXe confirmed the input. The TCP board of `simphone serve` uses it, and a program that
/// drives the simulator without the app can call it in-process: `try await board.run(BoardCommand(parsing: line))`.
/// It runs one command at a time; a caller waits for each `run` before the next.
public actor SimulatorBoard {
    public nonisolated let screen: Screen
    private let axe: AXeServe
    private let udid: String
    private let pasteboardSource: String?
    private var lastPasteboard: Data?

    /// How long iOS takes to receive one key that `axe type` sent: about 25 ms on this Mac, though AXe's help says 6 ms.
    static let keyArrival = Duration.milliseconds(30)

    /// - Parameters:
    ///   - udid: the booted simulator to drive.
    ///   - pasteboardSource: the simulator that the app runs on. `key cmd+v` first copies its pasteboard to `udid`
    ///     when the app wrote it since the start, as the phone's own pasteboard holds what the app put there. A copy
    ///     made inside `udid` stays until the app writes again.
    public init(axe: URL, udid: String, pasteboardSource: String? = nil) async throws {
        self.axe = try await AXeServe(axe: axe, udid: udid)
        screen = try await self.axe.screen()
        self.udid = udid
        self.pasteboardSource = pasteboardSource
        if let pasteboardSource { lastPasteboard = try await simctl(["pbpaste", pasteboardSource]) }
    }

    /// Runs `command`; throws the board's reason when it fails, e.g. `typed 3 of 5: bad argument`.
    public func run(_ command: BoardCommand) async throws(CommandFailure) {
        do {
            switch command {
            case .tap(let p):
                try await axe.run(["tap"] + point(p))
            case .longpress(let p, let ms) where ms <= 10_000:
                try await axe.run(["touch"] + point(p) + ["--down", "--up", "--delay", format(Double(ms) / 1000)])
            case .longpress(let p, let ms):
                // AXe holds one touch for at most 10 s, the board for up to 60 s. A lone `--down` or `--up` costs
                // about 0.8 s more than a held touch, so only longer holds take this path. A failed `--up` is tried
                // once more, as a touch left down is a press without a release.
                try await axe.run(["touch"] + point(p) + ["--down"])
                try? await Task.sleep(for: .milliseconds(ms))
                let up = ["touch"] + point(p) + ["--up"]
                do {
                    try await axe.run(up)
                } catch {
                    try await axe.run(up)
                }
            case .drag(let from, let to, let ms):
                let glide = ms > 0 ? ms : BoardCommand.glideMilliseconds(from: from, to: to)
                let (start, end) = (screen.point(from), screen.point(to))
                try await axe.run([
                    "drag", "--start-x", format(start.x), "--start-y", format(start.y),
                    "--end-x", format(end.x), "--end-y", format(end.y), "--duration", format(Double(glide) / 1000),
                ])
            case .type(let text):
                let (steps, failure) = typingSteps(text)
                for step in steps {
                    switch step {
                    case .text(let run):
                        try await axe.run(["type", "--layout", "us", "--", run])
                        // AXe returns once it sent the keys, before iOS took them, and the next AXe input overtakes
                        // them: `type swift actors` then `key return` searched Safari for "swift". The board
                        // replies after its last report, so the rig waits until the keys have arrived.
                        try? await Task.sleep(for: Self.keyArrival * run.utf8.count)
                    case .tab: try await axe.run(["key", "43"])
                    }
                }
                if let failure { throw failure }
            case .key(let combo):
                if combo == KeyCombo(modifiers: .cmd, usage: 0x19) { try await copyPasteboard() }
                if combo.modifiers.isEmpty {
                    try await axe.run(["key", "\(combo.usage)"])
                } else {
                    try await axe.run(["key-combo", "--modifiers", combo.axeModifiers.map(String.init).joined(separator: ","),
                                       "--key", "\(combo.usage)"])
                }
            case .home:
                try await axe.run(["button", "home"])
            case .reset:
                // Every AXe gesture lifts its touch and its keys before it returns: nothing is held.
                break
            }
        } catch let failure as CommandFailure {
            throw failure
        } catch let failure as AXeFailure {
            throw .axe(failure.message)
        } catch {
            throw .axe("\(error)")
        }
    }

    private func point(_ p: UnitPoint) -> [String] {
        let (x, y) = screen.point(p)
        return ["-x", format(x), "-y", format(y)]
    }

    private func format(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    private func copyPasteboard() async throws {
        guard let pasteboardSource else { return }
        let text = try await simctl(["pbpaste", pasteboardSource])
        guard text != lastPasteboard else { return }
        try await simctl(["pbcopy", udid], input: text)
        lastPasteboard = text
    }
}

/// Runs `xcrun simctl` and returns its standard output.
@discardableResult
func simctl(_ arguments: [String], input: Data? = nil) async throws -> Data {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    process.arguments = ["simctl"] + arguments
    let output = Pipe()
    let stdin = Pipe()
    process.standardOutput = output
    process.standardInput = stdin
    try process.run()
    if let input { try stdin.fileHandleForWriting.write(contentsOf: input) }
    try stdin.fileHandleForWriting.close()
    let reader = output.fileHandleForReading
    let data = try await Task.detached { try reader.readToEnd() ?? Data() }.value
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw AXeFailure(message: "simctl \(arguments[0]) exited with status \(process.terminationStatus)")
    }
    return data
}
