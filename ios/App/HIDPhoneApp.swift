import AgentKit
import AVFoundation
import SwiftUI

@main
struct HIDPhoneApp: App {
    @State private var notes = NotesModel()
    @State private var tools: AutomationContext?
    @State private var selection = AppTab.notes
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selection) {
                Tab("Notes", systemImage: "waveform", value: .notes) { NotesView() }
                Tab("Connections", systemImage: "link", value: .connections) { ConnectionsView() }
                Tab("Agent", systemImage: "sparkles", value: .agent) { automation(.agent) }
                Tab("Status", systemImage: "dot.radiowaves.left.and.right", value: .status) { automation(.status) }
                Tab("Settings", systemImage: "gearshape", value: .settings) { automation(.settings) }
            }
            .environment(notes)
            .safeAreaInset(edge: .top, spacing: 0) {
                if notes.recording.hasSession && !notes.recorderPresented {
                    ActiveRecordingBar {
                        selection = .notes
                        notes.recorderPresented = true
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) {
                notes.recording.recorder.interruption($0)
            }
            .task(id: scenePhase) {
                if scenePhase == .active { await notes.load() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .localNoteCreated)) { _ in
                Task { await notes.load() }
            }
            .task(id: selection.usesAutomation && scenePhase == .active) {
                guard selection.usesAutomation, scenePhase == .active else { return }
                // Notes and Connections work without initializing Bluetooth, the board, or screen capture.
                if tools == nil { tools = AutomationContext() }
                await tools?.capture.poll()
            }
            // Back in the app, the Agent tab shows the end of the last run, so its Live Activity goes.
            .onChange(of: scenePhase, initial: true) {
                if scenePhase == .active { tools?.run.dismissActivity() }
                else { Task { await notes.recording.checkpoint(in: notes) } }
            }
        }
    }

    @ViewBuilder
    private func automation(_ tab: AppTab) -> some View {
        if let tools {
            Group {
                switch tab {
                case .agent: AgentView()
                case .status: StatusView()
                default: SettingsView()
                }
            }
            .environment(tools.capture)
            .environment(tools.board)
            .environment(tools.agent)
            .environment(tools.run)
        } else { ProgressView("Opening tools…") }
    }
}

private enum AppTab: Hashable {
    case notes, connections, agent, status, settings
    var usesAutomation: Bool { self == .agent || self == .status || self == .settings }
}

@MainActor
private final class AutomationContext {
    let capture: CaptureModel
    let board: BoardModel
    let agent: AgentSettings
    let run: RunModel

    init() {
        let capture = CaptureModel()
        let board = BoardModel()
        let agent = AgentSettings()
        self.capture = capture
        self.board = board
        self.agent = agent
        run = RunModel(settings: agent, frames: capture.client, board: board.session)
        Task.detached { await VisionScreenReader.warmUp() }
    }
}
