import AgentKit
import SwiftUI

@main
struct HIDPhoneApp: App {
    @State private var capture: CaptureModel
    @State private var board: BoardModel
    @State private var agent: AgentSettings
    @State private var run: RunModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // The first read of a screen's text after an install is slow, so it happens now and not during a run.
        Task.detached { await VisionScreenReader.warmUp() }
        let capture = CaptureModel()
        let board = BoardModel()
        let agent = AgentSettings()
        _capture = State(initialValue: capture)
        _board = State(initialValue: board)
        _agent = State(initialValue: agent)
        _run = State(initialValue: RunModel(settings: agent, frames: capture.client, board: board.session))
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                Tab("Agent", systemImage: "sparkles") { AgentView() }
                Tab("Status", systemImage: "dot.radiowaves.left.and.right") { StatusView() }
                Tab("Settings", systemImage: "gearshape") { SettingsView() }
            }
            .environment(capture)
            .environment(board)
            .environment(agent)
            .environment(run)
            // Reads /status only while the app is in front. SwiftUI cancels the task when the phase changes.
            .task(id: scenePhase) {
                if scenePhase == .active { await capture.poll() }
            }
            // Back in the app, the Agent tab shows the end of the last run, so its Live Activity goes.
            .onChange(of: scenePhase, initial: true) {
                if scenePhase == .active { run.dismissActivity() }
            }
        }
    }
}
