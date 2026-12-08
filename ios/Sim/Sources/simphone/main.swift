import Foundation
import FrameKit
import SimRig

let usage = """
    usage: simphone serve --udid <UDID> [--app-sim <UDID>]

      Makes the booted simulator <UDID> look like the phone hardware: its screen on the frame API
      (http://127.0.0.1:8765, token "simulator") and an emulated board on TCP 127.0.0.1:8766.
      --app-sim: the simulator the app runs on; `key cmd+v` first copies its pasteboard.
      Finds AXe through $AXE, else $PATH. Ctrl+C stops it.
    """

/// The value of each `--name value` pair after the subcommand; nil when a word is not such a pair.
func options(_ words: ArraySlice<String>) -> [String: String]? {
    guard words.count % 2 == 0 else { return nil }
    var options: [String: String] = [:]
    for pair in stride(from: words.startIndex, to: words.endIndex, by: 2) {
        guard words[pair].hasPrefix("--") else { return nil }
        options[String(words[pair].dropFirst(2))] = words[pair + 1]
    }
    return options
}

let arguments = CommandLine.arguments.dropFirst()
guard arguments.first == "serve", let given = options(arguments.dropFirst()), let udid = given["udid"],
      Set(given.keys).isSubset(of: ["udid", "app-sim"])
else {
    print(usage)
    exit(2)
}

// Ctrl+C and SIGTERM stop the AXe children before simphone exits. A write to a closed pipe is an error, not a signal.
for signal in [SIGINT, SIGTERM, SIGPIPE] {
    Darwin.signal(signal, SIG_IGN)
}
let stopSources = [SIGINT, SIGTERM].map { signal in
    let source = DispatchSource.makeSignalSource(signal: signal, queue: .main)
    source.setEventHandler {
        log("stopping")
        AXe.stopAll()
        exit(0)
    }
    source.resume()
    return source
}

let frames: FrameServer
let board: BoardServer
do {
    let axe = try AXe.locate()
    let simulator = try await SimulatorBoard(axe: axe, udid: udid, pasteboardSource: given["app-sim"])
    let store = FrameStore()
    let feed = FrameFeed(axe: axe, udid: udid, screen: simulator.screen, store: store)
    frames = FrameServer(store: store, options: .init(auth: .token("simulator"), lanAddress: { nil })) { config in
        do {
            try feed.start(config)
        } catch {
            log("cannot restart the frame stream: \(error)")
            AXe.stopAll()
            exit(1)
        }
    }
    try feed.start(frames.config)
    try await frames.start()
    board = BoardServer(board: simulator)
    try await board.start()
    let screen = simulator.screen
    log("""
        serving \(udid) (\(Int(screen.width)) x \(Int(screen.height)) pt): frames on http://127.0.0.1:\(FrameServer.defaultPort) \
        (token "simulator"), board on 127.0.0.1:\(BoardServer.defaultPort)
        """)
} catch {
    log("\(error)")
    AXe.stopAll()
    exit(1)
}

while true {
    try? await Task.sleep(for: .seconds(3600))
}
