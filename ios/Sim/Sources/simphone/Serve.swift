import FrameKit
import SimRig

/// `simphone serve`: the frame API and the TCP board for the app, until the task is cancelled. Returns the exit status.
func serve(udid: String, appSim: String?) async -> Int32 {
    let frames: FrameServer
    let board: BoardServer
    do {
        let axe = try AXe.locate()
        let simulator = try await SimulatorBoard(axe: axe, udid: udid, pasteboardSource: appSim)
        frames = try await FrameServer.simulator(axe: axe, udid: udid, screen: simulator.screen, port: FrameServer.defaultPort)
        board = BoardServer(board: simulator)
        try await board.start()
        let screen = simulator.screen
        log("""
            serving \(udid) (\(Int(screen.width)) x \(Int(screen.height)) pt): frames on http://127.0.0.1:\(FrameServer.defaultPort) \
            (token "\(FrameServer.simulatorToken)"), board on 127.0.0.1:\(BoardServer.defaultPort)
            """)
    } catch {
        log("\(error)")
        return 1
    }
    while (try? await Task.sleep(for: .seconds(3600))) != nil {}
    log("stopping")
    // The servers run until simphone exits.
    withExtendedLifetime((frames, board)) {}
    return 0
}
