import FrameKit
import SwiftUI

struct HomeView: View {
    @Environment(CaptureModel.self) private var capture

    var body: some View {
        @Bindable var capture = capture
        Form {
            Section("Capture") {
                LabeledContent("Start or stop") {
                    BroadcastPicker().frame(width: 60, height: 60)
                }
                Text(statusText).monospacedDigit()
            }
            Section("Network") {
                Toggle("Serve on LAN", isOn: $capture.config.lan)
                if let error = capture.configError {
                    Text(error).foregroundStyle(.red)
                }
                if capture.config.lan, let url = lanURL {
                    Text(url).font(.footnote.monospaced()).textSelection(.enabled)
                    Button("Copy") { UIPasteboard.general.string = url }
                }
            }
        }
    }

    private var statusText: String {
        switch capture.phase {
        case .stopped: "Stopped"
        case .unclaimed: "Capture runs, but this app has no token. Stop the broadcast and start it again."
        case .running(let status):
            "\(status.live ? "Live" : "Paused") · \(status.fpsIn) fps · \(status.width)×\(status.height) · seq \(status.seq) · \(status.ageMs) ms old"
        }
    }

    private var lanURL: String? {
        guard let address = LANAddress.wifiIPv4(), let token = capture.client.token else { return nil }
        return "http://\(address):\(FrameServer.defaultPort)/stream?t=\(token)"
    }
}
