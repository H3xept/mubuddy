import SwiftUI

/// The Status tab: the broadcast and the board, each with its state and its control, the live preview, and the two
/// tools that check them.
struct StatusView: View {
    @Environment(CaptureModel.self) private var capture
    @Environment(BoardModel.self) private var board
    @State private var aiming = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    StatusRow(name: "Screen", systemImage: "record.circle", status: StatusSummary(capture.phase))
                    BroadcastButton()
                } footer: {
                    Text("The agent sees the phone through the broadcast. A phone lock ends the broadcast.")
                }
                Section {
                    StatusRow(name: "Board", systemImage: "cpu", status: StatusSummary(board))
                    if let status = board.status {
                        DisclosureGroup("Details") {
                            LabeledContent("Firmware", value: board.firmware ?? "Not read")
                            LabeledContent("Bonds", value: status.bonds.formatted())
                            LabeledContent("Pairing window", value: status.pairingOpen ? "Open" : "Closed")
                            LabeledContent("Button", value: status.buttonHeld ? "Held" : "Not held")
                        }
                    }
                    // In a list row the destructive role colours only the title.
                    StopButton().foregroundStyle(.red)
                } footer: {
                    Text("Stop cancels the board's commands and releases every button and key.")
                }
                Section {
                    LivePreview().frame(maxHeight: 340)
                } header: {
                    Text("Preview")
                } footer: {
                    Text("Protected content, such as DRM video and some password fields, can show black. That is expected.")
                }
                Section {
                    NavigationLink {
                        SnapshotView()
                    } label: {
                        Label("Snapshot", systemImage: "camera")
                    }
                    Button {
                        aiming = true
                    } label: {
                        // Drawn like the link above it: a tinted symbol and a title in the text colour, both dimmed
                        // while the section is disabled.
                        Label {
                            Text("Aim test").foregroundStyle(Color.primary)
                        } icon: {
                            Image(systemName: "scope")
                        }
                        .opacity(capture.isRunning ? 1 : 0.4)
                    }
                } header: {
                    Text("Tools")
                } footer: {
                    Text(capture.isRunning
                        ? "Snapshot shares one frame. Aim test: a tap on the preview makes the board tap the same point."
                        : "Both tools need the broadcast.")
                }
                .disabled(!capture.isRunning)
            }
            .navigationTitle("Status")
            .fullScreenCover(isPresented: $aiming) {
                AimView()
            }
        }
    }
}
