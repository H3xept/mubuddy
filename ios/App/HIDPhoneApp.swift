import SwiftUI

@main
struct HIDPhoneApp: App {
    @State private var capture = CaptureModel()
    @State private var board = BoardModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TabView {
                Tab("Home", systemImage: "dot.radiowaves.left.and.right") { HomeView() }
                Tab("Snapshot", systemImage: "camera") { SnapshotView() }
                Tab("Settings", systemImage: "gearshape") { SettingsView() }
            }
            .environment(capture)
            .environment(board)
            // Reads /status only while the app is in front. SwiftUI cancels the task when the phase changes.
            .task(id: scenePhase) {
                if scenePhase == .active { await capture.poll() }
            }
        }
    }
}
