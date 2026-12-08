import SwiftUI

struct HomeView: View {
    @Environment(CaptureModel.self) private var capture
    @Environment(BoardModel.self) private var board
    @State private var aiming = false

    var body: some View {
        Form {
            Section("Capture") {
                LabeledContent("Start or stop") {
                    BroadcastPicker().frame(width: 60, height: 60)
                }
                StatusPill(capture.phase)
            }
            Section {
                StatusPill(board)
                Button("Aim test", systemImage: "scope") { aiming = true }
                    .disabled(!capture.isRunning)
                StopButton()
            } header: {
                Text("Board")
            } footer: {
                Text("Aim test: a tap on the preview makes the board tap the same point. Stop cancels the board's commands and releases every button and key.")
            }
            Section {
                LivePreview()
            } header: {
                Text("Preview")
            } footer: {
                Text("Protected content, such as DRM video and some password fields, can show black. That is expected.")
            }
        }
        .fullScreenCover(isPresented: $aiming) {
            AimView()
        }
    }
}
